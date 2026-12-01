"""Pure mathematical core for MalviFactor weight trend, adaptive TDEE, and macro targets.

Kept strictly independent of SQLAlchemy/FastAPI so every formula can be unit-tested
directly with the Python standard library.
"""

from bisect import bisect_left, bisect_right
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from typing import Any, Literal, Sequence

from app.core.timezone import to_local_date

EWMA_ALPHA = 0.10
EWMA_MAX_ALPHA = 0.35
EWMA_OUTLIER_THRESHOLD_KG = 1.2
EWMA_OUTLIER_SLOPE = 0.25
EWMA_OUTLIER_MAX_KG = 1.8

KCAL_PER_KG = 7700.0
MIN_VALID_INTAKE_RATIO = 0.50
MAX_WEEKLY_TDEE_DELTA = 150.0
DEFAULT_WINDOW_DAYS = 21
MIN_NUTRITION_DAYS_FOR_ADAPTATION = 5
CALIBRATED_NUTRITION_DAYS = 14
DAILY_TDEE_ALPHA = 0.14
MIN_DAILY_TDEE_DELTA = 12.0
MAX_DAILY_TDEE_DELTA = 22.0

MAINTAIN_TOLERANCE_KG = 0.5
MAINTAIN_CORRECTION_SLOPE = 0.15
MAINTAIN_MAX_CORRECTION_RATE = 0.15

HORIZON_DAYS: tuple[int, ...] = (3, 7, 14, 30, 90)

AlgorithmStatus = Literal["paused", "updating", "calibrated"]

PROTEIN_FACTORS_BY_KEY: dict[str, float] = {
    "moderate": 1.7,
    "high": 2.0,
    "extra_high": 2.3,
}

FAT_RATIOS_BY_KEY: dict[str, float] = {
    "balanced": 0.30,
    "low_fat": 0.20,
    "low_carb": 0.45,
}


@dataclass(slots=True)
class MacroTargets:
    """Computed daily calorie and macronutrient targets."""

    calorie_target: float
    protein_g: float
    fat_g: float
    carbs_g: float


@dataclass(slots=True)
class DailyTdeeSeriesResult:
    """Day-by-day adaptive TDEE time-series, trailing 21-day stats, and exact horizon deltas."""

    daily_tdee: dict[date, float]
    latest_tdee_kcal: float
    valid_nutrition_days_21d: int
    window_days: int
    avg_intake_21d: float
    start_trend_weight_kg: float
    end_trend_weight_kg: float
    weights_in_window_count: int
    algorithm_status: AlgorithmStatus
    tdee_deltas: dict[str, float | None]
    weight_trend_deltas: dict[str, float | None]
    earliest_history_day: date | None = None


FRENCH_WEEKDAY_LETTERS: tuple[str, ...] = ("L", "M", "M", "J", "V", "S", "D")
WeeklyRecapDayStatus = Literal["on_target", "over", "under", "missing"]


@dataclass(slots=True)
class WeeklyRecapDayResult:
    """Single day status inside the 7-day weekly check-in recap."""

    date: date
    day_letter: str
    kcal: float
    target_kcal: float | None
    status: WeeklyRecapDayStatus


@dataclass(slots=True)
class WeeklyRecapResult:
    """7-day completed weekly recap displayed before accepting a check-in."""

    period_start: date
    period_end: date
    logged_days: int
    days_on_target: int
    avg_kcal: float | None
    avg_protein_g: float | None
    avg_fat_g: float | None
    avg_carbs_g: float | None
    target_kcal: float | None
    target_protein_g: float | None
    trend_weight_start_kg: float | None
    trend_weight_end_kg: float | None
    trend_weight_delta_kg: float | None
    tdee_start_kcal: float | None
    tdee_end_kcal: float | None
    tdee_delta_kcal: float | None
    daily_status: list[WeeklyRecapDayResult]
    coach_narrative: Any | None = None


def normalize_target_rate(goal_type: str, target_rate_kg_per_week: float) -> float:
    """Strictly enforce sign/zero invariants of target_rate_kg_per_week against goal_type."""
    if goal_type == "maintain":
        return 0.0
    if goal_type == "lose":
        return -abs(float(target_rate_kg_per_week))
    if goal_type == "gain":
        return abs(float(target_rate_kg_per_week))
    return float(target_rate_kg_per_week)


