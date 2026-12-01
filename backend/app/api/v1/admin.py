import platform
import re
import time as time_mod
from datetime import UTC, date, datetime, timedelta
from typing import Any
from uuid import UUID

import fastapi
from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from sqlalchemy import case, delete, func, select, text, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.api.deps import require_admin
from app.core.config import settings
from app.core.database import get_db
from app.core.runtime_state import get_uptime_seconds
from app.core.security import hash_password
from app.core.timezone import local_now, to_local_date
from app.models.ai_usage import AiUsageLog
from app.models.food import Food, FoodSource, Recipe, RecipeIngredient
from app.models.tracking import FoodLog, TargetHistory, WeeklyCheckin, WeightLog
from app.models.user import AppSetting, Household, User, UserProfile
from app.schemas.admin import (
    AdminAiFeatureStat,
    AdminAiLogItem,
    AdminAiLogsResponse,
    AdminAiTelemetry,
    AdminCreateUserRequest,
    AdminHouseholdCreateRequest,
    AdminHouseholdItem,
    AdminHouseholdUpdateRequest,
    AdminOverviewResponse,
    AdminPurgeAiLogsResponse,
    AdminResetPasswordRequest,
    AdminSettingsResponse,
    AdminSettingsUpdateRequest,
    AdminSystemHealth,
    AdminUpdateUserRequest,
    AdminUserItem,
    AdminVolumetryCounts,
)
from app.services.access_control import (
    DEFAULT_AI_DAILY_LIMIT_DEFAULT,
    DEFAULT_AI_ENABLED,
    DEFAULT_AI_GLOBAL_DAILY_LIMIT,
    DEFAULT_MAINTENANCE_BANNER,
    SETTING_AI_DAILY_LIMIT_DEFAULT,
    SETTING_AI_ENABLED,
    SETTING_AI_GLOBAL_DAILY_LIMIT,
    SETTING_ALLOW_PUBLIC_REGISTRATION,
    SETTING_MAINTENANCE_BANNER,
    parse_bool_setting,
    parse_non_negative_int_setting,
    validate_admin_user_deletion,
    validate_admin_user_mutation,
    validate_household_deletion,
)
from app.services.ai_usage_service import (
    AI_STATUS_ERROR,
    AI_STATUS_OK,
    AI_STATUS_QUOTA_BLOCKED,
    paris_day_utc_bounds,
)
from app.services.backup_export import (
    build_backup_archive,
    serialize_user_for_backup,
)

router = APIRouter(
    prefix="/admin",
    tags=["admin"],
    dependencies=[Depends(require_admin)],
)


def _slugify_email_local(value: str) -> str:
    slug = re.sub(r"[^a-z0-9._-]+", "", value.strip().lower())
    return slug or "user"


def _is_valid_email_format(email: str) -> bool:
    if "@" not in email or " " in email:
        return False
    local_part, _, domain = email.partition("@")
    return bool(local_part) and "." in domain and not domain.startswith(".") and not domain.endswith(".")


async def _load_admin_settings(db: AsyncSession) -> AdminSettingsResponse:
    keys = (
        SETTING_ALLOW_PUBLIC_REGISTRATION,
        SETTING_AI_ENABLED,
        SETTING_AI_DAILY_LIMIT_DEFAULT,
        SETTING_AI_GLOBAL_DAILY_LIMIT,
        SETTING_MAINTENANCE_BANNER,
    )
    res = await db.execute(select(AppSetting).where(AppSetting.key.in_(keys)))
    by_key = {row.key: row.value for row in res.scalars().all()}
    return AdminSettingsResponse(
        allow_public_registration=parse_bool_setting(
            by_key.get(SETTING_ALLOW_PUBLIC_REGISTRATION), default=False
        ),
        ai_enabled=parse_bool_setting(
            by_key.get(SETTING_AI_ENABLED), default=DEFAULT_AI_ENABLED
        ),
        ai_daily_limit_default=parse_non_negative_int_setting(
            by_key.get(SETTING_AI_DAILY_LIMIT_DEFAULT),
            default=DEFAULT_AI_DAILY_LIMIT_DEFAULT,
        ),
        ai_global_daily_limit=parse_non_negative_int_setting(
            by_key.get(SETTING_AI_GLOBAL_DAILY_LIMIT),
            default=DEFAULT_AI_GLOBAL_DAILY_LIMIT,
        ),
        maintenance_banner=(
            by_key.get(SETTING_MAINTENANCE_BANNER, DEFAULT_MAINTENANCE_BANNER) or ""
        ).strip(),
    )


async def _upsert_setting(db: AsyncSession, key: str, value: str) -> None:
    row = await db.get(AppSetting, key)
    if row is None:
        db.add(AppSetting(key=key, value=value))
    else:
        row.value = value


async def _count_active_admins(db: AsyncSession) -> int:
    cnt = (
        await db.execute(
            select(func.count(User.id)).where(
                User.is_admin.is_(True),
                User.is_active.is_(True),
            )
        )
    ).scalar_one()
    return int(cnt or 0)


