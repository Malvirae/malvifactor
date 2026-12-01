from fastapi import APIRouter, Depends
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.database import get_db
from app.models.user import AppSetting
from app.schemas.admin import AppConfigResponse
from app.services.access_control import (
    DEFAULT_AI_ENABLED,
    DEFAULT_MAINTENANCE_BANNER,
    SETTING_AI_ENABLED,
    SETTING_ALLOW_PUBLIC_REGISTRATION,
    SETTING_MAINTENANCE_BANNER,
    parse_bool_setting,
)

router = APIRouter(tags=["app-config"])


@router.get("/app-config", response_model=AppConfigResponse)
async def get_app_config(
    db: AsyncSession = Depends(get_db),
) -> AppConfigResponse:
    """Return lightweight public runtime flags (`maintenance_banner`, `ai_enabled`, registration)."""
    keys = (
        SETTING_ALLOW_PUBLIC_REGISTRATION,
        SETTING_AI_ENABLED,
        SETTING_MAINTENANCE_BANNER,
    )
    res = await db.execute(select(AppSetting).where(AppSetting.key.in_(keys)))
    by_key = {row.key: row.value for row in res.scalars().all()}
    return AppConfigResponse(
        allow_public_registration=parse_bool_setting(
            by_key.get(SETTING_ALLOW_PUBLIC_REGISTRATION), default=False
        ),
        ai_enabled=parse_bool_setting(
            by_key.get(SETTING_AI_ENABLED), default=DEFAULT_AI_ENABLED
        ),
        maintenance_banner=(
            by_key.get(SETTING_MAINTENANCE_BANNER, DEFAULT_MAINTENANCE_BANNER) or ""
        ).strip(),
    )
