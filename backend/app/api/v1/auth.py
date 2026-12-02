import re
from datetime import UTC, datetime
from uuid import UUID

import jwt
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_current_user
from app.core.config import settings
from app.core.database import get_db
from app.core.security import (
    create_access_token,
    create_refresh_token,
    decode_token,
    hash_password,
    verify_password,
)
from app.models.user import AppSetting, Household, User, UserProfile
from app.schemas.auth import (
    ChangePasswordRequest,
    HouseholdMemberBriefResponse,
    LoginRequest,
    RefreshRequest,
    RegisterRequest,
    RegistrationStatusResponse,
    TokenResponse,
    UserResponse,
)
from app.services.access_control import (
    ERR_ACCOUNT_DISABLED,
    SETTING_ALLOW_PUBLIC_REGISTRATION,
    is_token_version_valid,
    matches_admin_username,
    parse_bool_setting,
    validate_public_registration_allowed,
)
from app.services.household_log_sharing import (
    HouseholdMemberBrief,
    compute_household_membership_info,
)

router = APIRouter(prefix="/auth", tags=["auth"])


def _serialize_user_response(
    user: User,
    *,
    household_members_count: int = 1,
    other_household_members: list[HouseholdMemberBrief] | None = None,
) -> UserResponse:
    return UserResponse(
        id=user.id,
        email=user.email,
        username=user.username,
        display_name=user.display_name,
        is_admin=bool(user.is_admin),
        is_active=bool(user.is_active),
        household_id=user.household_id,
        household_name=user.household.name if user.household is not None else None,
        household_members_count=household_members_count,
        other_household_members=[
            HouseholdMemberBriefResponse(
                id=m.id,
                display_name=m.display_name,
                username=m.username,
            )
            for m in (other_household_members or [])
        ],
        created_at=user.created_at,
    )


def _slugify_username_for_email(username: str) -> str:
    slug = re.sub(r"[^a-z0-9._-]+", "", username.strip().lower())
    return slug or "user"


async def _is_public_registration_allowed(db: AsyncSession) -> bool:
    setting = await db.get(AppSetting, SETTING_ALLOW_PUBLIC_REGISTRATION)
    return parse_bool_setting(setting.value if setting else None, default=False)


async def _create_unique_household(db: AsyncSession, base_name: str) -> Household:
    clean_base = base_name.strip()[:100] or "Mon Foyer"
    candidate = clean_base
    suffix = 2
    while True:
        existing = await db.execute(
            select(Household.id).where(func.lower(Household.name) == candidate.lower())
        )
        if existing.scalar_one_or_none() is None:
            hh = Household(name=candidate)
            db.add(hh)
            await db.flush()
            return hh
        candidate = f"{clean_base} {suffix}"
        suffix += 1


@router.get("/registration-status", response_model=RegistrationStatusResponse)
async def get_registration_status(
    db: AsyncSession = Depends(get_db),
) -> RegistrationStatusResponse:
    """Return whether public self-registration is currently enabled."""
    allowed = await _is_public_registration_allowed(db)
    return RegistrationStatusResponse(allow_public_registration=allowed)


@router.post("/register", response_model=TokenResponse, status_code=status.HTTP_201_CREATED)
async def register(
    payload: RegisterRequest,
    db: AsyncSession = Depends(get_db),
) -> TokenResponse:
    """Register a new isolated user account when public registration is enabled."""
    allowed = await _is_public_registration_allowed(db)
    try:
        validate_public_registration_allowed(allowed)
    except PermissionError as exc:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=str(exc),
        ) from exc

    clean_username = payload.username.strip()
    if not clean_username:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Le nom d'utilisateur est requis.",
        )

    clean_email = (
        payload.email.strip().lower()
        if payload.email
        else f"{_slugify_username_for_email(clean_username)}@malvifactor.local"
    )
    clean_display_name = (payload.display_name or clean_username).strip()

    existing_res = await db.execute(
        select(User).where(
            (func.lower(User.username) == clean_username.lower())
            | (func.lower(User.email) == clean_email)
        )
    )
    if existing_res.scalar_one_or_none() is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Cet identifiant ou cette adresse email est déjà utilisé(e).",
        )

    # Always isolate self-registered users inside their own dedicated household.
    household = await _create_unique_household(db, f"Foyer {clean_display_name}")

    user = User(
        email=clean_email,
        username=clean_username,
        display_name=clean_display_name,
        hashed_password=hash_password(payload.password),
        is_admin=matches_admin_username(
            username=clean_username,
            email=clean_email,
            admin_username=settings.ADMIN_USERNAME,
        ),
        is_active=True,
        household_id=household.id,
    )
    user.profile = UserProfile(
        onboarding_completed=False,
        initial_tdee_kcal=0.0,
        current_tdee_kcal=0.0,
        current_calorie_target=0.0,
        current_protein_g=0.0,
        current_fat_g=0.0,
        current_carbs_g=0.0,
    )
    user.last_active_at = datetime.now(UTC)
    db.add(user)
    await db.commit()
    await db.refresh(user)

    return TokenResponse(
        access_token=create_access_token(user.id, token_version=user.token_version),
        refresh_token=create_refresh_token(user.id, token_version=user.token_version),
        expires_in=settings.ACCESS_TOKEN_EXPIRE_MINUTES * 60,
    )