async def _serialize_single_user(
    db: AsyncSession,
    user_id: UUID,
) -> AdminUserItem:
    res = await db.execute(
        select(User)
        .options(selectinload(User.household), selectinload(User.profile))
        .where(User.id == user_id)
    )
    user = res.scalar_one()

    day_start_utc, day_end_utc = paris_day_utc_bounds()
    seven_days_ago = datetime.now(UTC) - timedelta(days=7)

    max_food_date = (
        await db.execute(
            select(func.max(FoodLog.logged_date)).where(FoodLog.user_id == user.id)
        )
    ).scalar_one_or_none()
    food_logs_count = int(
        (
            await db.execute(
                select(func.count(FoodLog.id)).where(FoodLog.user_id == user.id)
            )
        ).scalar_one()
        or 0
    )

    max_weight_dt = (
        await db.execute(
            select(func.max(WeightLog.measured_at)).where(WeightLog.user_id == user.id)
        )
    ).scalar_one_or_none()
    max_weight_date = to_local_date(max_weight_dt) if max_weight_dt is not None else None

    last_activity: date | None = (
        max(max_food_date, max_weight_date)
        if (max_food_date and max_weight_date)
        else (max_food_date or max_weight_date)
    )

    ai_calls_today = int(
        (
            await db.execute(
                select(func.count(AiUsageLog.id)).where(
                    AiUsageLog.user_id == user.id,
                    AiUsageLog.status == AI_STATUS_OK,
                    AiUsageLog.created_at >= day_start_utc,
                    AiUsageLog.created_at < day_end_utc,
                )
            )
        ).scalar_one()
        or 0
    )
    ai_calls_7d = int(
        (
            await db.execute(
                select(func.count(AiUsageLog.id)).where(
                    AiUsageLog.user_id == user.id,
                    AiUsageLog.status == AI_STATUS_OK,
                    AiUsageLog.created_at >= seven_days_ago,
                )
            )
        ).scalar_one()
        or 0
    )

    return AdminUserItem(
        id=user.id,
        username=user.username,
        email=user.email,
        display_name=user.display_name,
        is_admin=bool(user.is_admin),
        is_active=bool(user.is_active),
        household_id=user.household_id,
        household_name=user.household.name if user.household is not None else None,
        created_at=user.created_at,
        onboarding_completed=(
            bool(user.profile.onboarding_completed) if user.profile is not None else False
        ),
        last_activity_date=last_activity,
        last_active_at=user.last_active_at,
        ai_calls_today=ai_calls_today,
        ai_calls_7d=ai_calls_7d,
        ai_daily_limit_override=user.ai_daily_limit_override,
        food_logs_count=food_logs_count,
        token_version=int(user.token_version or 1),
    )


async def _load_all_users_serialized(db: AsyncSession) -> list[AdminUserItem]:
    users_res = await db.execute(
        select(User)
        .options(selectinload(User.household), selectinload(User.profile))
        .order_by(User.is_admin.desc(), User.created_at.asc())
    )
    users = list(users_res.scalars().all())
    if not users:
        return []

    day_start_utc, day_end_utc = paris_day_utc_bounds()
    seven_days_ago = datetime.now(UTC) - timedelta(days=7)

    food_stats_rows = (
        await db.execute(
            select(
                FoodLog.user_id,
                func.max(FoodLog.logged_date),
                func.count(FoodLog.id),
            ).group_by(FoodLog.user_id)
        )
    ).all()
    last_food_by_user: dict[UUID, date] = {}
    food_logs_count_by_user: dict[UUID, int] = {}
    for uid, max_d, cnt in food_stats_rows:
        if max_d is not None:
            last_food_by_user[uid] = max_d
        food_logs_count_by_user[uid] = int(cnt or 0)

    last_weight_by_user: dict[UUID, date] = {
        row[0]: to_local_date(row[1])
        for row in (
            await db.execute(
                select(WeightLog.user_id, func.max(WeightLog.measured_at)).group_by(
                    WeightLog.user_id
                )
            )
        ).all()
        if row[1] is not None
    }

    ai_today_by_user: dict[UUID, int] = {
        row[0]: int(row[1] or 0)
        for row in (
            await db.execute(
                select(AiUsageLog.user_id, func.count(AiUsageLog.id))
                .where(
                    AiUsageLog.user_id.is_not(None),
                    AiUsageLog.status == AI_STATUS_OK,
                    AiUsageLog.created_at >= day_start_utc,
                    AiUsageLog.created_at < day_end_utc,
                )
                .group_by(AiUsageLog.user_id)
            )
        ).all()
    }

    ai_7d_by_user: dict[UUID, int] = {
        row[0]: int(row[1] or 0)
        for row in (
            await db.execute(
                select(AiUsageLog.user_id, func.count(AiUsageLog.id))
                .where(
                    AiUsageLog.user_id.is_not(None),
                    AiUsageLog.status == AI_STATUS_OK,
                    AiUsageLog.created_at >= seven_days_ago,
                )
                .group_by(AiUsageLog.user_id)
            )
        ).all()
    }

    items: list[AdminUserItem] = []
    for u in users:
        lf = last_food_by_user.get(u.id)
        lw = last_weight_by_user.get(u.id)
        last_act = max(lf, lw) if (lf and lw) else (lf or lw)
        items.append(
            AdminUserItem(
                id=u.id,
                username=u.username,
                email=u.email,
                display_name=u.display_name,
                is_admin=bool(u.is_admin),
                is_active=bool(u.is_active),
                household_id=u.household_id,
                household_name=u.household.name if u.household is not None else None,
                created_at=u.created_at,
                onboarding_completed=(
                    bool(u.profile.onboarding_completed)
                    if u.profile is not None
                    else False
                ),
                last_activity_date=last_act,
                last_active_at=u.last_active_at,
                ai_calls_today=ai_today_by_user.get(u.id, 0),
                ai_calls_7d=ai_7d_by_user.get(u.id, 0),
                ai_daily_limit_override=u.ai_daily_limit_override,
                food_logs_count=food_logs_count_by_user.get(u.id, 0),
                token_version=int(u.token_version or 1),
            )
        )
    return items