def compute_maintain_effective_rate(
    current_trend_weight_kg: float,
    target_weight_kg: float | None,
) -> float:
    """Compute gentle dynamic maintenance rate (kg/week) when drifting outside ±0.5 kg."""
    if target_weight_kg is None or target_weight_kg <= 0:
        return 0.0
    delta = current_trend_weight_kg - target_weight_kg
    if abs(delta) <= MAINTAIN_TOLERANCE_KG:
        return 0.0
    excess = abs(delta) - MAINTAIN_TOLERANCE_KG
    mag = min(MAINTAIN_MAX_CORRECTION_RATE, excess * MAINTAIN_CORRECTION_SLOPE)
    return -mag if delta > 0 else mag


def safety_calorie_floor(sex: str) -> float:
    """Return minimum safe daily calorie target."""
    return 1200.0 if sex == "F" else 1500.0


def clamp_checkin_target_kcal(
    *,
    raw_target_kcal: float,
    previous_target_kcal: float,
    sex: str,
    max_delta: float = MAX_WEEKLY_TDEE_DELTA,
) -> float:
    """Bound a weekly check-in calorie adjustment to ±max_delta while honoring safety floor."""
    floor = safety_calorie_floor(sex)
    uncapped = max(floor, round(raw_target_kcal))
    if previous_target_kcal > 0:
        bounded = max(
            previous_target_kcal - max_delta,
            min(previous_target_kcal + max_delta, uncapped),
        )
        return float(round(max(floor, bounded)))
    return float(round(uncapped))


def resolve_algorithm_status(
    valid_nutrition_days_21d: int,
    weights_in_window_count: int,
) -> AlgorithmStatus:
    """Return explicit adaptive algorithm state: paused, updating, or calibrated."""
    if (
        valid_nutrition_days_21d < MIN_NUTRITION_DAYS_FOR_ADAPTATION
        or weights_in_window_count < 2
    ):
        return "paused"
    if valid_nutrition_days_21d >= CALIBRATED_NUTRITION_DAYS:
        return "calibrated"
    return "updating"


def status_to_confidence(
    status: AlgorithmStatus,
) -> Literal["low", "medium", "high"]:
    """Map explicit algorithm_status to legacy confidence enum."""
    if status == "calibrated":
        return "high"
    if status == "updating":
        return "medium"
    return "low"


def compute_checkin_availability(
    *,
    ref_date: date,
    checkin_day: int,
    last_checkin_date: date | None,
) -> tuple[bool, bool, bool]:
    """Return (is_due, is_early_available, can_checkin) separating day-J/overdue from eve Early.

    - is_due: True ONLY if enough_days_since_last (>= 5d or none) AND
      (today is the configured checkin_day OR an existing last check-in is >= 7d overdue).
    - is_early_available: True ONLY if not is_due, enough_days_since_last, AND
      today is strictly the eve ((checkin_day - 1) % 7).
    - can_checkin: is_due or is_early_available.
    """
    enough_days_since_last = (
        last_checkin_date is None or (ref_date - last_checkin_date).days >= 5
    )
    is_scheduled_day = ref_date.weekday() == checkin_day
    is_overdue = (
        last_checkin_date is not None and (ref_date - last_checkin_date).days >= 7
    )
    is_due = enough_days_since_last and (is_scheduled_day or is_overdue)

    eve_wd = (checkin_day - 1) % 7
    is_early_available = (
        (not is_due)
        and enough_days_since_last
        and (ref_date.weekday() == eve_wd)
    )
    can_checkin = is_due or is_early_available
    return is_due, is_early_available, can_checkin


