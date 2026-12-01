from dataclasses import dataclass
from datetime import date, timedelta
from typing import Literal
from uuid import UUID

from sqlalchemy import and_, asc, desc, func, not_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.timezone import local_day_end, local_today, to_local_date
from app.models.tracking import FoodLog, TargetHistory, WeeklyCheckin, WeightLog
from app.models.user import (
    DietStyle,
    GoalType,
    ProteinPreference,
    User,
    UserProfile,
)
from app.services.checkin_coach_service import build_weekly_coach_narrative
from app.services.weight_trend_service import (
    WeightTrendMode,
    WeightTrendPoint,
    compute_weight_trend,
    normalize_weight_trend_mode,
)
from app.services.tdee_math import (
    CALIBRATED_NUTRITION_DAYS,
    DAILY_TDEE_ALPHA,
    DEFAULT_WINDOW_DAYS,
    EWMA_ALPHA,
    EWMA_MAX_ALPHA,
    EWMA_OUTLIER_MAX_KG,
    EWMA_OUTLIER_SLOPE,
    EWMA_OUTLIER_THRESHOLD_KG,
    HORIZON_DAYS,
    KCAL_PER_KG,
    MAINTAIN_CORRECTION_SLOPE,
    MAINTAIN_MAX_CORRECTION_RATE,
    MAINTAIN_TOLERANCE_KG,
    MAX_DAILY_TDEE_DELTA,
    MAX_WEEKLY_TDEE_DELTA,
    MIN_DAILY_TDEE_DELTA,
    MIN_NUTRITION_DAYS_FOR_ADAPTATION,
    MIN_VALID_INTAKE_RATIO,
    AlgorithmStatus,
    DailyTdeeSeriesResult,
    MacroTargets,
    WeeklyRecapDayResult,
    WeeklyRecapResult,
    clamp_checkin_target_kcal,
    compute_checkin_availability,
    compute_ewma_daily_trends,
    compute_macro_targets_pure,
    compute_maintain_effective_rate,
    compute_weekly_recap_pure,
    interpolate_trend,
    interpolate_trend_strict,
    normalize_target_rate,
    resolve_algorithm_status,
    resolve_analytics_day_weight,
    safety_calorie_floor,
    simulate_daily_tdee_series_pure,
    status_to_confidence,
)

PROTEIN_FACTORS: dict[ProteinPreference, float] = {
    ProteinPreference.MODERATE: 1.7,
    ProteinPreference.HIGH: 2.0,
    ProteinPreference.EXTRA_HIGH: 2.3,
}

FAT_RATIOS: dict[DietStyle, float] = {
    DietStyle.BALANCED: 0.30,
    DietStyle.LOW_FAT: 0.20,
    DietStyle.LOW_CARB: 0.45,
}

__all__ = [
    "AlgorithmStatus",
    "CALIBRATED_NUTRITION_DAYS",
    "CheckinComputation",
    "DAILY_TDEE_ALPHA",
    "DEFAULT_WINDOW_DAYS",
    "DailyTdeeSeriesResult",
    "DateTargets",
    "EWMA_ALPHA",
    "EWMA_MAX_ALPHA",
    "EWMA_OUTLIER_MAX_KG",
    "EWMA_OUTLIER_SLOPE",
    "EWMA_OUTLIER_THRESHOLD_KG",
    "FAT_RATIOS",
    "HORIZON_DAYS",
    "KCAL_PER_KG",
    "MAINTAIN_CORRECTION_SLOPE",
    "MAINTAIN_MAX_CORRECTION_RATE",
    "MAINTAIN_TOLERANCE_KG",
    "MAX_DAILY_TDEE_DELTA",
    "MAX_WEEKLY_TDEE_DELTA",
    "MIN_DAILY_TDEE_DELTA",
    "MIN_NUTRITION_DAYS_FOR_ADAPTATION",
    "MIN_VALID_INTAKE_RATIO",
    "MacroTargets",
    "PROTEIN_FACTORS",
    "WeeklyRecapDayResult",
    "WeeklyRecapResult",
    "calculate_macro_targets",
    "clamp_checkin_target_kcal",
    "compute_adaptive_checkin",
    "compute_checkin_availability",
    "compute_daily_tdee_series",
    "compute_ewma_daily_trends",
    "compute_maintain_effective_rate",
    "compute_weekly_recap",
    "compute_weekly_recap_pure",
    "get_target_history_rows",
    "get_targets_for_date",
    "get_user_weight_trend_series",
    "interpolate_trend",
    "interpolate_trend_strict",
    "is_real_weekly_checkin_clause",
    "normalize_target_rate",
    "recalculate_weight_trends",
    "refresh_profile_daily_tdee",
    "resolve_algorithm_status",
    "resolve_analytics_day_weight",
    "resolve_goal_rate_kg_per_day",
    "safety_calorie_floor",
    "upsert_target_history",
]


