from contextlib import asynccontextmanager

from fastapi import Depends, FastAPI, HTTPException, status
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware
from sqlalchemy import select, text
from sqlalchemy.ext.asyncio import AsyncSession

import app.models  # noqa: F401
from app.api.v1.router import api_router
from app.core import runtime_state  # noqa: F401
from app.core.config import settings
from app.core.database import AsyncSessionLocal, Base, engine, get_db
from app.core.timezone import to_local_date
from app.models.food import Food, FoodSource, Recipe
from app.models.tracking import TargetHistory, WeeklyCheckin
from app.models.user import AppSetting, Household, User, UserProfile
from app.services.access_control import (
    DEFAULT_AI_DAILY_LIMIT_DEFAULT,
    DEFAULT_AI_ENABLED,
    DEFAULT_AI_GLOBAL_DAILY_LIMIT,
    DEFAULT_HOUSEHOLD_NAME,
    DEFAULT_MAINTENANCE_BANNER,
    SETTING_AI_DAILY_LIMIT_DEFAULT,
    SETTING_AI_ENABLED,
    SETTING_AI_GLOBAL_DAILY_LIMIT,
    SETTING_ALLOW_PUBLIC_REGISTRATION,
    SETTING_MAINTENANCE_BANNER,
    matches_admin_username,
)
from app.services.serving_parser import parse_off_serving
from app.services.tdee_engine import recalculate_weight_trends


async def _backfill_target_history() -> None:
    """Idempotently backfill versioned target_history for existing users."""
    async with AsyncSessionLocal() as session:
        existing_users_res = await session.execute(
            select(TargetHistory.user_id).distinct()
        )
        users_with_history = set(existing_users_res.scalars().all())

        profiles_res = await session.execute(
            select(UserProfile, User).join(User, User.id == UserProfile.user_id)
        )
        inserted_any = False

        for profile, user in profiles_res.all():
            if profile.user_id in users_with_history:
                continue

            checkins_res = await session.execute(
                select(WeeklyCheckin)
                .where(
                    WeeklyCheckin.user_id == profile.user_id,
                    WeeklyCheckin.accepted.is_(True),
                )
                .order_by(
                    WeeklyCheckin.checkin_date.asc(),
                    WeeklyCheckin.created_at.asc(),
                )
            )
            by_date: dict = {}
            for chk in checkins_res.scalars().all():
                if chk.new_calorie_target > 0:
                    by_date[chk.checkin_date] = chk

            if by_date:
                for effective_date, chk in sorted(by_date.items()):
                    is_legacy_manual = (
                        chk.period_start == chk.checkin_date
                        and chk.period_end == chk.checkin_date
                        and chk.days_logged_count == 0
                    )
                    session.add(
                        TargetHistory(
                            user_id=profile.user_id,
                            effective_from=effective_date,
                            target_kcal=chk.new_calorie_target,
                            target_protein_g=chk.new_protein_g,
                            target_fat_g=chk.new_fat_g,
                            target_carbs_g=chk.new_carbs_g,
                            source="manual" if is_legacy_manual else "checkin",
                        )
                    )
                inserted_any = True
            elif profile.current_calorie_target > 0:
                session.add(
                    TargetHistory(
                        user_id=profile.user_id,
                        effective_from=to_local_date(user.created_at),
                        target_kcal=profile.current_calorie_target,
                        target_protein_g=profile.current_protein_g,
                        target_fat_g=profile.current_fat_g,
                        target_carbs_g=profile.current_carbs_g,
                        source="initial",
                    )
                )
                inserted_any = True

        if inserted_any:
            await session.commit()


async def _backfill_weight_trends_and_goal_starts() -> None:
    """Idempotently refresh EWMA weight trends and backfill goal_start_weight_kg / goal_started_at."""
    async with AsyncSessionLocal() as session:
        profiles_res = await session.execute(
            select(UserProfile, User).join(User, User.id == UserProfile.user_id)
        )
        rows = profiles_res.all()
        updated_profile = False

        for profile, user in rows:
            logs = await recalculate_weight_trends(
                session, profile.user_id, commit=False
            )
            if profile.goal_start_weight_kg is None or profile.goal_started_at is None:
                if logs:
                    first_w = logs[0]
                    if profile.goal_start_weight_kg is None:
                        profile.goal_start_weight_kg = round(
                            first_w.trend_weight_kg
                            if first_w.trend_weight_kg is not None
                            else first_w.weight_kg,
                            2,
                        )
                        updated_profile = True
                    if profile.goal_started_at is None:
                        profile.goal_started_at = to_local_date(first_w.measured_at)
                        updated_profile = True
                elif profile.goal_started_at is None:
                    profile.goal_started_at = to_local_date(user.created_at)
                    updated_profile = True

        if updated_profile or session.dirty:
            await session.commit()