def compute_ewma_daily_trends(
    measurements: Sequence[tuple[datetime, float]],
) -> dict[date, float]:
    """Compute EWMA daily weight trends with:
    1. Aggregation by local Europe/Paris calendar day (daily mean -> 1 EWMA step/day).
    2. Capped alpha_eff <= 0.35 on weigh-in gaps.
    3. Smooth Winsorization beyond ±1.2 kg (slope 0.25, capped at ±1.8 kg).
    """
    by_day: dict[date, list[float]] = {}
    for measured_at, weight_kg in measurements:
        day = to_local_date(measured_at)
        by_day.setdefault(day, []).append(float(weight_kg))

    if not by_day:
        return {}

    sorted_days = sorted(by_day.keys())
    daily_means = [sum(by_day[d]) / float(len(by_day[d])) for d in sorted_days]

    trends: dict[date, float] = {}
    prev_trend = daily_means[0]
    trends[sorted_days[0]] = round(prev_trend, 3)

    for idx in range(1, len(sorted_days)):
        delta_days = max((sorted_days[idx] - sorted_days[idx - 1]).days, 1)
        alpha_eff = min(EWMA_MAX_ALPHA, 1.0 - (1.0 - EWMA_ALPHA) ** delta_days)

        diff = daily_means[idx] - prev_trend
        abs_diff = abs(diff)
        if abs_diff > EWMA_OUTLIER_THRESHOLD_KG:
            damped_mag = min(
                EWMA_OUTLIER_MAX_KG,
                EWMA_OUTLIER_THRESHOLD_KG
                + EWMA_OUTLIER_SLOPE * (abs_diff - EWMA_OUTLIER_THRESHOLD_KG),
            )
            damped_diff = damped_mag if diff > 0 else -damped_mag
        else:
            damped_diff = diff

        prev_trend = prev_trend + alpha_eff * damped_diff
        trends[sorted_days[idx]] = round(prev_trend, 3)

    return trends


def interpolate_trend(
    target_day: date,
    weight_dates: list[date],
    weight_trends: list[float],
) -> float:
    """Linearly interpolate EWMA trend weight on target_day from known weigh-in dates.

    Clamps to boundary values outside [weight_dates[0], weight_dates[-1]] for internal
    TDEE span math only; never use this to fabricate chart points after the latest weigh-in.
    """
    if not weight_dates:
        return 70.0
    if target_day <= weight_dates[0]:
        return weight_trends[0]
    if target_day >= weight_dates[-1]:
        return weight_trends[-1]

    idx = bisect_left(weight_dates, target_day)
    if weight_dates[idx] == target_day:
        return weight_trends[idx]

    d0, v0 = weight_dates[idx - 1], weight_trends[idx - 1]
    d1, v1 = weight_dates[idx], weight_trends[idx]
    span = max((d1 - d0).days, 1)
    frac = (target_day - d0).days / float(span)
    return v0 + (v1 - v0) * frac


def interpolate_trend_strict(
    target_day: date,
    weight_dates: list[date],
    weight_trends: list[float],
) -> float | None:
    """Interpolate EWMA trend strictly between known weigh-ins (returns None outside bounds).

    Returns None for any day strictly before the first weigh-in or strictly after
    the latest weigh-in so chart curves never display an artificial flat tail.
    """
    if not weight_dates:
        return None
    if target_day < weight_dates[0] or target_day > weight_dates[-1]:
        return None
    return interpolate_trend(target_day, weight_dates, weight_trends)


def resolve_analytics_day_weight(
    *,
    day: date,
    weight_by_day: dict[date, tuple[float, float | None]],
    latest_weight_date: date | None,
) -> tuple[float | None, float | None]:
    """Return (weight_kg, trend_weight_kg) for an analytics chart day.

    Strictly returns (None, None) on unweighed days and for every day strictly
    after `latest_weight_date` so chart series never exhibit an artificial flat tail.
    """
    if latest_weight_date is None or day > latest_weight_date:
        return None, None
    entry = weight_by_day.get(day)
    if entry is None:
        return None, None
    return entry[0], entry[1]