@dataclass(slots=True)
class DateTargets:
    """Resolved calorie and macro targets effective on a given date."""

    calorie_target: float
    protein_g: float
    fat_g: float
    carbs_g: float
    tdee_kcal: float


def is_real_weekly_checkin_clause():
    """Filter out legacy synthetic manual-profile rows from weekly_checkins."""
    return not_(
        and_(
            WeeklyCheckin.period_start == WeeklyCheckin.checkin_date,
            WeeklyCheckin.period_end == WeeklyCheckin.checkin_date,
            WeeklyCheckin.days_logged_count == 0,
        )
    )


async def upsert_target_history(
    db: AsyncSession,
    user_id: UUID,
    *,
    effective_from: date,
    target_kcal: float,
    target_protein_g: float,
    target_fat_g: float,
    target_carbs_g: float,
    source: Literal["initial", "checkin", "manual"],
    preserve_previous: tuple[date, float, float, float, float] | None = None,
) -> None:
    """Record target macros from effective_from without modifying earlier dates."""
    if target_kcal <= 0:
        return

    if preserve_previous is not None:
        baseline_date, old_kcal, old_protein, old_fat, old_carbs = preserve_previous
        if old_kcal > 0:
            earlier_res = await db.execute(
                select(TargetHistory.id)
                .where(
                    TargetHistory.user_id == user_id,
                    TargetHistory.effective_from < effective_from,
                )
                .limit(1)
            )
            if earlier_res.scalar_one_or_none() is None:
                safe_baseline = min(
                    baseline_date, effective_from - timedelta(days=1)
                )
                db.add(
                    TargetHistory(
                        user_id=user_id,
                        effective_from=safe_baseline,
                        target_kcal=round(old_kcal, 1),
                        target_protein_g=round(old_protein, 1),
                        target_fat_g=round(old_fat, 1),
                        target_carbs_g=round(old_carbs, 1),
                        source="initial",
                    )
                )

    same_day_res = await db.execute(
        select(TargetHistory)
        .where(
            TargetHistory.user_id == user_id,
            TargetHistory.effective_from == effective_from,
        )
        .order_by(desc(TargetHistory.created_at))
        .limit(1)
    )
    existing = same_day_res.scalar_one_or_none()
    if existing is not None:
        existing.target_kcal = round(target_kcal, 1)
        existing.target_protein_g = round(target_protein_g, 1)
        existing.target_fat_g = round(target_fat_g, 1)
        existing.target_carbs_g = round(target_carbs_g, 1)
        existing.source = source
    else:
        db.add(
            TargetHistory(
                user_id=user_id,
                effective_from=effective_from,
                target_kcal=round(target_kcal, 1),
                target_protein_g=round(target_protein_g, 1),
                target_fat_g=round(target_fat_g, 1),
                target_carbs_g=round(target_carbs_g, 1),
                source=source,
            )
        )


async def get_target_history_rows(
    db: AsyncSession,
    user_id: UUID,
    up_to_date: date | None = None,
) -> list[TargetHistory]:
    """Return ordered target_history snapshots for a user (ascending effective_from)."""
    stmt = select(TargetHistory).where(TargetHistory.user_id == user_id)
    if up_to_date is not None:
        stmt = stmt.where(TargetHistory.effective_from <= up_to_date)
    stmt = stmt.order_by(
        asc(TargetHistory.effective_from),
        asc(TargetHistory.created_at),
    )
    res = await db.execute(stmt)
    return list(res.scalars().all())


