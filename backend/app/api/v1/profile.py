from datetime import date

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import delete, desc, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_current_user
from app.core.database import get_db
from app.core.timezone import local_today, to_local_date
from app.models.ai_usage import AiDiagnostic
from app.models.food import Food, FoodSource, Recipe
from app.models.tracking import FoodLog, TargetHistory, WeeklyCheckin, WeightLog
from app.models.user import (
    AppSetting,
    Sex,
    User,
    UserProfile,
)
from app.schemas.auth import HouseholdMemberBriefResponse
from app.schemas.profile import ProfileResponse, ProfileUpdate
from app.services.household_log_sharing import (
    HouseholdMemberBrief,
    compute_household_membership_info,
)
from app.services.access_control import (
    DEFAULT_AI_ENABLED,
    DEFAULT_MAINTENANCE_BANNER,
    SETTING_AI_ENABLED,
    SETTING_MAINTENANCE_BANNER,
    parse_bool_setting,
)
from app.services.tdee_engine import (
    calculate_macro_targets,
    compute_daily_tdee_series,
    normalize_target_rate,
    recalculate_weight_trends,
    refresh_profile_daily_tdee,
    upsert_target_history,
)
from app.services.weight_trend_service import normalize_weight_trend_mode

router = APIRouter(prefix="/profile", tags=["profile"])

ACTIVITY_MULTIPLIERS: dict[str, float] = {
    "sedentary": 1.2,
    "light": 1.375,
    "moderate": 1.55,
    "active": 1.725,
    "very_active": 1.9,
}

NEAT_BASE_MULTIPLIERS: dict[str, float] = {
    "sedentary_desk": 1.20,
    "lightly_active_daily": 1.30,
    "standing_active": 1.40,
    "very_mobile": 1.52,
}

WORKOUT_BONUS_PER_SESSION: dict[str, float] = {
    "strength": 0.035,
    "cardio": 0.050,
    "mixed": 0.042,
}


def _compute_age(birth_date: date) -> int:
    today = local_today()
    return (
        today.year
        - birth_date.year
        - ((today.month, today.day) < (birth_date.month, birth_date.day))
    )


def _calculate_initial_targets(
    profile: UserProfile,
    weight_kg: float,
    *,
    body_fat_pct: float | None = None,
    neat_level: str | None = None,
    workouts_per_week: int | None = None,
    workout_type: str | None = None,
    manual_initial_tdee_kcal: int | None = None,
) -> tuple[float, float, float, float, float]:
    """Compute initial TDEE (Katch-McArdle or Mifflin-St Jeor) and macro targets."""
    if manual_initial_tdee_kcal is not None and manual_initial_tdee_kcal > 0:
        tdee_kcal = float(manual_initial_tdee_kcal)
    else:
        if body_fat_pct is not None and 5.0 <= body_fat_pct <= 60.0:
            lbm = weight_kg * (1.0 - body_fat_pct / 100.0)
            bmr = 370.0 + 21.6 * lbm
        else:
            age = max(15, _compute_age(profile.birth_date))
            sex_offset = 5.0 if profile.sex == Sex.MALE else -161.0
            bmr = 10.0 * weight_kg + 6.25 * profile.height_cm - 5.0 * age + sex_offset

        if neat_level is not None or workouts_per_week is not None:
            neat_base = NEAT_BASE_MULTIPLIERS.get(
                neat_level or "lightly_active_daily", 1.30
            )
            bonus = WORKOUT_BONUS_PER_SESSION.get(
                workout_type or "mixed", 0.042
            )
            multiplier = neat_base + (workouts_per_week or 0) * bonus
        else:
            multiplier = ACTIVITY_MULTIPLIERS.get(profile.activity_level, 1.55)

        tdee_kcal = round(bmr * multiplier, 0)

    macros = calculate_macro_targets(profile, tdee_kcal, weight_kg)
    return (
        tdee_kcal,
        macros.calorie_target,
        macros.protein_g,
        macros.fat_g,
        macros.carbs_g,
    )