async def _serialize_single_household(
    db: AsyncSession,
    household: Household,
) -> AdminHouseholdItem:
    member_cnt = int(
        (
            await db.execute(
                select(func.count(User.id)).where(User.household_id == household.id)
            )
        ).scalar_one()
        or 0
    )
    recipe_cnt = int(
        (
            await db.execute(
                select(func.count(Recipe.id)).where(Recipe.household_id == household.id)
            )
        ).scalar_one()
        or 0
    )
    custom_cnt = int(
        (
            await db.execute(
                select(func.count(Food.id)).where(
                    Food.source == FoodSource.CUSTOM,
                    Food.household_id == household.id,
                )
            )
        ).scalar_one()
        or 0
    )
    return AdminHouseholdItem(
        id=household.id,
        name=household.name,
        created_at=household.created_at,
        members_count=member_cnt,
        member_count=member_cnt,
        recipes_count=recipe_cnt,
        custom_foods_count=custom_cnt,
    )


async def _load_all_households_serialized(db: AsyncSession) -> list[AdminHouseholdItem]:
    hh_res = await db.execute(select(Household).order_by(Household.id.asc()))
    households = list(hh_res.scalars().all())
    if not households:
        return []

    member_counts = {
        row[0]: int(row[1])
        for row in (
            await db.execute(
                select(User.household_id, func.count(User.id))
                .where(User.household_id.is_not(None))
                .group_by(User.household_id)
            )
        ).all()
    }
    recipe_counts = {
        row[0]: int(row[1])
        for row in (
            await db.execute(
                select(Recipe.household_id, func.count(Recipe.id))
                .where(Recipe.household_id.is_not(None))
                .group_by(Recipe.household_id)
            )
        ).all()
    }
    custom_food_counts = {
        row[0]: int(row[1])
        for row in (
            await db.execute(
                select(Food.household_id, func.count(Food.id))
                .where(
                    Food.source == FoodSource.CUSTOM,
                    Food.household_id.is_not(None),
                )
                .group_by(Food.household_id)
            )
        ).all()
    }

    return [
        AdminHouseholdItem(
            id=hh.id,
            name=hh.name,
            created_at=hh.created_at,
            members_count=member_counts.get(hh.id, 0),
            member_count=member_counts.get(hh.id, 0),
            recipes_count=recipe_counts.get(hh.id, 0),
            custom_foods_count=custom_food_counts.get(hh.id, 0),
        )
        for hh in households
    ]