async def _normalize_cached_food_servings() -> None:
    """Idempotently normalize legacy cached OFF serving labels and aberrant serving sizes."""
    async with AsyncSessionLocal() as session:
        res = await session.execute(
            select(Food).where(
                Food.source == FoodSource.OFF,
                Food.serving_label.is_not(None),
            )
        )
        updated = False
        for food in res.scalars().all():
            parsed_g, parsed_label = parse_off_serving(
                food.serving_size_g, food.serving_label
            )
            if parsed_g != food.serving_size_g or parsed_label != food.serving_label:
                food.serving_size_g = parsed_g
                food.serving_label = parsed_label
                updated = True

        # Clear any aberrant serving_size_g values (<= 0 or > 5000)
        bad_res = await session.execute(
            select(Food).where(
                Food.serving_size_g.is_not(None),
                (Food.serving_size_g <= 0.0) | (Food.serving_size_g > 5000.0),
            )
        )
        for food in bad_res.scalars().all():
            food.serving_size_g = None
            food.serving_label = None
            updated = True

        if updated:
            await session.commit()


async def _backfill_households_and_admin() -> None:
    """Idempotently seed settings, promote ADMIN_USERNAME, and backfill households."""
    async with AsyncSessionLocal() as session:
        changed = False

        # 1. Seed default app_settings idempotently (never overwrite admin choices)
        default_app_settings = {
            SETTING_ALLOW_PUBLIC_REGISTRATION: "false",
            SETTING_AI_ENABLED: "true" if DEFAULT_AI_ENABLED else "false",
            SETTING_AI_DAILY_LIMIT_DEFAULT: str(DEFAULT_AI_DAILY_LIMIT_DEFAULT),
            SETTING_AI_GLOBAL_DAILY_LIMIT: str(DEFAULT_AI_GLOBAL_DAILY_LIMIT),
            SETTING_MAINTENANCE_BANNER: DEFAULT_MAINTENANCE_BANNER,
        }
        for key, default_val in default_app_settings.items():
            existing_setting = await session.get(AppSetting, key)
            if existing_setting is None:
                session.add(AppSetting(key=key, value=default_val))
                changed = True

        # 2. Ensure default household ("Foyer Principal") exists
        hh_res = await session.execute(select(Household).order_by(Household.id.asc()))
        households = list(hh_res.scalars().all())
        default_household: Household | None = None
        for hh in households:
            if hh.name == DEFAULT_HOUSEHOLD_NAME:
                default_household = hh
                break
        if default_household is None:
            if households:
                default_household = households[0]
            else:
                default_household = Household(name=DEFAULT_HOUSEHOLD_NAME)
                session.add(default_household)
                await session.flush()
                changed = True

        # 3. Promote ADMIN_USERNAME & attach unassigned users to default household
        users_res = await session.execute(select(User))
        users = list(users_res.scalars().all())
        user_household_map: dict = {}
        for user in users:
            if (
                not user.is_admin
                and matches_admin_username(
                    username=user.username,
                    email=user.email,
                    admin_username=settings.ADMIN_USERNAME,
                )
            ):
                user.is_admin = True
                changed = True
            if user.household_id is None:
                user.household_id = default_household.id
                changed = True
            user_household_map[user.id] = user.household_id

        # 4. Backfill recipes missing household_id
        recipes_res = await session.execute(
            select(Recipe).where(Recipe.household_id.is_(None))
        )
        for recipe in recipes_res.scalars().all():
            recipe.household_id = (
                user_household_map.get(recipe.created_by_user_id)
                or default_household.id
            )
            changed = True

        # 5. Backfill custom foods missing household_id; ensure global catalog stays NULL
        custom_foods_res = await session.execute(
            select(Food).where(
                Food.source == FoodSource.CUSTOM,
                Food.household_id.is_(None),
            )
        )
        for food in custom_foods_res.scalars().all():
            food.household_id = (
                user_household_map.get(food.created_by_user_id)
                or default_household.id
            )
            changed = True

        global_foods_res = await session.execute(
            select(Food).where(
                Food.source != FoodSource.CUSTOM,
                Food.household_id.is_not(None),
            )
        )
        for food in global_foods_res.scalars().all():
            food.household_id = None
            changed = True

        # 6. Safely clear older duplicate external_id within same household / global OFF
        #    before creating PostgreSQL partial unique indexes (zero row deletion).
        dup_custom_res = await session.execute(
            select(Food)
            .where(
                Food.source == FoodSource.CUSTOM,
                Food.household_id.is_not(None),
                Food.external_id.is_not(None),
            )
            .order_by(Food.created_at.desc())
        )
        seen_custom_barcodes: set[tuple[int, str]] = set()
        for food in dup_custom_res.scalars().all():
            key = (food.household_id, food.external_id)
            if key in seen_custom_barcodes:
                food.external_id = None
                changed = True
            else:
                seen_custom_barcodes.add(key)

        dup_off_res = await session.execute(
            select(Food)
            .where(
                Food.source == FoodSource.OFF,
                Food.household_id.is_(None),
                Food.external_id.is_not(None),
            )
            .order_by(Food.created_at.asc())
        )
        seen_off_barcodes: set[str] = set()
        for food in dup_off_res.scalars().all():
            if food.external_id in seen_off_barcodes:
                food.external_id = None
                changed = True
            else:
                seen_off_barcodes.add(food.external_id)

        if changed:
            await session.commit()

    async with engine.begin() as conn:
        await conn.execute(
            text(
                "CREATE UNIQUE INDEX IF NOT EXISTS uq_foods_off_global_external_id "
                "ON foods (external_id) "
                "WHERE source = 'off' AND household_id IS NULL AND external_id IS NOT NULL;"
            )
        )
        await conn.execute(
            text(
                "CREATE UNIQUE INDEX IF NOT EXISTS uq_foods_custom_household_external_id "
                "ON foods (external_id, household_id) "
                "WHERE source = 'custom' AND household_id IS NOT NULL AND external_id IS NOT NULL;"
            )
        )


