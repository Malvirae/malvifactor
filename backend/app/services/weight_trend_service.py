"""Weight Trend smoothing engine inspired by MacroFactor (V1 EWMA & V2 2D Kalman + RTS).

100% pure Python (standard library only, explicit 2x2 matrix algebra) so it executes
in under 1 ms for multi-year histories with zero heavy scientific dependencies.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import date, datetime, timedelta
from typing import Any, Literal, Mapping, Sequence

from app.core.timezone import to_local_date

WeightTrendMode = Literal["v1", "v2"]

# V1 (EWMA) constants
V1_EWMA_ALPHA: float = 0.10

# V2 (2D Kalman + RTS) constants calibrated for human body weight
V2_GAMMA_NO_PRIOR: float = 0.96
V2_GAMMA_WITH_PRIOR: float = 0.92
V2_MEASUREMENT_VARIANCE_R: float = 0.25  # sigma = 0.5 kg (water/glycogen/salt noise)
V2_PROCESS_Q_WEIGHT: float = 0.0008
V2_PROCESS_Q_VELOCITY: float = 0.00012
V2_INIT_VEL_VARIANCE: float = 0.0015  # sigma_v0 ~= 0.039 kg/day (~0.27 kg/week)
V2_MAX_ABS_GOAL_RATE_PER_DAY: float = 0.35  # safety clamp (~2.45 kg/week)


@dataclass(slots=True)
class WeightTrendPoint:
    """Daily weight trend output for a single calendar date."""

    date: date
    scale_weight_kg: float | None
    trend_weight_kg: float
    daily_slope_kg: float


def normalize_weight_trend_mode(mode: str | None) -> WeightTrendMode:
    """Normalize user preference to 'v1' or 'v2' (defaults to 'v2')."""
    if mode is not None and str(mode).strip().lower() == "v1":
        return "v1"
    return "v2"


def _extract_day_and_weight(item: Any) -> tuple[date, float]:
    """Extract (local Europe/Paris date, weight_kg) from tuple, dict, or ORM object."""
    if isinstance(item, Mapping):
        raw_ts = item.get("measured_at", item.get("date"))
        raw_w = item.get("weight_kg", item.get("scale_weight_kg"))
    elif isinstance(item, tuple) and len(item) >= 2:
        raw_ts, raw_w = item[0], item[1]
    else:
        raw_ts = getattr(item, "measured_at", getattr(item, "date", None))
        raw_w = getattr(item, "weight_kg", getattr(item, "scale_weight_kg", None))

    if raw_ts is None or raw_w is None:
        raise ValueError(f"Invalid weigh-in record: {item!r}")

    if isinstance(raw_ts, datetime):
        local_day = to_local_date(raw_ts)
    elif isinstance(raw_ts, date):
        local_day = raw_ts
    elif isinstance(raw_ts, str):
        parsed = datetime.fromisoformat(raw_ts) if "T" in raw_ts else date.fromisoformat(raw_ts)
        local_day = to_local_date(parsed) if isinstance(parsed, datetime) else parsed
    else:
        raise TypeError(f"Unsupported timestamp type: {type(raw_ts)!r}")

    return local_day, float(raw_w)


def _group_daily_means(weigh_ins: Sequence[Any]) -> dict[date, float]:
    """Group weigh-ins by Europe/Paris calendar day and average same-day measurements."""
    buckets: dict[date, list[float]] = {}
    for item in weigh_ins:
        day, weight = _extract_day_and_weight(item)
        if weight > 0.0:
            buckets.setdefault(day, []).append(weight)

    return {
        day: sum(vals) / float(len(vals))
        for day, vals in buckets.items()
    }


def _compute_v1_ewma(
    days: list[date],
    daily_means: dict[date, float],
) -> list[WeightTrendPoint]:
    """Mode V1: linear interpolation across missing days + causal EWMA (alpha = 0.10)."""
    n = len(days)
    known_indices = [idx for idx, d in enumerate(days) if d in daily_means]

    # Build linearly interpolated scale weight vector across all calendar days
    interp_weights = [0.0] * n
    for k, idx in enumerate(known_indices):
        w0 = daily_means[days[idx]]
        interp_weights[idx] = w0
        if k + 1 < len(known_indices):
            next_idx = known_indices[k + 1]
            w1 = daily_means[days[next_idx]]
            span = next_idx - idx
            for step in range(1, span):
                frac = step / float(span)
                interp_weights[idx + step] = w0 + (w1 - w0) * frac

    points: list[WeightTrendPoint] = []
    trend = interp_weights[0]
    for i, d in enumerate(days):
        if i == 0:
            slope = 0.0
        else:
            prev_trend = trend
            trend = V1_EWMA_ALPHA * interp_weights[i] + (1.0 - V1_EWMA_ALPHA) * prev_trend
            slope = trend - prev_trend

        raw = daily_means.get(d)
        points.append(
            WeightTrendPoint(
                date=d,
                scale_weight_kg=round(raw, 2) if raw is not None else None,
                trend_weight_kg=round(trend, 2),
                daily_slope_kg=round(slope, 5),
            )
        )
    return points


def _compute_v2_kalman_rts(
    days: list[date],
    daily_means: dict[date, float],
    *,
    use_goal_prior: bool,
    goal_rate_kg_per_day: float,
) -> list[WeightTrendPoint]:
    """Mode V2: 2D state-space Kalman filter [weight, velocity] + RTS backward smoother."""
    n = len(days)
    gamma = V2_GAMMA_WITH_PRIOR if use_goal_prior else V2_GAMMA_NO_PRIOR
    clamped_goal = max(
        -V2_MAX_ABS_GOAL_RATE_PER_DAY,
        min(V2_MAX_ABS_GOAL_RATE_PER_DAY, float(goal_rate_kg_per_day)),
    )
    drift_v = (1.0 - gamma) * clamped_goal if use_goal_prior else 0.0

    r_var = V2_MEASUREMENT_VARIANCE_R
    q00 = V2_PROCESS_Q_WEIGHT
    q11 = V2_PROCESS_Q_VELOCITY

    # Filtered states x_{t|t} and covariances P_{t|t}
    filt_w = [0.0] * n
    filt_v = [0.0] * n
    filt_p00 = [0.0] * n
    filt_p01 = [0.0] * n
    filt_p11 = [0.0] * n

    # Predicted states x_{t|t-1} and covariances P_{t|t-1} (stored for RTS pass)
    pred_w = [0.0] * n
    pred_v = [0.0] * n
    pred_p00 = [0.0] * n
    pred_p01 = [0.0] * n
    pred_p11 = [0.0] * n

    # Initialization on day 0 (first day is guaranteed to have a measurement)
    w0 = daily_means[days[0]]
    v0 = clamped_goal if use_goal_prior else 0.0

    filt_w[0] = w0
    filt_v[0] = v0
    filt_p00[0] = r_var
    filt_p01[0] = 0.0
    filt_p11[0] = V2_INIT_VEL_VARIANCE

    pred_w[0] = w0
    pred_v[0] = v0
    pred_p00[0] = r_var
    pred_p01[0] = 0.0
    pred_p11[0] = V2_INIT_VEL_VARIANCE

    # Forward Kalman pass
    for t in range(1, n):
        pw = filt_w[t - 1]
        pv = filt_v[t - 1]
        p00 = filt_p00[t - 1]
        p01 = filt_p01[t - 1]
        p11 = filt_p11[t - 1]

        # 1) Predict state: x_{t|t-1} = F x_{t-1|t-1} + u
        xw_pred = pw + pv
        xv_pred = gamma * pv + drift_v

        # 2) Predict covariance: P_{t|t-1} = F P_{t-1|t-1} F^T + Q
        # F = [[1, 1], [0, gamma]]
        pp00 = p00 + 2.0 * p01 + p11 + q00
        pp01 = gamma * (p01 + p11)
        pp11 = (gamma * gamma) * p11 + q11

        pred_w[t] = xw_pred
        pred_v[t] = xv_pred
        pred_p00[t] = pp00
        pred_p01[t] = pp01
        pred_p11[t] = pp11

        z = daily_means.get(days[t])
        if z is None:
            # Missing day: pure prediction step (no fake measurement injected)
            filt_w[t] = xw_pred
            filt_v[t] = xv_pred
            filt_p00[t] = pp00
            filt_p01[t] = pp01
            filt_p11[t] = pp11
        else:
            # Measurement update with H = [1, 0], R = r_var
            innov = z - xw_pred
            s_val = pp00 + r_var
            k0 = pp00 / s_val
            k1 = pp01 / s_val

            filt_w[t] = xw_pred + k0 * innov
            filt_v[t] = xv_pred + k1 * innov

            # Joseph stabilized symmetric covariance update:
            # P = (I - K H) P^- (I - K H)^T + K R K^T
            a = 1.0 - k0
            filt_p00[t] = a * a * pp00 + k0 * k0 * r_var
            filt_p01[t] = a * (pp01 - k1 * pp00) + k0 * k1 * r_var
            filt_p11[t] = (
                pp11 - 2.0 * k1 * pp01 + k1 * k1 * pp00 + k1 * k1 * r_var
            )

    # Backward RTS (Rauch-Tung-Striebel) smoother pass
    smooth_w = list(filt_w)
    smooth_v = list(filt_v)

    for t in range(n - 2, -1, -1):
        # P_{t+1|t} (symmetric 2x2)
        np00 = pred_p00[t + 1]
        np01 = pred_p01[t + 1]
        np11 = pred_p11[t + 1]

        det = np00 * np11 - np01 * np01
        if abs(det) < 1e-18:
            continue
        inv_det = 1.0 / det

        # P_{t+1|t}^{-1}
        inv00 = np11 * inv_det
        inv01 = -np01 * inv_det
        inv11 = np00 * inv_det

        # M = P_{t|t} F^T, where F^T = [[1, 0], [1, gamma]]
        fp00 = filt_p00[t]
        fp01 = filt_p01[t]
        fp11 = filt_p11[t]

        m00 = fp00 + fp01
        m01 = gamma * fp01
        m10 = fp01 + fp11
        m11 = gamma * fp11

        # Smoother gain C_t = M * P_{t+1|t}^{-1}
        c00 = m00 * inv00 + m01 * inv01
        c01 = m00 * inv01 + m01 * inv11
        c10 = m10 * inv00 + m11 * inv01
        c11 = m10 * inv01 + m11 * inv11

        # State residual (x_{t+1|N} - x_{t+1|t})
        dw = smooth_w[t + 1] - pred_w[t + 1]
        dv = smooth_v[t + 1] - pred_v[t + 1]

        smooth_w[t] = filt_w[t] + c00 * dw + c01 * dv
        smooth_v[t] = filt_v[t] + c10 * dw + c11 * dv

    points: list[WeightTrendPoint] = []
    for i, d in enumerate(days):
        raw = daily_means.get(d)
        points.append(
            WeightTrendPoint(
                date=d,
                scale_weight_kg=round(raw, 2) if raw is not None else None,
                trend_weight_kg=round(smooth_w[i], 2),
                daily_slope_kg=round(smooth_v[i], 5),
            )
        )
    return points


def compute_weight_trend(
    weigh_ins: Sequence[Any],
    mode: str = "v2",
    use_goal_prior: bool = False,
    goal_rate_kg_per_day: float = 0.0,
) -> list[WeightTrendPoint]:
    """Compute daily smoothed weight trend series using V1 (EWMA) or V2 (Kalman 2D + RTS).

    Args:
        weigh_ins: Sequence of `(measured_at, weight_kg)` tuples, dicts, or `WeightLog` objects.
        mode: `'v2'` (2D Kalman + RTS smoother, default) or `'v1'` (classic EWMA alpha=0.10).
        use_goal_prior: In V2 mode, gently regularizes daily velocity toward `goal_rate_kg_per_day`.
        goal_rate_kg_per_day: Target daily rate of weight change in kg/day (negative for fat loss).

    Returns:
        Continuous daily list of `WeightTrendPoint` from the first weigh-in date to the last
        weigh-in date (inclusive), with `scale_weight_kg=None` on unweighed days.
    """
    daily_means = _group_daily_means(weigh_ins)
    if not daily_means:
        return []

    first_day = min(daily_means.keys())
    last_day = max(daily_means.keys())
    total_days = (last_day - first_day).days + 1
    days = [first_day + timedelta(days=offset) for offset in range(total_days)]

    resolved_mode = normalize_weight_trend_mode(mode)
    if resolved_mode == "v1":
        return _compute_v1_ewma(days, daily_means)

    return _compute_v2_kalman_rts(
        days,
        daily_means,
        use_goal_prior=bool(use_goal_prior),
        goal_rate_kg_per_day=float(goal_rate_kg_per_day),
    )