@router.get("/overview", response_model=AdminOverviewResponse)
async def get_admin_overview(
    db: AsyncSession = Depends(get_db),
) -> AdminOverviewResponse:
    """Return full sysadmin cockpit telemetry, volumetry, AI stats, settings, households, and users."""
    t0 = time_mod.perf_counter()
    db_size_res = await db.execute(text("SELECT pg_database_size(current_database())"))
    db_latency_ms = round((time_mod.perf_counter() - t0) * 1000.0, 2)
    db_size_bytes = int(db_size_res.scalar_one() or 0)

    admin_settings = await _load_admin_settings(db)
    households = await _load_all_households_serialized(db)
    users = await _load_all_users_serialized(db)

    # Food catalog counts by source
    food_source_rows = (
        await db.execute(
            select(Food.source, func.count(Food.id)).group_by(Food.source)
        )
    ).all()
    foods_by_source = {row[0]: int(row[1] or 0) for row in food_source_rows}

    recipes_total = int(
        (await db.execute(select(func.count(Recipe.id)))).scalar_one() or 0
    )
    food_logs_total = int(
        (await db.execute(select(func.count(FoodLog.id)))).scalar_one() or 0
    )
    weigh_ins_total = int(
        (await db.execute(select(func.count(WeightLog.id)))).scalar_one() or 0
    )

    counts = AdminVolumetryCounts(
        users_total=len(users),
        users_active=sum(1 for u in users if u.is_active),
        households_total=len(households),
        foods_ciqual=foods_by_source.get(FoodSource.CIQUAL, 0),
        foods_off=foods_by_source.get(FoodSource.OFF, 0),
        foods_custom=foods_by_source.get(FoodSource.CUSTOM, 0),
        recipes_total=recipes_total,
        food_logs_total=food_logs_total,
        weigh_ins_total=weigh_ins_total,
    )

    # AI telemetry windows
    day_start_utc, day_end_utc = paris_day_utc_bounds()
    now_utc = datetime.now(UTC)
    since_7d = now_utc - timedelta(days=7)
    since_30d = now_utc - timedelta(days=30)

    calls_today = int(
        (
            await db.execute(
                select(func.count(AiUsageLog.id)).where(
                    AiUsageLog.status == AI_STATUS_OK,
                    AiUsageLog.created_at >= day_start_utc,
                    AiUsageLog.created_at < day_end_utc,
                )
            )
        ).scalar_one()
        or 0
    )
    calls_7d = int(
        (
            await db.execute(
                select(func.count(AiUsageLog.id)).where(
                    AiUsageLog.status == AI_STATUS_OK,
                    AiUsageLog.created_at >= since_7d,
                )
            )
        ).scalar_one()
        or 0
    )
    calls_30d = int(
        (
            await db.execute(
                select(func.count(AiUsageLog.id)).where(
                    AiUsageLog.status == AI_STATUS_OK,
                    AiUsageLog.created_at >= since_30d,
                )
            )
        ).scalar_one()
        or 0
    )
    errors_7d = int(
        (
            await db.execute(
                select(func.count(AiUsageLog.id)).where(
                    AiUsageLog.status == AI_STATUS_ERROR,
                    AiUsageLog.created_at >= since_7d,
                )
            )
        ).scalar_one()
        or 0
    )
    quota_blocked_7d = int(
        (
            await db.execute(
                select(func.count(AiUsageLog.id)).where(
                    AiUsageLog.status == AI_STATUS_QUOTA_BLOCKED,
                    AiUsageLog.created_at >= since_7d,
                )
            )
        ).scalar_one()
        or 0
    )

    tokens_row = (
        await db.execute(
            select(
                func.coalesce(func.sum(AiUsageLog.prompt_tokens), 0),
                func.coalesce(func.sum(AiUsageLog.response_tokens), 0),
            ).where(AiUsageLog.created_at >= since_7d)
        )
    ).one()
    prompt_tokens_7d = int(tokens_row[0] or 0)
    response_tokens_7d = int(tokens_row[1] or 0)
    tokens_7d = prompt_tokens_7d + response_tokens_7d

    attempts_7d = calls_7d + errors_7d
    error_rate_7d = (
        round((errors_7d / attempts_7d) * 100.0, 1) if attempts_7d > 0 else 0.0
    )

    feature_rows = (
        await db.execute(
            select(
                AiUsageLog.feature,
                func.sum(
                    case(
                        (
                            (AiUsageLog.status == AI_STATUS_OK)
                            & (AiUsageLog.created_at >= day_start_utc)
                            & (AiUsageLog.created_at < day_end_utc),
                            1,
                        ),
                        else_=0,
                    )
                ),
                func.sum(
                    case(
                        (
                            (AiUsageLog.status == AI_STATUS_OK)
                            & (AiUsageLog.created_at >= since_7d),
                            1,
                        ),
                        else_=0,
                    )
                ),
                func.sum(
                    case(
                        (AiUsageLog.status == AI_STATUS_OK, 1),
                        else_=0,
                    )
                ),
                func.sum(
                    case(
                        (
                            (AiUsageLog.status == AI_STATUS_ERROR)
                            & (AiUsageLog.created_at >= since_7d),
                            1,
                        ),
                        else_=0,
                    )
                ),
                func.avg(
                    case(
                        (AiUsageLog.status == AI_STATUS_OK, AiUsageLog.latency_ms),
                        else_=None,
                    )
                ),
            )
            .where(AiUsageLog.created_at >= since_30d)
            .group_by(AiUsageLog.feature)
        )
    ).all()

    by_feature = sorted(
        [
            AdminAiFeatureStat(
                feature=str(row[0]),
                calls_today=int(row[1] or 0),
                calls_7d=int(row[2] or 0),
                calls_30d=int(row[3] or 0),
                errors_7d=int(row[4] or 0),
                avg_latency_ms=int(round(float(row[5] or 0.0))),
            )
            for row in feature_rows
        ],
        key=lambda item: (-item.calls_7d, -item.calls_30d, item.feature),
    )

    global_limit = admin_settings.ai_global_daily_limit
    global_remaining = (
        None if global_limit == 0 else max(0, global_limit - calls_today)
    )

    ai_telemetry = AdminAiTelemetry(
        ai_enabled=admin_settings.ai_enabled,
        calls_today=calls_today,
        calls_7d=calls_7d,
        calls_30d=calls_30d,
        errors_7d=errors_7d,
        quota_blocked_7d=quota_blocked_7d,
        error_rate_7d=error_rate_7d,
        tokens_7d=tokens_7d,
        prompt_tokens_7d=prompt_tokens_7d,
        response_tokens_7d=response_tokens_7d,
        global_daily_limit=global_limit,
        global_remaining_today=global_remaining,
        by_feature=by_feature,
    )

    system_health = AdminSystemHealth(
        db_status="ok",
        db_latency_ms=db_latency_ms,
        db_size_bytes=db_size_bytes,
        uptime_seconds=get_uptime_seconds(),
        python_version=platform.python_version(),
        fastapi_version=fastapi.__version__,
        gemini_configured=bool(
            settings.GEMINI_API_KEY and settings.GEMINI_API_KEY.strip()
        ),
        gemini_model=settings.GEMINI_VISION_MODEL,
    )

    return AdminOverviewResponse(
        system=system_health,
        counts=counts,
        ai_telemetry=ai_telemetry,
        settings=admin_settings,
        allow_public_registration=admin_settings.allow_public_registration,
        households=households,
        users=users,
    )


@router.get("/ai-logs", response_model=AdminAiLogsResponse)
async def list_ai_logs_admin(
    limit: int = Query(default=50, ge=1, le=200),
    feature: str | None = Query(default=None),
    status_filter: str | None = Query(default=None, alias="status"),
    db: AsyncSession = Depends(get_db),
) -> AdminAiLogsResponse:
    """List recent AI telemetry log entries with optional feature and status filters."""
    filters = []
    if feature and feature.strip():
        filters.append(AiUsageLog.feature == feature.strip())
    if status_filter and status_filter.strip():
        filters.append(AiUsageLog.status == status_filter.strip())

    count_stmt = select(func.count(AiUsageLog.id))
    rows_stmt = (
        select(AiUsageLog, User.username, User.display_name)
        .outerjoin(User, User.id == AiUsageLog.user_id)
        .order_by(AiUsageLog.created_at.desc())
        .limit(limit)
    )
    if filters:
        count_stmt = count_stmt.where(*filters)
        rows_stmt = rows_stmt.where(*filters)

    total = int((await db.execute(count_stmt)).scalar_one() or 0)
    rows = (await db.execute(rows_stmt)).all()

    items = [
        AdminAiLogItem(
            id=log.id,
            user_id=log.user_id,
            username=username,
            display_name=display_name,
            feature=log.feature,
            model=log.model,
            prompt_tokens=log.prompt_tokens,
            response_tokens=log.response_tokens,
            latency_ms=int(log.latency_ms or 0),
            status=log.status,
            error_message=log.error_message,
            created_at=log.created_at,
        )
        for log, username, display_name in rows
    ]
    return AdminAiLogsResponse(total=total, items=items)