def compute_macro_targets_pure(
    *,
    sex: str,
    goal_type: str,
    target_rate_kg_per_week: float,
    protein_preference: str,
    diet_style: str,
    calculated_tdee: float,
    current_trend_weight_kg: float,
    target_kcal_override: float | None = None,
) -> MacroTargets:
    """Compute calorie and macro targets guaranteeing 4*P + 9*L + 4*G ≈ target_kcal and G >= 0."""
    floor = safety_calorie_floor(sex)
    if target_kcal_override is not None:
        target_kcal = float(round(max(floor, target_kcal_override)))
    else:
        effective_rate = normalize_target_rate(goal_type, target_rate_kg_per_week)
        raw_target = round(calculated_tdee + (effective_rate * KCAL_PER_KG / 7.0))
        target_kcal = float(max(floor, raw_target))

    safe_weight = max(20.0, float(current_trend_weight_kg))
    protein_factor = PROTEIN_FACTORS_BY_KEY.get(protein_preference, 2.0)

    # Reserve a realistic fat floor so extreme weight + floor calories never overflow target_kcal.
    if diet_style == "low_fat":
        min_fat_kcal = min(target_kcal * 0.35, safe_weight * 0.6 * 9.0)
    else:
        min_fat_kcal = min(target_kcal * 0.20, safe_weight * 0.5 * 9.0)

    desired_protein_g = round(safe_weight * protein_factor, 1)
    max_protein_g = round(max(0.0, target_kcal - min_fat_kcal) / 4.0, 1)
    protein_g = min(desired_protein_g, max_protein_g)

    remaining_kcal = max(0.0, target_kcal - protein_g * 4.0)

    if diet_style == "low_fat":
        desired_fat_kcal = max(target_kcal * FAT_RATIOS_BY_KEY["low_fat"], min_fat_kcal)
    elif diet_style == "low_carb":
        desired_fat_kcal = target_kcal * FAT_RATIOS_BY_KEY["low_carb"]
    else:
        desired_fat_kcal = target_kcal * FAT_RATIOS_BY_KEY["balanced"]

    fat_kcal = min(remaining_kcal, desired_fat_kcal)
    fat_g = round(fat_kcal / 9.0, 1)

    # Guard against rounding fat up by 0.05 g pushing 4P + 9L slightly above target_kcal.
    if protein_g * 4.0 + fat_g * 9.0 > target_kcal + 0.5:
        fat_g = round(max(0.0, (target_kcal - protein_g * 4.0)) / 9.0, 1)

    carbs_kcal = max(0.0, target_kcal - protein_g * 4.0 - fat_g * 9.0)
    carbs_g = round(carbs_kcal / 4.0, 1)

    return MacroTargets(
        calorie_target=round(target_kcal, 0),
        protein_g=protein_g,
        fat_g=fat_g,
        carbs_g=carbs_g,
    )