async def _get_or_create_profile(db: AsyncSession, user: User) -> UserProfile:
    result = await db.execute(
        select(UserProfile).where(UserProfile.user_id == user.id)
    )
    profile = result.scalar_one_or_none()
    if profile is None:
        profile = UserProfile(user_id=user.id)
        db.add(profile)
        await db.commit()
        await db.refresh(profile)
    return profile


async def _load_runtime_app_flags(db: AsyncSession) -> tuple[bool, str]:
    res = await db.execute(
        select(AppSetting).where(
            AppSetting.key.in_((SETTING_AI_ENABLED, SETTING_MAINTENANCE_BANNER))
        )
    )
    by_key = {row.key: row.value for row in res.scalars().all()}
    ai_enabled = parse_bool_setting(
        by_key.get(SETTING_AI_ENABLED), default=DEFAULT_AI_ENABLED
    )
    banner = (
        by_key.get(SETTING_MAINTENANCE_BANNER, DEFAULT_MAINTENANCE_BANNER) or ""
    ).strip()
    return ai_enabled, banner


async def _load_household_membership(
    db: AsyncSession,
    user: User,
) -> tuple[int, list[HouseholdMemberBrief]]:
    if user.household_id is None:
        return 1, []
    res = await db.execute(
        select(User).where(
            User.household_id == user.household_id,
            User.is_active.is_(True),
        )
    )
    members = list(res.scalars().all())
    return compute_household_membership_info(
        members,
        current_user_id=user.id,
        current_household_id=user.household_id,
    )


def _serialize_profile(
    profile: UserProfile,
    user: User,
    *,
    ai_enabled: bool = True,
    maintenance_banner: str = "",
    household_members_count: int = 1,
    other_household_members: list[HouseholdMemberBrief] | None = None,
) -> ProfileResponse:
    return ProfileResponse.model_validate(profile).model_copy(
        update={
            "is_admin": bool(user.is_admin),
            "household_id": user.household_id,
            "household_name": user.household.name if user.household is not None else None,
            "household_members_count": household_members_count,
            "other_household_members": [
                HouseholdMemberBriefResponse(
                    id=m.id,
                    display_name=m.display_name,
                    username=m.username,
                )
                for m in (other_household_members or [])
            ],
            "ai_enabled": ai_enabled,
            "maintenance_banner": maintenance_banner,
            "weight_trend_mode": normalize_weight_trend_mode(user.weight_trend_mode),
            "weight_trend_use_goal": bool(user.weight_trend_use_goal),
        }
    )