@router.delete("/ai-logs", response_model=AdminPurgeAiLogsResponse)
async def purge_ai_logs_admin(
    older_than_days: int = Query(default=30, ge=0, le=3650),
    db: AsyncSession = Depends(get_db),
) -> AdminPurgeAiLogsResponse:
    """Purge AI telemetry logs older than `older_than_days` days."""
    cutoff = datetime.now(UTC) - timedelta(days=older_than_days)
    res = await db.execute(
        delete(AiUsageLog).where(AiUsageLog.created_at < cutoff)
    )
    await db.commit()
    deleted_count = int(res.rowcount or 0)
    return AdminPurgeAiLogsResponse(
        deleted_count=deleted_count,
        older_than_days=older_than_days,
        message=(
            f"{deleted_count} entrée(s) de journal IA supprimée(s) "
            f"(antérieures à {older_than_days} jour(s))."
        ),
    )


@router.get("/users", response_model=list[AdminUserItem])
async def list_users_admin(
    db: AsyncSession = Depends(get_db),
) -> list[AdminUserItem]:
    """List all users with household, last activity, AI consumption, and log counts."""
    return await _load_all_users_serialized(db)


@router.post("/users", response_model=AdminUserItem, status_code=status.HTTP_201_CREATED)
async def create_user_admin(
    payload: AdminCreateUserRequest,
    db: AsyncSession = Depends(get_db),
) -> AdminUserItem:
    """Create a user account ready for onboarding, in an existing or newly created household."""
    raw_username = payload.username.strip()
    if not raw_username:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="L'identifiant est requis.",
        )

    if "@" in raw_username and not (payload.email and payload.email.strip()):
        clean_email = raw_username.lower()
        clean_username = raw_username.split("@", 1)[0].strip() or raw_username.lower()
    else:
        clean_username = raw_username
        if payload.email and payload.email.strip():
            clean_email = payload.email.strip().lower()
        else:
            base_slug = _slugify_email_local(clean_username)
            clean_email = f"{base_slug}@malvifactor.local"
            suffix = 2
            while True:
                check_mail = await db.execute(
                    select(User.id).where(func.lower(User.email) == clean_email)
                )
                if check_mail.scalar_one_or_none() is None:
                    break
                clean_email = f"{base_slug}{suffix}@malvifactor.local"
                suffix += 1

    if not _is_valid_email_format(clean_email):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Adresse email invalide.",
        )

    existing_res = await db.execute(
        select(User).where(
            (func.lower(User.username) == clean_username.lower())
            | (func.lower(User.email) == clean_email.lower())
        )
    )
    if existing_res.scalar_one_or_none() is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Un compte avec cet identifiant ou cet email existe déjà.",
        )

    target_household_id: int | None = None
    new_hh_name = (payload.new_household_name or "").strip()
    if new_hh_name:
        dup_hh = await db.execute(
            select(Household.id).where(func.lower(Household.name) == new_hh_name.lower())
        )
        if dup_hh.scalar_one_or_none() is not None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Un foyer nommé « {new_hh_name} » existe déjà.",
            )
        new_hh = Household(name=new_hh_name)
        db.add(new_hh)
        await db.flush()
        target_household_id = new_hh.id
    elif payload.household_id is not None:
        hh = await db.get(Household, payload.household_id)
        if hh is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Foyer sélectionné introuvable.",
            )
        target_household_id = hh.id
    else:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Sélectionnez un foyer existant ou créez un nouveau foyer.",
        )

    clean_display = (payload.display_name or "").strip() or clean_username

    user = User(
        username=clean_username,
        email=clean_email,
        display_name=clean_display,
        hashed_password=hash_password(payload.password),
        is_admin=bool(payload.is_admin),
        is_active=True,
        token_version=1,
        ai_daily_limit_override=payload.ai_daily_limit_override,
        household_id=target_household_id,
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
    db.add(user)
    await db.commit()
    return await _serialize_single_user(db, user.id)


@router.patch("/users/{user_id}", response_model=AdminUserItem)
async def update_user_admin(
    user_id: UUID,
    payload: AdminUpdateUserRequest,
    current_admin: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> AdminUserItem:
    """Update a user's profile fields, household, AI quota override, active or admin status."""
    user = await db.get(User, user_id)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Utilisateur introuvable.",
        )

    active_admin_count = await _count_active_admins(db)
    target_currently_active_admin = bool(user.is_admin and user.is_active)

    try:
        validate_admin_user_mutation(
            actor_user_id=current_admin.id,
            target_user_id=user.id,
            new_is_active=payload.is_active,
            new_is_admin=payload.is_admin,
            target_currently_active_admin=target_currently_active_admin,
            active_admin_count=active_admin_count,
        )
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(exc),
        ) from exc

    fields_set = payload.model_fields_set

    if "display_name" in fields_set and payload.display_name is not None:
        clean_display = payload.display_name.strip()
        if not clean_display:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Le nom affiché ne peut pas être vide.",
            )
        user.display_name = clean_display

    if "username" in fields_set and payload.username is not None:
        clean_username = payload.username.strip()
        if len(clean_username) < 2:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="L'identifiant doit contenir au moins 2 caractères.",
            )
        dup_u = await db.execute(
            select(User.id).where(
                func.lower(User.username) == clean_username.lower(),
                User.id != user.id,
            )
        )
        if dup_u.scalar_one_or_none() is not None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"L'identifiant « {clean_username} » est déjà utilisé.",
            )
        user.username = clean_username

    if "email" in fields_set and payload.email is not None:
        clean_email = payload.email.strip().lower()
        if not _is_valid_email_format(clean_email):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Adresse email invalide.",
            )
        dup_e = await db.execute(
            select(User.id).where(
                func.lower(User.email) == clean_email,
                User.id != user.id,
            )
        )
        if dup_e.scalar_one_or_none() is not None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"L'adresse email « {clean_email} » est déjà utilisée.",
            )
        user.email = clean_email

    if "household_id" in fields_set and payload.household_id is not None:
        hh = await db.get(Household, payload.household_id)
        if hh is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Foyer introuvable.",
            )
        user.household_id = hh.id

    if "ai_daily_limit_override" in fields_set:
        user.ai_daily_limit_override = payload.ai_daily_limit_override

    if payload.is_active is not None:
        was_active = bool(user.is_active)
        user.is_active = payload.is_active
        if was_active and not payload.is_active:
            user.token_version = int(user.token_version or 1) + 1

    if payload.is_admin is not None:
        user.is_admin = payload.is_admin

    await db.commit()
    return await _serialize_single_user(db, user.id)


