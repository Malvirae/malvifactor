import time
from datetime import UTC, datetime
from uuid import UUID

import jwt
from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.database import AsyncSessionLocal, get_db
from app.core.security import decode_token
from app.models.user import User
from app.services.access_control import (
    ERR_ACCOUNT_DISABLED,
    ERR_ADMIN_REQUIRED,
    LAST_ACTIVE_THROTTLE_SECONDS,
    is_token_version_valid,
    is_user_admin_allowed,
    should_touch_last_active,
)

bearer_scheme = HTTPBearer(auto_error=True)

# In-process monotonic throttle cache so authenticated traffic triggers at most
# one lightweight `last_active_at` DB update per user every 5 minutes.
_LAST_ACTIVE_WRITE_CACHE: dict[UUID, float] = {}


async def _maybe_touch_last_active(user: User) -> None:
    now_mono = time.monotonic()
    last_mono = _LAST_ACTIVE_WRITE_CACHE.get(user.id)
    if (
        last_mono is not None
        and (now_mono - last_mono) < LAST_ACTIVE_THROTTLE_SECONDS
    ):
        return

    now_utc = datetime.now(UTC)
    if not should_touch_last_active(
        user.last_active_at,
        now_utc,
        min_interval_seconds=LAST_ACTIVE_THROTTLE_SECONDS,
    ):
        _LAST_ACTIVE_WRITE_CACHE[user.id] = now_mono
        return

    _LAST_ACTIVE_WRITE_CACHE[user.id] = now_mono
    try:
        async with AsyncSessionLocal() as touch_db:
            await touch_db.execute(
                update(User)
                .where(User.id == user.id)
                .values(last_active_at=now_utc)
            )
            await touch_db.commit()
        user.last_active_at = now_utc
    except Exception:
        # Never block an authenticated API request if a telemetry timestamp write fails.
        _LAST_ACTIVE_WRITE_CACHE.pop(user.id, None)


async def get_current_user(
    credentials: HTTPAuthorizationCredentials = Depends(bearer_scheme),
    db: AsyncSession = Depends(get_db),
) -> User:
    """Validate Bearer JWT (including `tv` token_version) and return active User."""
    credentials_exception = HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Could not validate credentials",
        headers={"WWW-Authenticate": "Bearer"},
    )
    try:
        payload = decode_token(credentials.credentials, expected_type="access")
        user_id = UUID(payload["sub"])
    except (jwt.PyJWTError, ValueError):
        raise credentials_exception

    result = await db.execute(
        select(User)
        .options(selectinload(User.household))
        .where(User.id == user_id)
    )
    user = result.scalar_one_or_none()
    if user is None:
        raise credentials_exception
    if not is_token_version_valid(payload, user.token_version):
        raise credentials_exception
    if not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=ERR_ACCOUNT_DISABLED,
        )

    await _maybe_touch_last_active(user)
    return user


async def require_admin(
    current_user: User = Depends(get_current_user),
) -> User:
    """Strictly require an active administrator account."""
    if not is_user_admin_allowed(
        is_active=current_user.is_active,
        is_admin=current_user.is_admin,
    ):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=ERR_ADMIN_REQUIRED,
        )
    return current_user