async def get_targets_for_date(
    db: AsyncSession,
    user_id: UUID,
    target_date: date,
    profile: UserProfile,
) -> DateTargets:
    """Resolve macro and calorie targets active on target_date without retroactive overwrite."""
    res = await db.execute(
        select(TargetHistory)
        .where(
            TargetHistory.user_id == user_id,
            TargetHistory.effective_from <= target_date,
        )
        .order_by(
            desc(TargetHistory.effective_from),
            desc(TargetHistory.created_at),
        )
        .limit(1)
    )
    entry = res.scalar_one_or_none()
    if entry is not None:
        return DateTargets(
            calorie_target=entry.target_kcal,
            protein_g=entry.target_protein_g,
            fat_g=entry.target_fat_g,
            carbs_g=entry.target_carbs_g,
            tdee_kcal=profile.current_tdee_kcal,
        )

    oldest_res = await db.execute(
        select(TargetHistory)
        .where(TargetHistory.user_id == user_id)
        .order_by(
            asc(TargetHistory.effective_from),
            asc(TargetHistory.created_at),
        )
        .limit(1)
    )
    oldest = oldest_res.scalar_one_or_none()
    if oldest is not None:
        return DateTargets(
            calorie_target=oldest.target_kcal,
            protein_g=oldest.target_protein_g,
            fat_g=oldest.target_fat_g,
            carbs_g=oldest.target_carbs_g,
            tdee_kcal=profile.current_tdee_kcal,
        )

    return DateTargets(
        calorie_target=profile.current_calorie_target,
        protein_g=profile.current_protein_g,
        fat_g=profile.current_fat_g,
        carbs_g=profile.current_carbs_g,
        tdee_kcal=profile.current_tdee_kcal,
    )


@dataclass(slots=True)
class CheckinComputation:
    """Result of an adaptive TDEE & macro check-in calculation."""

    checkin_date: date
    period_start: date
    period_end: date
    avg_intake_kcal: float
    days_logged_count: int
    valid_nutrition_days_21d: int
    window_days: int
    weights_in_window_count: int
    algorithm_status: AlgorithmStatus
    start_trend_weight_kg: float
    end_trend_weight_kg: float
    previous_tdee_kcal: float
    calculated_tdee_kcal: float
    tdee_delta_kcal: float
    new_calorie_target: float
    new_protein_g: float
    new_fat_g: float
    new_carbs_g: float
    confidence: Literal["low", "medium", "high"]
    is_due: bool
    is_early_available: bool
    can_checkin: bool
    weekly_recap: WeeklyRecapResult | None = None


def resolve_goal_rate_kg_per_day(profile: UserProfile | None) -> float:
    """Resolve signed daily target rate (kg/day) for optional V2 goal-prior smoothing."""
    if profile is None:
        return 0.0
    weekly_rate = normalize_target_rate(
        profile.goal_type.value,
        float(profile.target_rate_kg_per_week),
    )
    return weekly_rate / 7.0


async def get_user_weight_trend_series(
    db: AsyncSession,
    user_id: UUID,
    *,
    up_to_date: date | None = None,
    profile: UserProfile | None = None,
    user: User | None = None,
) -> tuple[list[WeightTrendPoint], WeightTrendMode, bool]:
    """Load user weigh-ins (bounded by up_to_date) and run V1/V2 weight trend smoothing."""
    resolved_user = user
    if resolved_user is None:
        resolved_user = await db.get(User, user_id)

    resolved_profile = profile
    if resolved_profile is None:
        resolved_profile = await db.get(UserProfile, user_id)

    mode = normalize_weight_trend_mode(
        resolved_user.weight_trend_mode if resolved_user is not None else "v2"
    )
    use_goal = bool(
        resolved_user.weight_trend_use_goal if resolved_user is not None else False
    )
    goal_rate_per_day = resolve_goal_rate_kg_per_day(resolved_profile)

    stmt = select(WeightLog).where(WeightLog.user_id == user_id)
    if up_to_date is not None:
        stmt = stmt.where(WeightLog.measured_at <= local_day_end(up_to_date))
    stmt = stmt.order_by(WeightLog.measured_at.asc())
    res = await db.execute(stmt)
    logs = list(res.scalars().all())

    if not logs:
        return [], mode, use_goal

    trend_points = compute_weight_trend(
        [(row.measured_at, row.weight_kg) for row in logs],
        mode=mode,
        use_goal_prior=use_goal,
        goal_rate_kg_per_day=goal_rate_per_day,
    )
    return trend_points, mode, use_goal