@router.post("/users/{user_id}/reset-password")
async def reset_user_password_admin(
    user_id: UUID,
    payload: AdminResetPasswordRequest,
    db: AsyncSession = Depends(get_db),
) -> dict[str, Any]:
    """Reset a user's password with Argon2 hashing and revoke existing sessions."""
    user = await db.get(User, user_id)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Utilisateur introuvable.",
        )

    user.hashed_password = hash_password(payload.new_password)
    user.token_version = int(user.token_version or 1) + 1
    await db.commit()
    return {
        "message": "Mot de passe réinitialisé et sessions précédentes révoquées.",
        "token_version": user.token_version,
    }


@router.post("/users/{user_id}/revoke-sessions")
async def revoke_user_sessions_admin(
    user_id: UUID,
    db: AsyncSession = Depends(get_db),
) -> dict[str, Any]:
    """Increment `token_version` to immediately log out all devices for this user."""
    user = await db.get(User, user_id)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Utilisateur introuvable.",
        )

    user.token_version = int(user.token_version or 1) + 1
    await db.commit()
    return {
        "message": f"Toutes les sessions de « {user.username} » ont été révoquées.",
        "token_version": user.token_version,
    }


@router.delete("/users/{user_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_user_admin(
    user_id: UUID,
    current_admin: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> Response:
    """Delete a user cleanly (forbids self-deletion and deleting the last active admin)."""
    user = await db.get(User, user_id)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Utilisateur introuvable.",
        )

    active_admin_count = await _count_active_admins(db)
    target_currently_active_admin = bool(user.is_admin and user.is_active)

    try:
        validate_admin_user_deletion(
            actor_user_id=current_admin.id,
            target_user_id=user.id,
            target_currently_active_admin=target_currently_active_admin,
            active_admin_count=active_admin_count,
        )
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(exc),
        ) from exc

    # Reassign shared household recipes to another household member when possible
    if user.household_id is not None:
        other_member_res = await db.execute(
            select(User.id)
            .where(User.household_id == user.household_id, User.id != user.id)
            .limit(1)
        )
        other_member_id = other_member_res.scalar_one_or_none()
        if other_member_id is not None:
            await db.execute(
                update(Recipe)
                .where(
                    Recipe.household_id == user.household_id,
                    Recipe.created_by_user_id == user.id,
                )
                .values(created_by_user_id=other_member_id)
            )

    # Detach telemetry/custom-food authorship and remove personal tracking records cleanly
    await db.execute(
        update(AiUsageLog)
        .where(AiUsageLog.user_id == user.id)
        .values(user_id=None)
    )
    await db.execute(
        update(Food)
        .where(Food.created_by_user_id == user.id)
        .values(created_by_user_id=None)
    )
    await db.execute(delete(FoodLog).where(FoodLog.user_id == user.id))
    await db.execute(delete(WeightLog).where(WeightLog.user_id == user.id))
    await db.execute(delete(WeeklyCheckin).where(WeeklyCheckin.user_id == user.id))
    await db.execute(delete(TargetHistory).where(TargetHistory.user_id == user.id))
    await db.execute(delete(Recipe).where(Recipe.created_by_user_id == user.id))

    await db.delete(user)
    await db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get("/households", response_model=list[AdminHouseholdItem])
async def list_households_admin(
    db: AsyncSession = Depends(get_db),
) -> list[AdminHouseholdItem]:
    """List all households with live member, custom food, and recipe counts."""
    return await _load_all_households_serialized(db)


@router.post(
    "/households",
    response_model=AdminHouseholdItem,
    status_code=status.HTTP_201_CREATED,
)
async def create_household_admin(
    payload: AdminHouseholdCreateRequest,
    db: AsyncSession = Depends(get_db),
) -> AdminHouseholdItem:
    """Create a new isolated household."""
    clean_name = payload.name.strip()
    if not clean_name:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Le nom du foyer ne peut pas être vide.",
        )
    dup = await db.execute(
        select(Household.id).where(func.lower(Household.name) == clean_name.lower())
    )
    if dup.scalar_one_or_none() is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Un foyer nommé « {clean_name} » existe déjà.",
        )
    hh = Household(name=clean_name)
    db.add(hh)
    await db.commit()
    await db.refresh(hh)
    return await _serialize_single_household(db, hh)


@router.patch("/households/{household_id}", response_model=AdminHouseholdItem)
async def rename_household_admin(
    household_id: int,
    payload: AdminHouseholdUpdateRequest,
    db: AsyncSession = Depends(get_db),
) -> AdminHouseholdItem:
    """Rename an existing household."""
    hh = await db.get(Household, household_id)
    if hh is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Foyer introuvable.",
        )
    clean_name = payload.name.strip()
    if not clean_name:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Le nom du foyer ne peut pas être vide.",
        )
    dup = await db.execute(
        select(Household.id).where(
            func.lower(Household.name) == clean_name.lower(),
            Household.id != household_id,
        )
    )
    if dup.scalar_one_or_none() is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Un foyer nommé « {clean_name} » existe déjà.",
        )
    hh.name = clean_name
    await db.commit()
    await db.refresh(hh)
    return await _serialize_single_household(db, hh)