@router.post("/login", response_model=TokenResponse)
async def login(
    payload: LoginRequest,
    db: AsyncSession = Depends(get_db),
) -> TokenResponse:
    """Authenticate an existing account and return access + refresh JWT tokens."""
    if payload.email is not None:
        stmt = select(User).where(func.lower(User.email) == payload.email.strip().lower())
    else:
        stmt = select(User).where(
            func.lower(User.username) == (payload.username or "").strip().lower()
        )

    result = await db.execute(stmt)
    user = result.scalar_one_or_none()

    if user is None or not verify_password(payload.password, user.hashed_password):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Identifiants incorrects.",
        )
    if not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=ERR_ACCOUNT_DISABLED,
        )

    user.last_active_at = datetime.now(UTC)
    await db.commit()

    return TokenResponse(
        access_token=create_access_token(user.id, token_version=user.token_version),
        refresh_token=create_refresh_token(user.id, token_version=user.token_version),
        expires_in=settings.ACCESS_TOKEN_EXPIRE_MINUTES * 60,
    )


@router.post("/refresh", response_model=TokenResponse)
async def refresh_tokens(
    payload: RefreshRequest,
    db: AsyncSession = Depends(get_db),
) -> TokenResponse:
    """Issue a new access + refresh token pair from a valid refresh token."""
    credentials_exception = HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Invalid or expired refresh token",
    )
    try:
        decoded = decode_token(payload.refresh_token, expected_type="refresh")
        user_id = UUID(decoded["sub"])
    except (jwt.PyJWTError, ValueError):
        raise credentials_exception

    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalar_one_or_none()
    if user is None:
        raise credentials_exception
    if not is_token_version_valid(decoded, user.token_version):
        raise credentials_exception
    if not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=ERR_ACCOUNT_DISABLED,
        )

    return TokenResponse(
        access_token=create_access_token(user.id, token_version=user.token_version),
        refresh_token=create_refresh_token(user.id, token_version=user.token_version),
        expires_in=settings.ACCESS_TOKEN_EXPIRE_MINUTES * 60,
    )


@router.get("/me", response_model=UserResponse)
async def read_current_user(
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> UserResponse:
    """Return the currently authenticated user's account, admin flag, and household."""
    hh_count = 1
    hh_others: list[HouseholdMemberBrief] = []
    if current_user.household_id is not None:
        res = await db.execute(
            select(User).where(
                User.household_id == current_user.household_id,
                User.is_active.is_(True),
            )
        )
        hh_count, hh_others = compute_household_membership_info(
            list(res.scalars().all()),
            current_user_id=current_user.id,
            current_household_id=current_user.household_id,
        )
    return _serialize_user_response(
        current_user,
        household_members_count=hh_count,
        other_household_members=hh_others,
    )


@router.post("/change-password")
async def change_password(
    payload: ChangePasswordRequest,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> dict[str, str]:
    """Update the authenticated user's password after verifying the current one."""
    if not verify_password(payload.current_password, current_user.hashed_password):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Current password is incorrect",
        )

    current_user.hashed_password = hash_password(payload.new_password)
    await db.commit()
    return {"message": "Password updated successfully"}