async def recalculate_weight_trends(
    db: AsyncSession,
    user_id: UUID,
    *,
    commit: bool = True,
    user: User | None = None,
    profile: UserProfile | None = None,
) -> list[WeightLog]:
    """Recompute V1/V2 trend_weight_kg across all weight logs of a user."""
    result = await db.execute(
        select(WeightLog)
        .where(WeightLog.user_id == user_id)
        .order_by(WeightLog.measured_at.asc())
    )
    logs = list(result.scalars().all())
    if not logs:
        return []

    resolved_user = user if user is not None else await db.get(User, user_id)
    resolved_profile = (
        profile if profile is not None else await db.get(UserProfile, user_id)
    )
    mode = normalize_weight_trend_mode(
        resolved_user.weight_trend_mode if resolved_user is not None else "v2"
    )
    use_goal = bool(
        resolved_user.weight_trend_use_goal if resolved_user is not None else False
    )
    goal_rate_per_day = resolve_goal_rate_kg_per_day(resolved_profile)

    trend_points = compute_weight_trend(
        [(row.measured_at, row.weight_kg) for row in logs],
        mode=mode,
        use_goal_prior=use_goal,
        goal_rate_kg_per_day=goal_rate_per_day,
    )
    trend_by_day = {pt.date: pt.trend_weight_kg for pt in trend_points}

    changed = False
    for row in logs:
        day = to_local_date(row.measured_at)
        new_trend = trend_by_day.get(day)
        if new_trend is not None and row.trend_weight_kg != new_trend:
            row.trend_weight_kg = new_trend
            changed = True

    if commit and changed:
        await db.commit()
    return logs


def calculate_macro_targets(
    profile: UserProfile,
    calculated_tdee: float,
    current_trend_weight_kg: float,
    *,
    target_kcal_override: float | None = None,
) -> MacroTargets:
    """Compute calorie and macro targets enforcing goal_type and exact 4P+9L+4G budget."""
    return compute_macro_targets_pure(
        sex=profile.sex.value,
        goal_type=profile.goal_type.value,
        target_rate_kg_per_week=profile.target_rate_kg_per_week,
        protein_preference=profile.protein_preference.value,
        diet_style=profile.diet_style.value,
        calculated_tdee=calculated_tdee,
        current_trend_weight_kg=current_trend_weight_kg,
        target_kcal_override=target_kcal_override,
    )


async def compute_daily_tdee_series(
    db: AsyncSession,
    profile: UserProfile,
    *,
    start_date: date | None = None,
    end_date: date | None = None,
    window_days: int = DEFAULT_WINDOW_DAYS,
    user: User | None = None,
    prefetched_trend_points: list[WeightTrendPoint] | None = None,
) -> DailyTdeeSeriesResult:
    """Compute a smooth day-by-day adaptive TDEE series over completed past days (< local_today)."""
    today = local_today()
    ref_date = min(end_date, today) if end_date is not None else today
    last_completed_day = ref_date - timedelta(days=1)

    base_tdee = round(
        profile.initial_tdee_kcal
        if profile.initial_tdee_kcal > 0
        else max(profile.current_tdee_kcal, 0.0),
        0,
    )

    # Query ALL food_logs strictly before ref_date (< local_today), with NO join on foods/recipes
    # so standard, custom, recipes, and quick_add entries are 100% included.
    daily_intake_res = await db.execute(
        select(
            FoodLog.logged_date,
            func.sum(FoodLog.kcal).label("day_kcal"),
        )
        .where(
            FoodLog.user_id == profile.user_id,
            FoodLog.logged_date <= last_completed_day,
        )
        .group_by(FoodLog.logged_date)
        .order_by(FoodLog.logged_date.asc())
    )
    all_intake_rows = [
        (row.logged_date, float(row.day_kcal))
        for row in daily_intake_res.all()
        if row.day_kcal is not None and float(row.day_kcal) > 0.0
    ]

    if prefetched_trend_points is not None:
        trend_points = [pt for pt in prefetched_trend_points if pt.date <= ref_date]
    else:
        trend_points, _, _ = await get_user_weight_trend_series(
            db,
            profile.user_id,
            up_to_date=ref_date,
            profile=profile,
            user=user,
        )

    weight_by_date: dict[date, float] = {
        pt.date: pt.trend_weight_kg for pt in trend_points
    }
    scale_weight_dates: list[date] = [
        pt.date for pt in trend_points if pt.scale_weight_kg is not None
    ]

    return simulate_daily_tdee_series_pure(
        base_tdee=base_tdee,
        all_intake_rows=all_intake_rows,
        weight_by_date=weight_by_date,
        ref_date=ref_date,
        start_date=start_date,
        window_days=window_days,
        scale_weight_dates=scale_weight_dates,
    )