@router.delete("/households/{household_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_household_admin(
    household_id: int,
    db: AsyncSession = Depends(get_db),
) -> Response:
    """Delete an empty household (strictly returns 409 Conflict if it still has members)."""
    hh = await db.get(Household, household_id)
    if hh is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Foyer introuvable.",
        )

    member_count = int(
        (
            await db.execute(
                select(func.count(User.id)).where(User.household_id == household_id)
            )
        ).scalar_one()
        or 0
    )
    try:
        validate_household_deletion(member_count=member_count)
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=str(exc),
        ) from exc

    # Clean up orphan recipes first (cascades recipe_ingredients), then unreferenced custom foods
    await db.execute(delete(Recipe).where(Recipe.household_id == household_id))
    referenced_food_ids = select(RecipeIngredient.food_id).distinct()
    await db.execute(
        delete(Food).where(
            Food.source == FoodSource.CUSTOM,
            Food.household_id == household_id,
            Food.id.notin_(referenced_food_ids),
        )
    )
    await db.delete(hh)
    await db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get("/settings", response_model=AdminSettingsResponse)
async def get_admin_settings(
    db: AsyncSession = Depends(get_db),
) -> AdminSettingsResponse:
    """Read global application security, AI quota, and maintenance settings."""
    return await _load_admin_settings(db)


@router.patch("/settings", response_model=AdminSettingsResponse)
async def update_admin_settings(
    payload: AdminSettingsUpdateRequest,
    db: AsyncSession = Depends(get_db),
) -> AdminSettingsResponse:
    """Update one or more global settings (registration, AI kill switch, quotas, banner)."""
    fields_set = payload.model_fields_set

    if "allow_public_registration" in fields_set and payload.allow_public_registration is not None:
        await _upsert_setting(
            db,
            SETTING_ALLOW_PUBLIC_REGISTRATION,
            "true" if payload.allow_public_registration else "false",
        )
    if "ai_enabled" in fields_set and payload.ai_enabled is not None:
        await _upsert_setting(
            db,
            SETTING_AI_ENABLED,
            "true" if payload.ai_enabled else "false",
        )
    if "ai_daily_limit_default" in fields_set and payload.ai_daily_limit_default is not None:
        await _upsert_setting(
            db,
            SETTING_AI_DAILY_LIMIT_DEFAULT,
            str(max(0, int(payload.ai_daily_limit_default))),
        )
    if "ai_global_daily_limit" in fields_set and payload.ai_global_daily_limit is not None:
        await _upsert_setting(
            db,
            SETTING_AI_GLOBAL_DAILY_LIMIT,
            str(max(0, int(payload.ai_global_daily_limit))),
        )
    if "maintenance_banner" in fields_set and payload.maintenance_banner is not None:
        await _upsert_setting(
            db,
            SETTING_MAINTENANCE_BANNER,
            payload.maintenance_banner.strip()[:500],
        )

    await db.commit()
    return await _load_admin_settings(db)