def simulate_daily_tdee_series_pure(
    *,
    base_tdee: float,
    all_intake_rows: Sequence[tuple[date, float]],
    weight_by_date: dict[date, float],
    ref_date: date,
    start_date: date | None = None,
    window_days: int = DEFAULT_WINDOW_DAYS,
    scale_weight_dates: Sequence[date] | None = None,
) -> DailyTdeeSeriesResult:
    """Pure causal simulation of daily adaptive TDEE up to ref_date (inclusive).

    For each calendar day `eval_day` in `[sim_start, ref_date]`:
    - Uses ONLY completed past nutrition days `[eval_day - window_days, eval_day - 1]`
      (nutrition logged on `eval_day` itself is strictly excluded).
    - Uses weigh-ins up to `eval_day` inclusive (morning weigh-in on `eval_day`
      closes the energy balance of `eval_day - 1`).
    - Guarantees strict day-to-day causality: `daily_tdee[J]` computed on `ref_date = J`
      is identical to `daily_tdee[J]` computed on `ref_date = J + 1`, with no duplicated
      flat tail on `ref_date`.
    - Uses dynamic valid-day threshold `0.50 * max(est_tdee, 1200.0)` evaluated at each day.
    - Returns explicit `algorithm_status` (`paused` / `updating` / `calibrated`).
    - Computes exact `tdee_deltas` (anchored on `ref_date`) and `weight_trend_deltas`
      (anchored on `latest_w_date`) for horizons `[3, 7, 14, 30, 90]`.
    """
    last_completed_day = ref_date - timedelta(days=1)
    rounded_base_tdee = round(max(base_tdee, 0.0), 0)

    positive_intakes = sorted(
        ((d, float(k)) for d, k in all_intake_rows if d <= last_completed_day and k > 0.0),
        key=lambda item: item[0],
    )
    food_dates = [d for d, _ in positive_intakes]
    food_kcals = [k for _, k in positive_intakes]

    weight_dates = sorted(d for d in weight_by_date.keys() if d <= ref_date)
    weight_trends = [float(weight_by_date[d]) for d in weight_dates]
    real_scale_dates = (
        sorted(d for d in scale_weight_dates if d <= ref_date)
        if scale_weight_dates is not None
        else weight_dates
    )

    # Exact weight trend deltas for [3, 7, 14, 30, 90] anchored on latest_w_date.
    weight_trend_deltas: dict[str, float | None] = {str(h): None for h in HORIZON_DAYS}
    if weight_dates:
        earliest_w = weight_dates[0]
        latest_w = weight_dates[-1]
        latest_val = interpolate_trend(latest_w, weight_dates, weight_trends)
        for h in HORIZON_DAYS:
            past_w = latest_w - timedelta(days=h)
            if earliest_w <= past_w:
                past_val = interpolate_trend(past_w, weight_dates, weight_trends)
                weight_trend_deltas[str(h)] = round(latest_val - past_val, 2)

    latest_window_start = ref_date - timedelta(days=window_days)
    w_lo_latest = bisect_left(real_scale_dates, latest_window_start)
    w_hi_latest = bisect_right(real_scale_dates, ref_date)
    weights_in_window_count = max(0, w_hi_latest - w_lo_latest)

    daily_tdee: dict[date, float] = {}
    empty_tdee_deltas: dict[str, float | None] = {str(h): None for h in HORIZON_DAYS}

    if rounded_base_tdee <= 0:
        if start_date is not None:
            cur = start_date
            while cur <= ref_date:
                daily_tdee[cur] = 0.0
                cur += timedelta(days=1)
        fallback_min = MIN_VALID_INTAKE_RATIO * 1200.0
        lo = bisect_left(food_dates, latest_window_start)
        hi = bisect_right(food_dates, last_completed_day)
        valid_kcals = [k for k in food_kcals[lo:hi] if k >= fallback_min]
        n_valid = len(valid_kcals)
        avg_21 = round(sum(valid_kcals) / n_valid, 1) if n_valid > 0 else 0.0
        s_tr = interpolate_trend(latest_window_start, weight_dates, weight_trends) if weight_dates else 70.0
        e_tr = interpolate_trend(min(ref_date, weight_dates[-1]), weight_dates, weight_trends) if weight_dates else 70.0
        return DailyTdeeSeriesResult(
            daily_tdee=daily_tdee,
            latest_tdee_kcal=0.0,
            valid_nutrition_days_21d=n_valid,
            window_days=window_days,
            avg_intake_21d=avg_21,
            start_trend_weight_kg=round(s_tr, 2),
            end_trend_weight_kg=round(e_tr, 2),
            weights_in_window_count=weights_in_window_count,
            algorithm_status=resolve_algorithm_status(n_valid, weights_in_window_count),
            tdee_deltas=empty_tdee_deltas,
            weight_trend_deltas=weight_trend_deltas,
        )

    # Determine actual user history start (never artificially inflated by chart start_date).
    history_candidates: list[date] = []
    if food_dates:
        history_candidates.append(food_dates[0])
    if weight_dates:
        history_candidates.append(weight_dates[0])
    earliest_history_day = min(history_candidates) if history_candidates else None

    sim_start_candidates: list[date] = [ref_date]
    if food_dates:
        sim_start_candidates.append(food_dates[0])
    if weight_dates:
        sim_start_candidates.append(min(weight_dates[0], ref_date))
    if start_date is not None:
        sim_start_candidates.append(min(start_date, ref_date))
    sim_start = min(sim_start_candidates)

    est_tdee = float(rounded_base_tdee)
    eval_day = sim_start
    ramp_denom = float(
        max(1, CALIBRATED_NUTRITION_DAYS - MIN_NUTRITION_DAYS_FOR_ADAPTATION)
    )

    while eval_day <= ref_date:
        prev_day = eval_day - timedelta(days=1)
        w_start = eval_day - timedelta(days=window_days)
        f_lo = bisect_left(food_dates, w_start)
        f_hi = bisect_right(food_dates, prev_day)

        # Dynamic 50% threshold evaluated against the running est_tdee.
        min_valid_kcal = MIN_VALID_INTAKE_RATIO * max(est_tdee, 1200.0)
        valid_dates_win: list[date] = []
        valid_sum = 0.0
        for idx in range(f_lo, f_hi):
            k = food_kcals[idx]
            if k >= min_valid_kcal:
                valid_dates_win.append(food_dates[idx])
                valid_sum += k
        n_days = len(valid_dates_win)

        if n_days >= MIN_NUTRITION_DAYS_FOR_ADAPTATION and len(real_scale_dates) >= 2:
            weight_cutoff = eval_day
            w_hi = bisect_right(weight_dates, weight_cutoff)
            sw_hi = bisect_right(real_scale_dates, weight_cutoff)
            sw_ext_lo = bisect_left(real_scale_dates, w_start - timedelta(days=7))
            sw_in_win_lo = bisect_left(real_scale_dates, w_start)

            has_weight_coverage = (
                w_hi >= 2
                and sw_hi >= 2
                and (sw_hi - sw_ext_lo) >= 2
                and (sw_hi - sw_in_win_lo) >= 1
            )
            if has_weight_coverage:
                causal_w_dates = weight_dates[:w_hi]
                causal_w_trends = weight_trends[:w_hi]
                first_food_day = valid_dates_win[0]
                earliest_w = causal_w_dates[0]
                latest_w = causal_w_dates[-1]

                t0_candidate = first_food_day - timedelta(days=1)
                t0 = max(
                    w_start,
                    t0_candidate if earliest_w <= t0_candidate else earliest_w,
                )
                t1 = min(weight_cutoff, latest_w)
                if (t1 - t0).days < 3:
                    t0 = max(w_start, earliest_w)

                days_span = (t1 - t0).days
                if days_span >= 3:
                    avg_in = valid_sum / float(n_days)
                    s_trend = interpolate_trend(t0, causal_w_dates, causal_w_trends)
                    e_trend = interpolate_trend(t1, causal_w_dates, causal_w_trends)
                    raw_tdee = avg_in - (
                        ((e_trend - s_trend) * KCAL_PER_KG) / float(days_span)
                    )
                    raw_tdee = max(
                        max(1000.0, est_tdee - 1200.0),
                        min(est_tdee + 1200.0, raw_tdee),
                    )
                    progress = min(
                        1.0,
                        (n_days - MIN_NUTRITION_DAYS_FOR_ADAPTATION) / ramp_denom,
                    )
                    ramp = 0.25 + 0.75 * progress
                    alpha = DAILY_TDEE_ALPHA * ramp
                    max_step = MIN_DAILY_TDEE_DELTA + (
                        MAX_DAILY_TDEE_DELTA - MIN_DAILY_TDEE_DELTA
                    ) * progress
                    step = max(-max_step, min(max_step, (raw_tdee - est_tdee) * alpha))
                    est_tdee = max(1000.0, est_tdee + step)

        daily_tdee[eval_day] = round(est_tdee, 0)
        eval_day += timedelta(days=1)

    latest_tdee = daily_tdee[ref_date]

    if start_date is not None and start_date < sim_start:
        fill_day = start_date
        while fill_day < sim_start:
            daily_tdee[fill_day] = round(rounded_base_tdee, 0)
            fill_day += timedelta(days=1)

    # Evaluate trailing 21-day summary against final est_tdee (50% threshold),
    # strictly over completed past days [ref_date - 21d, ref_date - 1d] (excluding today).
    final_min_valid = MIN_VALID_INTAKE_RATIO * max(est_tdee, 1200.0)
    lo_latest = bisect_left(food_dates, latest_window_start)
    hi_latest = bisect_right(food_dates, last_completed_day)
    latest_valid_dates: list[date] = []
    latest_valid_kcals: list[float] = []
    for idx in range(lo_latest, hi_latest):
        k = food_kcals[idx]
        if k >= final_min_valid:
            latest_valid_dates.append(food_dates[idx])
            latest_valid_kcals.append(k)

    valid_nutrition_days_21d = len(latest_valid_kcals)
    avg_intake_21d = (
        round(sum(latest_valid_kcals) / valid_nutrition_days_21d, 1)
        if valid_nutrition_days_21d > 0
        else 0.0
    )

    if weight_dates:
        if valid_nutrition_days_21d > 0:
            first_fd = latest_valid_dates[0]
            start_ref = max(
                latest_window_start,
                first_fd - timedelta(days=1)
                if weight_dates[0] <= first_fd - timedelta(days=1)
                else weight_dates[0],
            )
        else:
            start_ref = max(latest_window_start, weight_dates[0])
        end_ref = min(ref_date, weight_dates[-1])
        start_trend_21d = interpolate_trend(start_ref, weight_dates, weight_trends)
        end_trend_21d = interpolate_trend(end_ref, weight_dates, weight_trends)
    else:
        start_trend_21d = 70.0
        end_trend_21d = 70.0

    # Exact TDEE deltas anchored on ref_date (today's genuine computed TDEE).
    tdee_deltas: dict[str, float | None] = {str(h): None for h in HORIZON_DAYS}
    if earliest_history_day is not None and ref_date in daily_tdee:
        anchor_val = daily_tdee[ref_date]
        for h in HORIZON_DAYS:
            past_day = ref_date - timedelta(days=h)
            if (
                earliest_history_day <= past_day
                and past_day in daily_tdee
                and daily_tdee[past_day] > 0
            ):
                tdee_deltas[str(h)] = round(anchor_val - daily_tdee[past_day], 1)

    status = resolve_algorithm_status(
        valid_nutrition_days_21d, weights_in_window_count
    )

    return DailyTdeeSeriesResult(
        daily_tdee=daily_tdee,
        latest_tdee_kcal=latest_tdee,
        valid_nutrition_days_21d=valid_nutrition_days_21d,
        window_days=window_days,
        avg_intake_21d=avg_intake_21d,
        start_trend_weight_kg=round(start_trend_21d, 2),
        end_trend_weight_kg=round(end_trend_21d, 2),
        weights_in_window_count=weights_in_window_count,
        algorithm_status=status,
        tdee_deltas=tdee_deltas,
        weight_trend_deltas=weight_trend_deltas,
        earliest_history_day=earliest_history_day,
    )