@asynccontextmanager
async def lifespan(_: FastAPI):
    """Create database tables, pg_trgm extension, and indexes on startup."""
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
        await conn.execute(
            text(
                "ALTER TABLE user_profiles "
                "ADD COLUMN IF NOT EXISTS target_weight_kg DOUBLE PRECISION;"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE user_profiles "
                "ADD COLUMN IF NOT EXISTS goal_start_weight_kg DOUBLE PRECISION;"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE user_profiles "
                "ADD COLUMN IF NOT EXISTS goal_started_at DATE;"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE user_profiles "
                "ADD COLUMN IF NOT EXISTS onboarding_completed BOOLEAN NOT NULL DEFAULT FALSE;"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE foods "
                "ADD COLUMN IF NOT EXISTS stores VARCHAR(255);"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE foods "
                "ADD COLUMN IF NOT EXISTS serving_size_g DOUBLE PRECISION;"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE foods "
                "ADD COLUMN IF NOT EXISTS serving_label VARCHAR(100);"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE foods "
                "ALTER COLUMN serving_size_g DROP NOT NULL;"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE foods "
                "ALTER COLUMN serving_size_g DROP DEFAULT;"
            )
        )
        await conn.execute(
            text(
                "UPDATE foods SET serving_size_g = NULL "
                "WHERE serving_label IS NULL AND serving_size_g = 100.0;"
            )
        )
        await conn.execute(text("CREATE EXTENSION IF NOT EXISTS pg_trgm;"))
        await conn.execute(text("CREATE EXTENSION IF NOT EXISTS unaccent;"))
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_foods_name_trgm "
                "ON foods USING gin (name gin_trgm_ops);"
            )
        )
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_foods_brand_trgm "
                "ON foods USING gin (brand gin_trgm_ops);"
            )
        )
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_food_logs_user_logged_date "
                "ON food_logs (user_id, logged_date);"
            )
        )
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_food_logs_user_logged_desc "
                "ON food_logs (user_id, logged_date DESC, logged_time DESC, created_at DESC);"
            )
        )
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_weight_logs_user_measured_at "
                "ON weight_logs (user_id, measured_at DESC);"
            )
        )
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_foods_custom_user_barcode "
                "ON foods (created_by_user_id, external_id) "
                "WHERE source = 'custom';"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE users "
                "ADD COLUMN IF NOT EXISTS is_admin BOOLEAN NOT NULL DEFAULT FALSE;"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE users "
                "ADD COLUMN IF NOT EXISTS is_active BOOLEAN NOT NULL DEFAULT TRUE;"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE users "
                "ADD COLUMN IF NOT EXISTS household_id INTEGER "
                "REFERENCES households(id) ON DELETE SET NULL;"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE foods "
                "ADD COLUMN IF NOT EXISTS household_id INTEGER "
                "REFERENCES households(id) ON DELETE SET NULL;"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE recipes "
                "ADD COLUMN IF NOT EXISTS household_id INTEGER "
                "REFERENCES households(id) ON DELETE SET NULL;"
            )
        )
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_users_household_id "
                "ON users (household_id);"
            )
        )
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_foods_household_id "
                "ON foods (household_id);"
            )
        )
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_recipes_household_id "
                "ON recipes (household_id);"
            )
        )
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_foods_custom_household_barcode "
                "ON foods (household_id, external_id) "
                "WHERE source = 'custom';"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE weekly_checkins "
                "ADD COLUMN IF NOT EXISTS weekly_recap_snapshot JSONB;"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE users "
                "ADD COLUMN IF NOT EXISTS token_version INTEGER NOT NULL DEFAULT 1;"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE users "
                "ADD COLUMN IF NOT EXISTS last_active_at TIMESTAMPTZ;"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE users "
                "ADD COLUMN IF NOT EXISTS ai_daily_limit_override INTEGER;"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE users "
                "ADD COLUMN IF NOT EXISTS weight_trend_mode VARCHAR(8) NOT NULL DEFAULT 'v2';"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE users "
                "ADD COLUMN IF NOT EXISTS weight_trend_use_goal BOOLEAN NOT NULL DEFAULT FALSE;"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE app_settings "
                "ALTER COLUMN value TYPE TEXT;"
            )
        )
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_ai_usage_logs_created_desc "
                "ON ai_usage_logs (created_at DESC);"
            )
        )
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_ai_usage_logs_user_created "
                "ON ai_usage_logs (user_id, created_at DESC);"
            )
        )
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_ai_usage_logs_feature_status_created "
                "ON ai_usage_logs (feature, status, created_at DESC);"
            )
        )
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_ai_diagnostics_user_created "
                "ON ai_diagnostics (user_id, created_at DESC);"
            )
        )
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_target_history_user_effective_desc "
                "ON target_history (user_id, effective_from DESC, created_at DESC);"
            )
        )
        await conn.execute(
            text(
                "ALTER TABLE food_logs "
                "ADD COLUMN IF NOT EXISTS added_by_user_id UUID "
                "REFERENCES users(id) ON DELETE SET NULL;"
            )
        )
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS idx_food_logs_added_by_user_id "
                "ON food_logs (added_by_user_id);"
            )
        )
    await _backfill_households_and_admin()
    await _backfill_target_history()
    await _backfill_weight_trends_and_goal_starts()
    await _normalize_cached_food_servings()
    yield
    await engine.dispose()


app = FastAPI(
    title=settings.PROJECT_NAME,
    version=settings.VERSION,
    lifespan=lifespan,
    docs_url="/docs",
    openapi_url="/openapi.json",
)

app.add_middleware(GZipMiddleware, minimum_size=500)
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.CORS_ORIGINS,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(api_router, prefix=settings.API_V1_STR)


@app.get("/api/health", tags=["health"])
async def health_check(db: AsyncSession = Depends(get_db)) -> dict[str, str]:
    """Verify API and PostgreSQL database connectivity."""
    try:
        await db.execute(text("SELECT 1"))
    except Exception as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Database connection failed",
        ) from exc
    return {"status": "ok", "database": "connected"}