async def refresh_profile_daily_tdee(
    db: AsyncSession,
    profile: UserProfile,
    *,
    commit: bool = False,
) -> float:
    """Recompute and sync ONLY profile.current_tdee_kcal without touching weekly targets."""
    if profile.initial_tdee_kcal <= 0 and profile.current_tdee_kcal <= 0:
        return 0.0
    series = await compute_daily_tdee_series(db, profile)
    if (
        series.latest_tdee_kcal > 0
        and round(profile.current_tdee_kcal, 0) != series.latest_tdee_kcal
    ):
        profile.current_tdee_kcal = series.latest_tdee_kcal
        if commit:
            await db.commit()
    return series.latest_tdee_kcal


async def compute_weekly_recap(
    db: AsyncSession,
    profile: UserProfile,
    *,
    checkin_date: date,
    series: DailyTdeeSeriesResult,
) -> WeeklyRecapResult:
    """Compute the 7-day completed weekly recap preceding checkin_date in Europe/Paris."""
    period_end = checkin_date - timedelta(days=1)
    period_start = period_end - timedelta(days=6)

    macros_res = await db.execute(
        select(
            FoodLog.logged_date,
            func.sum(FoodLog.kcal).label("total_kcal"),
            func.sum(FoodLog.protein_g).label("total_protein"),
            func.sum(FoodLog.fat_g).label("total_fat"),
            func.sum(FoodLog.carbs_g).label("total_carbs"),
        )
        .where(
            FoodLog.user_id == profile.user_id,
            FoodLog.logged_date >= period_start,
            FoodLog.logged_date <= period_end,
        )
        .group_by(FoodLog.logged_date)
    )
    daily_macros: dict[date, tuple[float, float, float, float]] = {
        row.logged_date: (
            float(row.total_kcal or 0.0),
            float(row.total_protein or 0.0),
            float(row.total_fat or 0.0),
            float(row.total_carbs or 0.0),
        )
        for row in macros_res.all()
    }

    history_rows = await get_target_history_rows(db, profile.user_id, period_end)
    if not history_rows:
        history_rows = await get_target_history_rows(db, profile.user_id)
    target_history_tuples = [
        (row.effective_from, float(row.target_kcal), float(row.target_protein_g))
        for row in history_rows
    ]

    trend_points, _, _ = await get_user_weight_trend_series(
        db,
        profile.user_id,
        up_to_date=checkin_date,
        profile=profile,
    )
    weight_by_date: dict[date, float] = {
        pt.date: pt.trend_weight_kg for pt in trend_points
    }

    recap = compute_weekly_recap_pure(
        checkin_date=checkin_date,
        daily_macros=daily_macros,
        target_history=target_history_tuples,
        fallback_target_kcal=float(profile.current_calorie_target),
        fallback_target_protein_g=float(profile.current_protein_g),
        weight_by_date=weight_by_date,
        daily_tdee=series.daily_tdee,
        earliest_history_day=series.earliest_history_day,
    )
    recap.coach_narrative = build_weekly_coach_narrative(
        recap,
        goal_type=profile.goal_type.value,
        target_rate_kg_per_week=float(profile.target_rate_kg_per_week),
        algorithm_status=series.algorithm_status,
    )
    return recap