@router.get("/backup/export")
async def export_backup_admin(
    include_password_hashes: bool = Query(default=False),
    db: AsyncSession = Depends(get_db),
) -> Response:
    """Export a complete pure-Python gzipped JSON backup (`.json.gz`) without `pg_dump`."""
    households = list(
        (await db.execute(select(Household).order_by(Household.id.asc()))).scalars().all()
    )
    app_settings = list(
        (await db.execute(select(AppSetting).order_by(AppSetting.key.asc()))).scalars().all()
    )
    users = list(
        (await db.execute(select(User).order_by(User.created_at.asc()))).scalars().all()
    )
    profiles = list(
        (await db.execute(select(UserProfile))).scalars().all()
    )
    custom_foods = list(
        (
            await db.execute(
                select(Food)
                .where(Food.source == FoodSource.CUSTOM)
                .order_by(Food.created_at.asc())
            )
        )
        .scalars()
        .all()
    )
    recipes = list(
        (
            await db.execute(
                select(Recipe)
                .options(selectinload(Recipe.ingredients))
                .order_by(Recipe.created_at.asc())
            )
        )
        .scalars()
        .all()
    )
    food_logs = list(
        (
            await db.execute(
                select(FoodLog).order_by(
                    FoodLog.logged_date.asc(),
                    FoodLog.logged_time.asc(),
                    FoodLog.created_at.asc(),
                )
            )
        )
        .scalars()
        .all()
    )
    weigh_ins = list(
        (
            await db.execute(
                select(WeightLog).order_by(WeightLog.measured_at.asc())
            )
        )
        .scalars()
        .all()
    )
    checkins = list(
        (
            await db.execute(
                select(WeeklyCheckin).order_by(
                    WeeklyCheckin.checkin_date.asc(),
                    WeeklyCheckin.created_at.asc(),
                )
            )
        )
        .scalars()
        .all()
    )
    target_history = list(
        (
            await db.execute(
                select(TargetHistory).order_by(
                    TargetHistory.effective_from.asc(),
                    TargetHistory.created_at.asc(),
                )
            )
        )
        .scalars()
        .all()
    )

    serialized_users = [
        serialize_user_for_backup(
            {
                "id": u.id,
                "username": u.username,
                "email": u.email,
                "display_name": u.display_name,
                "hashed_password": u.hashed_password,
                "is_admin": bool(u.is_admin),
                "is_active": bool(u.is_active),
                "token_version": int(u.token_version or 1),
                "last_active_at": u.last_active_at,
                "ai_daily_limit_override": u.ai_daily_limit_override,
                "household_id": u.household_id,
                "created_at": u.created_at,
            },
            include_password_hashes=include_password_hashes,
        )
        for u in users
    ]

    backup_payload: dict[str, Any] = {
        "metadata": {
            "app": settings.PROJECT_NAME,
            "schema_version": "2.0",
            "exported_at": datetime.now(UTC),
            "include_password_hashes": include_password_hashes,
            "counts": {
                "households": len(households),
                "app_settings": len(app_settings),
                "users": len(users),
                "user_profiles": len(profiles),
                "custom_foods": len(custom_foods),
                "recipes": len(recipes),
                "food_logs": len(food_logs),
                "weigh_ins": len(weigh_ins),
                "checkins": len(checkins),
                "target_history": len(target_history),
            },
        },
        "households": [
            {
                "id": hh.id,
                "name": hh.name,
                "created_at": hh.created_at,
            }
            for hh in households
        ],
        "app_settings": [
            {
                "key": s.key,
                "value": s.value,
                "updated_at": s.updated_at,
            }
            for s in app_settings
        ],
        "users": serialized_users,
        "user_profiles": [
            {
                "user_id": p.user_id,
                "sex": p.sex,
                "birth_date": p.birth_date,
                "height_cm": p.height_cm,
                "activity_level": p.activity_level,
                "goal_type": p.goal_type,
                "target_rate_kg_per_week": p.target_rate_kg_per_week,
                "protein_preference": p.protein_preference,
                "diet_style": p.diet_style,
                "checkin_day": p.checkin_day,
                "initial_tdee_kcal": p.initial_tdee_kcal,
                "current_tdee_kcal": p.current_tdee_kcal,
                "current_calorie_target": p.current_calorie_target,
                "current_protein_g": p.current_protein_g,
                "current_fat_g": p.current_fat_g,
                "current_carbs_g": p.current_carbs_g,
                "target_weight_kg": p.target_weight_kg,
                "goal_start_weight_kg": p.goal_start_weight_kg,
                "goal_started_at": p.goal_started_at,
                "onboarding_completed": bool(p.onboarding_completed),
                "updated_at": p.updated_at,
            }
            for p in profiles
        ],
        "custom_foods": [
            {
                "id": f.id,
                "source": f.source,
                "external_id": f.external_id,
                "name": f.name,
                "brand": f.brand,
                "stores": f.stores,
                "serving_size_g": f.serving_size_g,
                "serving_label": f.serving_label,
                "kcal_per_100g": f.kcal_per_100g,
                "protein_per_100g": f.protein_per_100g,
                "fat_per_100g": f.fat_per_100g,
                "carbs_per_100g": f.carbs_per_100g,
                "fiber_per_100g": f.fiber_per_100g,
                "created_by_user_id": f.created_by_user_id,
                "household_id": f.household_id,
                "created_at": f.created_at,
            }
            for f in custom_foods
        ],
        "recipes": [
            {
                "id": r.id,
                "name": r.name,
                "description": r.description,
                "total_weight_g": r.total_weight_g,
                "servings_count": r.servings_count,
                "kcal_per_100g": r.kcal_per_100g,
                "protein_per_100g": r.protein_per_100g,
                "fat_per_100g": r.fat_per_100g,
                "carbs_per_100g": r.carbs_per_100g,
                "created_by_user_id": r.created_by_user_id,
                "household_id": r.household_id,
                "is_shared": bool(r.is_shared),
                "created_at": r.created_at,
                "updated_at": r.updated_at,
                "ingredients": [
                    {
                        "id": ing.id,
                        "food_id": ing.food_id,
                        "quantity_g": ing.quantity_g,
                    }
                    for ing in r.ingredients
                ],
            }
            for r in recipes
        ],
        "food_logs": [
            {
                "id": fl.id,
                "user_id": fl.user_id,
                "logged_date": fl.logged_date,
                "logged_time": fl.logged_time,
                "food_id": fl.food_id,
                "recipe_id": fl.recipe_id,
                "custom_name": fl.custom_name,
                "quantity_g": fl.quantity_g,
                "kcal": fl.kcal,
                "protein_g": fl.protein_g,
                "fat_g": fl.fat_g,
                "carbs_g": fl.carbs_g,
                "created_at": fl.created_at,
            }
            for fl in food_logs
        ],
        "weigh_ins": [
            {
                "id": w.id,
                "user_id": w.user_id,
                "measured_at": w.measured_at,
                "weight_kg": w.weight_kg,
                "body_fat_pct": w.body_fat_pct,
                "trend_weight_kg": w.trend_weight_kg,
                "source": w.source,
                "created_at": w.created_at,
            }
            for w in weigh_ins
        ],
        "checkins": [
            {
                "id": c.id,
                "user_id": c.user_id,
                "checkin_date": c.checkin_date,
                "period_start": c.period_start,
                "period_end": c.period_end,
                "avg_intake_kcal": c.avg_intake_kcal,
                "days_logged_count": c.days_logged_count,
                "start_trend_weight_kg": c.start_trend_weight_kg,
                "end_trend_weight_kg": c.end_trend_weight_kg,
                "calculated_tdee_kcal": c.calculated_tdee_kcal,
                "new_calorie_target": c.new_calorie_target,
                "new_protein_g": c.new_protein_g,
                "new_fat_g": c.new_fat_g,
                "new_carbs_g": c.new_carbs_g,
                "accepted": bool(c.accepted),
                "weekly_recap_snapshot": c.weekly_recap_snapshot,
                "created_at": c.created_at,
            }
            for c in checkins
        ],
        "target_history": [
            {
                "id": th.id,
                "user_id": th.user_id,
                "effective_from": th.effective_from,
                "target_kcal": th.target_kcal,
                "target_protein_g": th.target_protein_g,
                "target_fat_g": th.target_fat_g,
                "target_carbs_g": th.target_carbs_g,
                "source": th.source,
                "created_at": th.created_at,
            }
            for th in target_history
        ],
    }

    filename, gz_bytes = build_backup_archive(backup_payload, now_paris=local_now())
    return Response(
        content=gz_bytes,
        media_type="application/gzip",
        headers={
            "Content-Disposition": f'attachment; filename="{filename}"',
            "Cache-Control": "no-store",
        },
    )