def compute_weekly_recap_pure(
    *,
    checkin_date: date,
    daily_macros: dict[date, tuple[float, float, float, float]],
    target_history: Sequence[tuple[date, float, float]],
    fallback_target_kcal: float,
    fallback_target_protein_g: float,
    weight_by_date: dict[date, float],
    daily_tdee: dict[date, float],
    earliest_history_day: date | None = None,
) -> WeeklyRecapResult:
    """Compute a 7-day recap over the 7 completed days strictly preceding checkin_date.

    - `[period_start, period_end]` = `[checkin_date - 7d, checkin_date - 1d]`.
    - Each day is evaluated against its versioned target from `target_history`:
      - `missing`: empty or `< 50%` of daily `target_kcal`
      - `on_target`: within `±10%` of daily `target_kcal`
      - `over`: `> +10%` above daily `target_kcal`
      - `under`: logged (`>= 50%`) but `< -10%` below daily `target_kcal`
    - Macro/calorie averages are computed strictly across valid logged days (`!= missing`),
      returning `None` when `logged_days == 0`.
    """
    period_end = checkin_date - timedelta(days=1)
    period_start = period_end - timedelta(days=6)

    ordered_targets = sorted(target_history, key=lambda row: row[0])
    target_idx = 0
    if ordered_targets:
        active_kcal = float(ordered_targets[0][1])
        active_prot = float(ordered_targets[0][2])
    else:
        active_kcal = float(fallback_target_kcal)
        active_prot = float(fallback_target_protein_g)

    daily_status: list[WeeklyRecapDayResult] = []
    logged_days = 0
    days_on_target = 0
    sum_kcal = 0.0
    sum_prot = 0.0
    sum_fat = 0.0
    sum_carbs = 0.0
    week_target_kcals: list[float] = []
    week_target_prots: list[float] = []

    for offset in range(7):
        day = period_start + timedelta(days=offset)
        while target_idx < len(ordered_targets) and ordered_targets[target_idx][0] <= day:
            row_kcal = float(ordered_targets[target_idx][1])
            row_prot = float(ordered_targets[target_idx][2])
            if row_kcal > 0:
                active_kcal = row_kcal
                active_prot = row_prot
            target_idx += 1

        day_target_kcal: float | None = round(active_kcal, 0) if active_kcal > 0 else None
        if active_kcal > 0:
            week_target_kcals.append(active_kcal)
        if active_prot > 0:
            week_target_prots.append(active_prot)

        raw_kcal, raw_prot, raw_fat, raw_carbs = daily_macros.get(
            day, (0.0, 0.0, 0.0, 0.0)
        )
        day_kcal = round(max(0.0, float(raw_kcal)), 1)
        day_prot = max(0.0, float(raw_prot))
        day_fat = max(0.0, float(raw_fat))
        day_carbs = max(0.0, float(raw_carbs))

        day_status: WeeklyRecapDayStatus
        if day_kcal <= 0.0:
            day_status = "missing"
        elif day_target_kcal is not None and day_target_kcal > 0.0:
            if day_kcal < (MIN_VALID_INTAKE_RATIO * day_target_kcal - 1e-6):
                day_status = "missing"
            else:
                logged_days += 1
                sum_kcal += day_kcal
                sum_prot += day_prot
                sum_fat += day_fat
                sum_carbs += day_carbs
                low_bound = 0.90 * day_target_kcal - 1e-6
                high_bound = 1.10 * day_target_kcal + 1e-6
                if low_bound <= day_kcal <= high_bound:
                    day_status = "on_target"
                    days_on_target += 1
                elif day_kcal > high_bound:
                    day_status = "over"
                else:
                    day_status = "under"
        else:
            logged_days += 1
            sum_kcal += day_kcal
            sum_prot += day_prot
            sum_fat += day_fat
            sum_carbs += day_carbs
            day_status = "under"

        daily_status.append(
            WeeklyRecapDayResult(
                date=day,
                day_letter=FRENCH_WEEKDAY_LETTERS[day.weekday()],
                kcal=day_kcal,
                target_kcal=day_target_kcal,
                status=day_status,
            )
        )

    if logged_days > 0:
        avg_kcal: float | None = round(sum_kcal / logged_days, 1)
        avg_protein_g: float | None = round(sum_prot / logged_days, 1)
        avg_fat_g: float | None = round(sum_fat / logged_days, 1)
        avg_carbs_g: float | None = round(sum_carbs / logged_days, 1)
    else:
        avg_kcal = None
        avg_protein_g = None
        avg_fat_g = None
        avg_carbs_g = None

    target_kcal: float | None = (
        round(sum(week_target_kcals) / len(week_target_kcals), 0)
        if week_target_kcals
        else None
    )
    target_protein_g: float | None = (
        round(sum(week_target_prots) / len(week_target_prots), 1)
        if week_target_prots
        else None
    )

    # Trend weight evolution over the elapsed 7-day week (never extrapolating beyond latest weigh-in).
    weight_dates = sorted(d for d in weight_by_date.keys() if d <= checkin_date)
    weight_trends = [float(weight_by_date[d]) for d in weight_dates]

    trend_weight_start_kg: float | None = None
    trend_weight_end_kg: float | None = None
    trend_weight_delta_kg: float | None = None
    if weight_dates and weight_dates[-1] >= period_start:
        w_end_date = min(checkin_date, weight_dates[-1])
        w_start_date = max(period_start, weight_dates[0])
        trend_weight_end_kg = round(
            interpolate_trend(w_end_date, weight_dates, weight_trends), 2
        )
        if w_end_date > w_start_date:
            trend_weight_start_kg = round(
                interpolate_trend(w_start_date, weight_dates, weight_trends), 2
            )
            trend_weight_delta_kg = round(
                trend_weight_end_kg - trend_weight_start_kg, 2
            )

    # TDEE evolution over the elapsed 7-day week.
    tdee_start_kcal: float | None = None
    tdee_end_kcal: float | None = None
    tdee_delta_kcal: float | None = None
    raw_end_tdee = daily_tdee.get(checkin_date)
    if raw_end_tdee is not None and raw_end_tdee > 0:
        tdee_end_kcal = round(float(raw_end_tdee), 0)
        if (
            period_start in daily_tdee
            and daily_tdee[period_start] > 0
            and (earliest_history_day is None or earliest_history_day <= period_start)
        ):
            tdee_start_kcal = round(float(daily_tdee[period_start]), 0)
            tdee_delta_kcal = round(tdee_end_kcal - tdee_start_kcal, 0)
        elif (
            earliest_history_day is not None
            and period_start < earliest_history_day < checkin_date
            and earliest_history_day in daily_tdee
            and daily_tdee[earliest_history_day] > 0
        ):
            tdee_start_kcal = round(float(daily_tdee[earliest_history_day]), 0)
            tdee_delta_kcal = round(tdee_end_kcal - tdee_start_kcal, 0)

    return WeeklyRecapResult(
        period_start=period_start,
        period_end=period_end,
        logged_days=logged_days,
        days_on_target=days_on_target,
        avg_kcal=avg_kcal,
        avg_protein_g=avg_protein_g,
        avg_fat_g=avg_fat_g,
        avg_carbs_g=avg_carbs_g,
        target_kcal=target_kcal,
        target_protein_g=target_protein_g,
        trend_weight_start_kg=trend_weight_start_kg,
        trend_weight_end_kg=trend_weight_end_kg,
        trend_weight_delta_kg=trend_weight_delta_kg,
        tdee_start_kcal=tdee_start_kcal,
        tdee_end_kcal=tdee_end_kcal,
        tdee_delta_kcal=tdee_delta_kcal,
        daily_status=daily_status,
    )