async def compute_adaptive_checkin(
    db: AsyncSession,
    profile: UserProfile,
    reference_date: date | None = None,
    window_days: int = DEFAULT_WINDOW_DAYS,
) -> CheckinComputation:
    """Compute adaptive weekly check-in recommendations with dynamic maintain and ±150 kcal cap."""
    today = local_today()
    ref_date = min(reference_date, today) if reference_date is not None else today
    period_end = ref_date - timedelta(days=1)
    period_start = period_end - timedelta(days=window_days - 1)
    weekly_recap_start = period_end - timedelta(days=6)

    series = await compute_daily_tdee_series(
        db,
        profile,
        start_date=weekly_recap_start,
        end_date=ref_date,
        window_days=window_days,
    )

    weekly_recap = await compute_weekly_recap(
        db,
        profile,
        checkin_date=ref_date,
        series=series,
    )

    last_checkin_res = await db.execute(
        select(WeeklyCheckin)
        .where(
            WeeklyCheckin.user_id == profile.user_id,
            WeeklyCheckin.accepted.is_(True),
            is_real_weekly_checkin_clause(),
        )
        .order_by(desc(WeeklyCheckin.checkin_date), desc(WeeklyCheckin.created_at))
        .limit(1)
    )
    last_checkin = last_checkin_res.scalar_one_or_none()
    last_checkin_date = last_checkin.checkin_date if last_checkin is not None else None

    if last_checkin is not None and last_checkin.calculated_tdee_kcal > 0:
        previous_tdee = round(last_checkin.calculated_tdee_kcal, 0)
    elif profile.initial_tdee_kcal > 0:
        previous_tdee = round(profile.initial_tdee_kcal, 0)
    else:
        previous_tdee = round(profile.current_tdee_kcal, 0)

    days_logged_count = series.valid_nutrition_days_21d
    calculated_tdee = series.latest_tdee_kcal

    if profile.goal_type == GoalType.MAINTAIN:
        effective_rate = compute_maintain_effective_rate(
            series.end_trend_weight_kg,
            profile.target_weight_kg,
        )
    else:
        effective_rate = normalize_target_rate(
            profile.goal_type.value,
            profile.target_rate_kg_per_week,
        )

    raw_target_kcal = round(calculated_tdee + (effective_rate * KCAL_PER_KG / 7.0))
    proposed_target_kcal = clamp_checkin_target_kcal(
        raw_target_kcal=raw_target_kcal,
        previous_target_kcal=profile.current_calorie_target,
        sex=profile.sex.value,
        max_delta=MAX_WEEKLY_TDEE_DELTA,
    )

    macros = calculate_macro_targets(
        profile,
        calculated_tdee,
        series.end_trend_weight_kg,
        target_kcal_override=proposed_target_kcal,
    )

    is_due, is_early_available, can_checkin = compute_checkin_availability(
        ref_date=ref_date,
        checkin_day=profile.checkin_day,
        last_checkin_date=last_checkin_date,
    )

    return CheckinComputation(
        checkin_date=ref_date,
        period_start=period_start,
        period_end=period_end,
        avg_intake_kcal=series.avg_intake_21d,
        days_logged_count=days_logged_count,
        valid_nutrition_days_21d=days_logged_count,
        window_days=window_days,
        weights_in_window_count=series.weights_in_window_count,
        algorithm_status=series.algorithm_status,
        start_trend_weight_kg=series.start_trend_weight_kg,
        end_trend_weight_kg=series.end_trend_weight_kg,
        previous_tdee_kcal=previous_tdee,
        calculated_tdee_kcal=calculated_tdee,
        tdee_delta_kcal=round(calculated_tdee - previous_tdee, 0),
        new_calorie_target=macros.calorie_target,
        new_protein_g=macros.protein_g,
        new_fat_g=macros.fat_g,
        new_carbs_g=macros.carbs_g,
        confidence=status_to_confidence(series.algorithm_status),
        is_due=is_due,
        is_early_available=is_early_available,
        can_checkin=can_checkin,
        weekly_recap=weekly_recap,
    )