@router.get("", response_model=ProfileResponse)
async def get_profile(
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> ProfileResponse:
    """Retrieve the authenticated user's physiological profile, admin status, and household."""
    profile = await _get_or_create_profile(db, current_user)
    await refresh_profile_daily_tdee(db, profile, commit=True)
    ai_enabled, maintenance_banner = await _load_runtime_app_flags(db)
    hh_count, hh_others = await _load_household_membership(db, current_user)
    return _serialize_profile(
        profile,
        current_user,
        ai_enabled=ai_enabled,
        maintenance_banner=maintenance_banner,
        household_members_count=hh_count,
        other_household_members=hh_others,
    )


@router.put("", response_model=ProfileResponse)
async def update_profile(
    payload: ProfileUpdate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> ProfileResponse:
    """Update profile/strategy without retroactively altering initial_tdee_kcal or past targets."""
    profile = await _get_or_create_profile(db, current_user)
    was_onboarded = bool(profile.onboarding_completed)
    old_kcal = profile.current_calorie_target
    old_protein = profile.current_protein_g
    old_fat = profile.current_fat_g
    old_carbs = profile.current_carbs_g
    old_goal_type = profile.goal_type
    old_target_rate = profile.target_rate_kg_per_week
    old_target_weight = profile.target_weight_kg

    if payload.display_name is not None and payload.display_name.strip():
        current_user.display_name = payload.display_name.strip()

    weight_trend_pref_changed = False
    if payload.weight_trend_mode is not None:
        normalized_mode = normalize_weight_trend_mode(payload.weight_trend_mode)
        if current_user.weight_trend_mode != normalized_mode:
            current_user.weight_trend_mode = normalized_mode
            weight_trend_pref_changed = True
    if payload.weight_trend_use_goal is not None:
        new_use_goal = bool(payload.weight_trend_use_goal)
        if bool(current_user.weight_trend_use_goal) != new_use_goal:
            current_user.weight_trend_use_goal = new_use_goal
            weight_trend_pref_changed = True

    update_data = payload.model_dump(
        exclude_unset=True,
        exclude={
            "recalculate_targets",
            "reset_initial_tdee",
            "reference_weight_kg",
            "display_name",
            "weight_kg",
            "body_fat_pct",
            "neat_level",
            "workouts_per_week",
            "workout_type",
            "manual_initial_tdee_kcal",
            "weight_trend_mode",
            "weight_trend_use_goal",
        },
    )
    for field, value in update_data.items():
        setattr(profile, field, value)

    # Strictly enforce target_rate_kg_per_week sign/zero invariant against goal_type.
    profile.target_rate_kg_per_week = normalize_target_rate(
        profile.goal_type.value,
        profile.target_rate_kg_per_week,
    )

    if current_user.weight_trend_use_goal and (
        profile.goal_type != old_goal_type
        or profile.target_rate_kg_per_week != old_target_rate
    ):
        weight_trend_pref_changed = True

    if weight_trend_pref_changed:
        await recalculate_weight_trends(
            db,
            current_user.id,
            commit=False,
            user=current_user,
            profile=profile,
        )

    target_weight_changed = (
        "target_weight_kg" in update_data
        and profile.target_weight_kg != old_target_weight
    )
    goal_changed = (
        (not was_onboarded)
        or (profile.goal_type != old_goal_type)
        or target_weight_changed
    )

    # Only reset initial_tdee_kcal at onboarding, if missing, or when explicitly requested.
    should_reset_initial_tdee = (
        not was_onboarded
        or profile.initial_tdee_kcal <= 0
        or payload.manual_initial_tdee_kcal is not None
        or payload.reset_initial_tdee
    )
    should_recalculate = (
        payload.recalculate_targets
        or should_reset_initial_tdee
        or payload.neat_level is not None
        or payload.workouts_per_week is not None
    )

    latest_weight_value: float | None = None
    if should_recalculate or goal_changed:
        weight_kg = payload.weight_kg or payload.reference_weight_kg
        if weight_kg is None:
            latest_weight_result = await db.execute(
                select(WeightLog)
                .where(WeightLog.user_id == current_user.id)
                .order_by(desc(WeightLog.measured_at))
                .limit(1)
            )
            latest_weight = latest_weight_result.scalar_one_or_none()
            if latest_weight is not None:
                weight_kg = latest_weight.trend_weight_kg or latest_weight.weight_kg
        latest_weight_value = weight_kg

    if goal_changed:
        today = local_today()
        profile.goal_started_at = today
        if latest_weight_value is not None and latest_weight_value > 0:
            profile.goal_start_weight_kg = round(latest_weight_value, 2)

    if should_recalculate:
        weight_kg = latest_weight_value
        if (
            weight_kg is None
            and should_reset_initial_tdee
            and payload.manual_initial_tdee_kcal is None
        ):
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail=(
                    "reference_weight_kg is required to calculate initial TDEE "
                    "when no weight log exists"
                ),
            )

        if should_reset_initial_tdee:
            tdee_kcal, calorie_target, protein_g, fat_g, carbs_g = (
                _calculate_initial_targets(
                    profile,
                    weight_kg or 70.0,
                    body_fat_pct=payload.body_fat_pct,
                    neat_level=payload.neat_level,
                    workouts_per_week=payload.workouts_per_week,
                    workout_type=payload.workout_type,
                    manual_initial_tdee_kcal=payload.manual_initial_tdee_kcal,
                )
            )
            profile.initial_tdee_kcal = tdee_kcal
            profile.current_tdee_kcal = tdee_kcal
            series = await compute_daily_tdee_series(db, profile)
            if series.latest_tdee_kcal > 0:
                profile.current_tdee_kcal = series.latest_tdee_kcal
                macros = calculate_macro_targets(
                    profile,
                    profile.current_tdee_kcal,
                    weight_kg or series.end_trend_weight_kg,
                )
                calorie_target = macros.calorie_target
                protein_g = macros.protein_g
                fat_g = macros.fat_g
                carbs_g = macros.carbs_g
        else:
            # Post-onboarding update: never overwrite initial_tdee_kcal; base targets on live adaptive TDEE.
            series = await compute_daily_tdee_series(db, profile)
            effective_tdee = (
                series.latest_tdee_kcal
                if series.latest_tdee_kcal > 0
                else profile.current_tdee_kcal
            )
            profile.current_tdee_kcal = effective_tdee
            macros = calculate_macro_targets(
                profile,
                effective_tdee,
                weight_kg or series.end_trend_weight_kg,
            )
            calorie_target = macros.calorie_target
            protein_g = macros.protein_g
            fat_g = macros.fat_g
            carbs_g = macros.carbs_g

        profile.current_calorie_target = calorie_target
        profile.current_protein_g = protein_g
        profile.current_fat_g = fat_g
        profile.current_carbs_g = carbs_g
    elif weight_trend_pref_changed:
        await refresh_profile_daily_tdee(db, profile, commit=False)

    macros_changed = (
        profile.current_calorie_target != old_kcal
        or profile.current_protein_g != old_protein
        or profile.current_fat_g != old_fat
        or profile.current_carbs_g != old_carbs
    )
    if macros_changed and profile.current_calorie_target > 0:
        today = local_today()
        await upsert_target_history(
            db,
            current_user.id,
            effective_from=today,
            target_kcal=profile.current_calorie_target,
            target_protein_g=profile.current_protein_g,
            target_fat_g=profile.current_fat_g,
            target_carbs_g=profile.current_carbs_g,
            source="initial" if not was_onboarded else "manual",
            preserve_previous=(
                (
                    to_local_date(current_user.created_at),
                    old_kcal,
                    old_protein,
                    old_fat,
                    old_carbs,
                )
                if was_onboarded and old_kcal > 0
                else None
            ),
        )

    await db.commit()
    await db.refresh(profile)
    ai_enabled, maintenance_banner = await _load_runtime_app_flags(db)
    hh_count, hh_others = await _load_household_membership(db, current_user)
    return _serialize_profile(
        profile,
        current_user,
        ai_enabled=ai_enabled,
        maintenance_banner=maintenance_banner,
        household_members_count=hh_count,
        other_household_members=hh_others,
    )


@router.post("/reset-data")
async def reset_user_data(
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> dict[str, str]:
    """Delete all tracking/custom data for the current user without touching account credentials."""
    await db.execute(delete(FoodLog).where(FoodLog.user_id == current_user.id))
    await db.execute(delete(WeightLog).where(WeightLog.user_id == current_user.id))
    await db.execute(
        delete(WeeklyCheckin).where(WeeklyCheckin.user_id == current_user.id)
    )
    await db.execute(
        delete(TargetHistory).where(TargetHistory.user_id == current_user.id)
    )
    await db.execute(
        delete(AiDiagnostic).where(AiDiagnostic.user_id == current_user.id)
    )
    await db.execute(
        delete(Recipe).where(Recipe.created_by_user_id == current_user.id)
    )
    await db.execute(
        delete(Food).where(
            Food.source == FoodSource.CUSTOM,
            Food.created_by_user_id == current_user.id,
        )
    )

    profile = await _get_or_create_profile(db, current_user)
    profile.onboarding_completed = False
    profile.initial_tdee_kcal = 0.0
    profile.current_tdee_kcal = 0.0
    profile.current_calorie_target = 0.0
    profile.current_protein_g = 0.0
    profile.current_fat_g = 0.0
    profile.current_carbs_g = 0.0
    profile.goal_start_weight_kg = None
    profile.goal_started_at = None

    await db.commit()
    return {"message": "User data reset successfully"}
