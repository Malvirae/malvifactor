import math
import sys
import unittest
from datetime import UTC, date, datetime, timedelta
from pathlib import Path

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from app.services.tdee_math import simulate_daily_tdee_series_pure
from app.services.weight_trend_service import (
    compute_weight_trend,
    normalize_weight_trend_mode,
)


class WeightTrendServiceTests(unittest.TestCase):
    def test_v2_isolated_spike_damped_marginally_and_retroactively(self) -> None:
        """A single +1.2 kg water-retention spike moves V2 by < 0.25 kg and RTS damps it further."""
        d0 = date(2026, 6, 1)
        # 7 normal days at 80.0, day 7 spikes to 81.2 (+1.2 kg), then 7 normal days at 80.0.
        full_series = [
            (d0 + timedelta(days=i), 81.2 if i == 7 else 80.0)
            for i in range(15)
        ]

        # On the day of the spike (before normal weigh-ins arrive): bump must stay < 0.25 kg.
        causal_on_spike = compute_weight_trend(full_series[:8], mode="v2")
        causal_bump = causal_on_spike[-1].trend_weight_kg - 80.0
        self.assertGreater(causal_bump, 0.0)
        self.assertLess(
            causal_bump,
            0.25,
            f"Causal spike bump too large: {causal_bump:.3f} kg",
        )

        # Once weight returns to 80.0 kg, RTS backward smoother must damp day 7 even further.
        smoothed_full = compute_weight_trend(full_series, mode="v2")
        rts_bump = smoothed_full[7].trend_weight_kg - 80.0
        self.assertLess(rts_bump, causal_bump)
        self.assertLess(
            rts_bump,
            0.15,
            f"RTS retroactively damped bump too large: {rts_bump:.3f} kg",
        )
        # Final day should settle right back near baseline 80.0 kg.
        self.assertAlmostEqual(smoothed_full[-1].trend_weight_kg, 80.0, delta=0.10)

    def test_v2_has_significantly_lower_lag_than_v1_on_linear_loss(self) -> None:
        """On a steady -0.1 kg/day drop over 21 days, V2 lag is far lower than V1 EWMA lag."""
        d0 = date(2026, 7, 1)
        weigh_ins = [
            (d0 + timedelta(days=i), round(80.0 - 0.1 * i, 3))
            for i in range(21)
        ]

        v1 = compute_weight_trend(weigh_ins, mode="v1")
        v2 = compute_weight_trend(weigh_ins, mode="v2")

        self.assertEqual(len(v1), 21)
        self.assertEqual(len(v2), 21)

        true_end = 78.0
        v1_end_lag = abs(v1[-1].trend_weight_kg - true_end)
        v2_end_lag = abs(v2[-1].trend_weight_kg - true_end)

        # V1 EWMA (alpha=0.10) lags by ~0.79 kg; V2 Kalman+RTS lags by ~0.23 kg (< 40% of V1).
        self.assertGreater(v1_end_lag, 0.65)
        self.assertLess(v2_end_lag, 0.30)
        self.assertLess(v2_end_lag, v1_end_lag * 0.45)

        # Mid-series (day 10, true weight 79.0 kg): RTS virtually eliminates lag.
        v1_mid_lag = abs(v1[10].trend_weight_kg - 79.0)
        v2_mid_lag = abs(v2[10].trend_weight_kg - 79.0)
        self.assertLess(v2_mid_lag, 0.08)
        self.assertLess(v2_mid_lag, v1_mid_lag * 0.2)

        # V2 daily slope should clearly reflect the downward trend (~ -0.06..-0.10 kg/day).
        self.assertLess(v2[-1].daily_slope_kg, -0.05)

    def test_missing_days_gaps_produce_continuous_smooth_curve_without_nan_or_jumps(
        self,
    ) -> None:
        """3-day weigh-in gaps yield continuous trend_weight_kg with None scale weights and no jumps."""
        d0 = date(2026, 8, 1)
        # Missing days: 4, 5, 6 (3-day gap) and 11, 12, 13 (3-day gap)
        missing = {4, 5, 6, 11, 12, 13}
        weigh_ins = [
            (d0 + timedelta(days=i), 75.0 - 0.05 * i)
            for i in range(18)
            if i not in missing
        ]

        for mode in ("v1", "v2"):
            series = compute_weight_trend(weigh_ins, mode=mode)
            self.assertEqual(len(series), 18)

            for idx, pt in enumerate(series):
                self.assertEqual(pt.date, d0 + timedelta(days=idx))
                self.assertFalse(math.isnan(pt.trend_weight_kg))
                self.assertFalse(math.isinf(pt.trend_weight_kg))
                self.assertFalse(math.isnan(pt.daily_slope_kg))
                self.assertFalse(math.isinf(pt.daily_slope_kg))
                if idx in missing:
                    self.assertIsNone(pt.scale_weight_kg)
                else:
                    self.assertIsNotNone(pt.scale_weight_kg)

                if idx > 0:
                    step = abs(pt.trend_weight_kg - series[idx - 1].trend_weight_kg)
                    self.assertLess(
                        step,
                        0.15,
                        f"Unexpected jump in mode={mode} at day {idx}: {step:.3f} kg",
                    )

    def test_v2_goal_prior_gently_guides_slope_without_overriding_real_measurements(
        self,
    ) -> None:
        """use_goal_prior=True nudges slope toward goal rate but respects real scale data."""
        d0 = date(2026, 9, 1)
        # Part A: gentle nudging during a short noisy/sparse period with loss goal (-0.5 kg/wk)
        goal_loss_per_day = -0.5 / 7.0
        sparse_loss = [
            (d0 + timedelta(days=0), 80.0),
            (d0 + timedelta(days=1), 79.9),
            # 3-day gap
            (d0 + timedelta(days=5), 79.6),
            (d0 + timedelta(days=6), 79.55),
        ]
        no_prior = compute_weight_trend(
            sparse_loss,
            mode="v2",
            use_goal_prior=False,
            goal_rate_kg_per_day=goal_loss_per_day,
        )
        with_prior = compute_weight_trend(
            sparse_loss,
            mode="v2",
            use_goal_prior=True,
            goal_rate_kg_per_day=goal_loss_per_day,
        )
        # Slope with loss goal prior should be more negative (closer to -0.071 kg/day) than without
        self.assertLess(with_prior[-1].daily_slope_kg, no_prior[-1].daily_slope_kg)

        # Part B: real measurements strongly contradict the goal (user is actually gaining +0.1 kg/day
        # while goal says lose -0.5 kg/wk) -> Kalman MUST follow real measurements, never ignore them!
        actual_gain = [
            (d0 + timedelta(days=i), 80.0 + 0.1 * i)
            for i in range(21)
        ]
        gain_with_loss_prior = compute_weight_trend(
            actual_gain,
            mode="v2",
            use_goal_prior=True,
            goal_rate_kg_per_day=goal_loss_per_day,
        )
        gain_no_prior = compute_weight_trend(
            actual_gain,
            mode="v2",
            use_goal_prior=False,
        )
        # True end weight is 82.0 kg; smoothed trend must clearly rise well above 81.3 kg
        # and RTS mid-series velocity must stay strongly positive (real data wins over prior),
        # while still being slightly tempered compared to no_prior.
        self.assertGreater(gain_with_loss_prior[-1].trend_weight_kg, 81.3)
        self.assertGreater(
            gain_with_loss_prior[-1].trend_weight_kg - gain_with_loss_prior[0].trend_weight_kg,
            0.8,
        )
        self.assertGreater(gain_with_loss_prior[10].daily_slope_kg, 0.03)
        self.assertLess(
            gain_with_loss_prior[10].daily_slope_kg,
            gain_no_prior[10].daily_slope_kg,
        )

    def test_paris_timezone_same_day_averaging_and_edge_cases(self) -> None:
        self.assertEqual(compute_weight_trend([]), [])
        self.assertEqual(normalize_weight_trend_mode("V1"), "v1")
        self.assertEqual(normalize_weight_trend_mode("v2"), "v2")
        self.assertEqual(normalize_weight_trend_mode("unknown"), "v2")
        self.assertEqual(normalize_weight_trend_mode(None), "v2")

        # 22:30 UTC on July 1 = 00:30 CEST on July 2 in Europe/Paris -> averages with July 2 weigh-in!
        entries = [
            (datetime(2026, 7, 1, 7, 0, tzinfo=UTC), 80.0),
            (datetime(2026, 7, 1, 22, 30, tzinfo=UTC), 81.0),  # July 2 Paris
            (datetime(2026, 7, 2, 7, 0, tzinfo=UTC), 80.6),    # July 2 Paris -> mean 80.8
        ]
        v1 = compute_weight_trend(entries, mode="v1")
        self.assertEqual(len(v1), 2)
        self.assertEqual(v1[0].date, date(2026, 7, 1))
        self.assertEqual(v1[1].date, date(2026, 7, 2))
        self.assertAlmostEqual(v1[1].scale_weight_kg, 80.8, places=2)
        # 80.0 * 0.9 + 80.8 * 0.1 = 80.08
        self.assertAlmostEqual(v1[1].trend_weight_kg, 80.08, places=2)

    def test_tdee_engine_counts_only_real_scale_weigh_ins_when_using_continuous_v2_trend(
        self,
    ) -> None:
        """Passing continuous daily V2 trend + real scale dates keeps algorithm_status accurate."""
        ref_date = date(2026, 10, 25)
        start = ref_date - timedelta(days=25)
        # Only 1 weigh-in 25 days ago and 1 weigh-in today -> only 1 real weigh-in in trailing 21d!
        weigh_ins = [
            (start, 80.0),
            (ref_date, 79.0),
        ]
        v2 = compute_weight_trend(weigh_ins, mode="v2")
        self.assertEqual(len(v2), 26)

        weight_by_date = {pt.date: pt.trend_weight_kg for pt in v2}
        scale_dates = [pt.date for pt in v2 if pt.scale_weight_kg is not None]
        intakes = [(ref_date - timedelta(days=i), 2200.0) for i in range(1, 16)]

        res = simulate_daily_tdee_series_pure(
            base_tdee=2300.0,
            all_intake_rows=intakes,
            weight_by_date=weight_by_date,
            scale_weight_dates=scale_dates,
            ref_date=ref_date,
        )
        # Only 1 real weigh-in inside [ref_date - 21d, ref_date] -> must stay paused!
        self.assertEqual(res.weights_in_window_count, 1)
        self.assertEqual(res.algorithm_status, "paused")


if __name__ == "__main__":
    unittest.main()
