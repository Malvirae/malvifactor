import sys
import unittest
from datetime import UTC, date, datetime, timedelta
from pathlib import Path

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from app.core.timezone import to_local_date
from app.services.tdee_math import (
    clamp_checkin_target_kcal,
    compute_checkin_availability,
    compute_ewma_daily_trends,
    compute_macro_targets_pure,
    compute_maintain_effective_rate,
    interpolate_trend_strict,
    normalize_target_rate,
    resolve_algorithm_status,
    resolve_analytics_day_weight,
    simulate_daily_tdee_series_pure,
)


class TestTimezoneParis(unittest.TestCase):
    def test_utc_to_paris_calendar_date_summer_and_winter(self) -> None:
        # 22:30 UTC on July 15 = 00:30 CEST on July 16 in Paris.
        summer_utc = datetime(2026, 7, 15, 22, 30, tzinfo=UTC)
        self.assertEqual(to_local_date(summer_utc), date(2026, 7, 16))

        # 21:59 UTC on July 15 = 23:59 CEST on July 15 in Paris.
        summer_before_midnight = datetime(2026, 7, 15, 21, 59, tzinfo=UTC)
        self.assertEqual(to_local_date(summer_before_midnight), date(2026, 7, 15))

        # 23:30 UTC on Jan 15 = 00:30 CET on Jan 16 in Paris.
        winter_utc = datetime(2026, 1, 15, 23, 30, tzinfo=UTC)
        self.assertEqual(to_local_date(winter_utc), date(2026, 1, 16))

        # 22:30 UTC on Jan 15 = 23:30 CET on Jan 15 in Paris.
        winter_before_midnight = datetime(2026, 1, 15, 22, 30, tzinfo=UTC)
        self.assertEqual(to_local_date(winter_before_midnight), date(2026, 1, 15))


class TestEwmaWeightTrends(unittest.TestCase):
    def test_multiple_weigh_ins_same_paris_day_count_as_single_step(self) -> None:
        # Day 1: 80.0 kg. Day 2 has 3 weigh-ins (including 22:30 UTC = 00:30 CEST Paris!):
        # mean = (81.0 + 80.6 + 80.8) / 3 = 80.8 -> diff = +0.8 <= 1.2 -> 80.0 + 0.1 * 0.8 = 80.08
        entries = [
            (datetime(2026, 7, 1, 7, 0, tzinfo=UTC), 80.0),
            (datetime(2026, 7, 1, 22, 30, tzinfo=UTC), 81.0),  # July 2 00:30 Paris
            (datetime(2026, 7, 2, 6, 30, tzinfo=UTC), 80.6),   # July 2 08:30 Paris
            (datetime(2026, 7, 2, 18, 0, tzinfo=UTC), 80.8),   # July 2 20:00 Paris
        ]
        trends = compute_ewma_daily_trends(entries)
        self.assertEqual(set(trends.keys()), {date(2026, 7, 1), date(2026, 7, 2)})
        self.assertAlmostEqual(trends[date(2026, 7, 1)], 80.0, places=3)
        self.assertAlmostEqual(trends[date(2026, 7, 2)], 80.08, places=3)

    def test_gap_alpha_is_capped_at_0_35(self) -> None:
        # 10-day gap: 1 - 0.9^10 = 0.6513, must cap strictly at 0.35.
        entries = [
            (datetime(2026, 5, 1, 7, 0, tzinfo=UTC), 80.0),
            (datetime(2026, 5, 11, 7, 0, tzinfo=UTC), 81.0),
        ]
        trends = compute_ewma_daily_trends(entries)
        self.assertAlmostEqual(trends[date(2026, 5, 11)], 80.35, places=3)

    def test_outlier_spike_winsorization_and_hard_cap(self) -> None:
        # +2.0 kg spike -> damped_diff = 1.2 + 0.25 * (2.0 - 1.2) = 1.4 -> +0.14 kg
        entries_soft = [
            (datetime(2026, 5, 1, 7, 0, tzinfo=UTC), 80.0),
            (datetime(2026, 5, 2, 7, 0, tzinfo=UTC), 82.0),
        ]
        trends_soft = compute_ewma_daily_trends(entries_soft)
        self.assertAlmostEqual(trends_soft[date(2026, 5, 2)], 80.14, places=3)

        # +6.0 kg huge spike -> capped at 1.8 -> +0.18 kg
        entries_hard = [
            (datetime(2026, 5, 1, 7, 0, tzinfo=UTC), 80.0),
            (datetime(2026, 5, 2, 7, 0, tzinfo=UTC), 86.0),
        ]
        trends_hard = compute_ewma_daily_trends(entries_hard)
        self.assertAlmostEqual(trends_hard[date(2026, 5, 2)], 80.18, places=3)

        # Symmetric negative -5.0 kg spike -> capped at -1.8 -> -0.18 kg
        entries_neg = [
            (datetime(2026, 5, 1, 7, 0, tzinfo=UTC), 80.0),
            (datetime(2026, 5, 2, 7, 0, tzinfo=UTC), 75.0),
        ]
        trends_neg = compute_ewma_daily_trends(entries_neg)
        self.assertAlmostEqual(trends_neg[date(2026, 5, 2)], 79.82, places=3)


class TestDynamicMaintainAndCheckinCap(unittest.TestCase):
    def test_goal_type_rate_normalization(self) -> None:
        self.assertEqual(normalize_target_rate("maintain", -0.5), 0.0)
        self.assertEqual(normalize_target_rate("maintain", 0.3), 0.0)
        self.assertEqual(normalize_target_rate("lose", 0.4), -0.4)
        self.assertEqual(normalize_target_rate("lose", -0.4), -0.4)
        self.assertEqual(normalize_target_rate("gain", -0.25), 0.25)

    def test_dynamic_maintain_tolerance_zone_and_drift_correction(self) -> None:
        # Inside ±0.5 kg tolerance -> 0.0 kg/wk
        self.assertEqual(compute_maintain_effective_rate(75.0, 75.0), 0.0)
        self.assertEqual(compute_maintain_effective_rate(75.5, 75.0), 0.0)
        self.assertEqual(compute_maintain_effective_rate(74.5, 75.0), 0.0)

        # +1.0 kg above target (excess = 0.5 kg) -> -0.075 kg/wk
        self.assertAlmostEqual(
            compute_maintain_effective_rate(76.0, 75.0), -0.075, places=4
        )
        # +3.0 kg above target -> capped at -0.15 kg/wk
        self.assertAlmostEqual(
            compute_maintain_effective_rate(78.0, 75.0), -0.15, places=4
        )
        # -2.0 kg below target -> capped at +0.15 kg/wk
        self.assertAlmostEqual(
            compute_maintain_effective_rate(73.0, 75.0), 0.15, places=4
        )

    def test_checkin_cap_150_kcal_and_safety_floor(self) -> None:
        # Large drop (-350 kcal) capped to -150 kcal
        self.assertEqual(
            clamp_checkin_target_kcal(
                raw_target_kcal=1850, previous_target_kcal=2200, sex="M"
            ),
            2050.0,
        )
        # Large jump (+300 kcal) capped to +150 kcal
        self.assertEqual(
            clamp_checkin_target_kcal(
                raw_target_kcal=2500, previous_target_kcal=2200, sex="M"
            ),
            2350.0,
        )
        # Safety floor always enforced (M: 1500, F: 1200)
        self.assertEqual(
            clamp_checkin_target_kcal(
                raw_target_kcal=1300, previous_target_kcal=1550, sex="M"
            ),
            1500.0,
        )
        self.assertEqual(
            clamp_checkin_target_kcal(
                raw_target_kcal=1050, previous_target_kcal=1300, sex="F"
            ),
            1200.0,
        )

    def test_macro_budget_coherence_even_on_extreme_profiles(self) -> None:
        cases = [
            ("M", "lose", -0.5, "high", "balanced", 2400, 78.0),
            ("F", "lose", -0.5, "extra_high", "low_fat", 1550, 52.0),
            ("M", "lose", -1.0, "extra_high", "low_fat", 2100, 160.0),
            ("M", "lose", -1.0, "extra_high", "low_carb", 2000, 155.0),
            ("M", "maintain", -0.5, "moderate", "balanced", 2500, 82.0),
        ]
        for sex, goal, rate, prot, diet, tdee, weight in cases:
            m = compute_macro_targets_pure(
                sex=sex,
                goal_type=goal,
                target_rate_kg_per_week=rate,
                protein_preference=prot,
                diet_style=diet,
                calculated_tdee=tdee,
                current_trend_weight_kg=weight,
            )
            self.assertGreaterEqual(m.carbs_g, 0.0)
            total_kcal = m.protein_g * 4.0 + m.fat_g * 9.0 + m.carbs_g * 4.0
            self.assertLessEqual(abs(total_kcal - m.calorie_target), 10.0)
            if goal == "maintain":
                self.assertEqual(m.calorie_target, float(tdee))


class TestAdaptiveTdeeSeriesAndDeltas(unittest.TestCase):
    def test_algorithm_status_strict_conditions(self) -> None:
        # Even with 20 valid nutrition days, < 2 weigh-ins MUST be paused.
        self.assertEqual(resolve_algorithm_status(20, 1), "paused")
        self.assertEqual(resolve_algorithm_status(4, 10), "paused")
        self.assertEqual(resolve_algorithm_status(5, 2), "updating")
        self.assertEqual(resolve_algorithm_status(13, 5), "updating")
        self.assertEqual(resolve_algorithm_status(14, 2), "calibrated")

    def test_50pct_threshold_and_exact_horizon_deltas(self) -> None:
        ref_date = date(2026, 6, 30)
        start = ref_date - timedelta(days=20)
        # 18 days of 2500 kcal + 2 incomplete days of 1100 kcal (44% of 2500 -> MUST be excluded!)
        intakes = []
        weights = {}
        for i in range(20):
            d = start + timedelta(days=i)
            kcal = 1100.0 if i in (3, 10) else 2500.0
            intakes.append((d, kcal))
            # Stable weight 80.0 -> true TDEE ≈ 2500 (starts at 2200 -> ramps upward)
            weights[d] = 80.0
        weights[ref_date] = 80.0

        res = simulate_daily_tdee_series_pure(
            base_tdee=2200.0,
            all_intake_rows=intakes,
            weight_by_date=weights,
            ref_date=ref_date,
        )
        # The 2 days at 1100 kcal (< 50% of ~2200..2400) must be excluded -> 18 valid days
        self.assertEqual(res.valid_nutrition_days_21d, 18)
        self.assertEqual(res.algorithm_status, "calibrated")
        self.assertGreater(res.latest_tdee_kcal, 2200.0)

        # Horizons 3, 7, 14 exist; 30 and 90 MUST be None (only 20 days of history)
        self.assertIsNotNone(res.tdee_deltas["3"])
        self.assertIsNotNone(res.tdee_deltas["7"])
        self.assertIsNotNone(res.tdee_deltas["14"])
        self.assertIsNone(res.tdee_deltas["30"])
        self.assertIsNone(res.tdee_deltas["90"])

        # Anchor must be ref_date (today's genuine computed TDEE, no duplicate of yesterday)
        expected_3d = round(
            res.daily_tdee[ref_date]
            - res.daily_tdee[ref_date - timedelta(days=3)],
            1,
        )
        self.assertEqual(res.tdee_deltas["3"], expected_3d)
        self.assertGreater(res.tdee_deltas["3"], 0.0)
        self.assertNotEqual(
            res.daily_tdee[ref_date],
            res.daily_tdee[ref_date - timedelta(days=1)],
        )

        # Weight deltas: 3, 7, 14 valid (all 0.0), 30 & 90 None
        self.assertEqual(res.weight_trend_deltas["3"], 0.0)
        self.assertEqual(res.weight_trend_deltas["14"], 0.0)
        self.assertIsNone(res.weight_trend_deltas["30"])
        self.assertIsNone(res.weight_trend_deltas["90"])

    def test_daily_tdee_is_strictly_causal_with_zero_retroactive_overwrite_or_flat_tail(
        self,
    ) -> None:
        # Day J = Sunday 2026-06-28, Day J+1 = Monday 2026-06-29
        day_j = date(2026, 6, 28)
        day_j1 = day_j + timedelta(days=1)
        start = day_j - timedelta(days=14)

        # Intakes through Saturday (day_j - 1) and weights through Sunday morning (day_j)
        intakes_j = [
            (start + timedelta(days=i), 2550.0) for i in range(14)
        ]
        weights_j = {
            start + timedelta(days=i): 80.0 for i in range(15)
        }  # includes day_j

        # Even if user already logged food ON day_j itself, it must be strictly excluded on ref_date=day_j
        intakes_with_today = [*intakes_j, (day_j, 4200.0)]

        res_j = simulate_daily_tdee_series_pure(
            base_tdee=2100.0,
            all_intake_rows=intakes_j,
            weight_by_date=weights_j,
            ref_date=day_j,
        )
        res_j_with_today = simulate_daily_tdee_series_pure(
            base_tdee=2100.0,
            all_intake_rows=intakes_with_today,
            weight_by_date=weights_j,
            ref_date=day_j,
        )
        self.assertEqual(res_j.daily_tdee, res_j_with_today.daily_tdee)
        self.assertEqual(
            res_j.valid_nutrition_days_21d,
            res_j_with_today.valid_nutrition_days_21d,
        )
        self.assertEqual(res_j.valid_nutrition_days_21d, 14)

        # Next day (Monday = day_j1): Sunday food (2550 kcal) is now completed and Monday weigh-in (79.9 kg) arrives
        intakes_j1 = [*intakes_j, (day_j, 2550.0)]
        weights_j1 = {**weights_j, day_j1: 79.9}

        res_j1 = simulate_daily_tdee_series_pure(
            base_tdee=2100.0,
            all_intake_rows=intakes_j1,
            weight_by_date=weights_j1,
            ref_date=day_j1,
        )

        # 1. Every historical day up to day_j (inclusive) MUST stay bit-for-bit identical (zero retroactive shift)
        for d, val in res_j.daily_tdee.items():
            self.assertEqual(
                res_j1.daily_tdee[d],
                val,
                f"Retroactive mismatch on {d}: expected {val}, got {res_j1.daily_tdee[d]}",
            )

        # 2. The last two points (day_j and day_j1) MUST evolve distinctly (zero duplicated flat tail)
        self.assertGreater(res_j1.daily_tdee[day_j1], res_j1.daily_tdee[day_j])
        self.assertEqual(res_j1.latest_tdee_kcal, res_j1.daily_tdee[day_j1])

        # 3. Also verify causality when there was a weigh-in gap on day_j (last weigh-in on day_j - 2)
        weights_gap_j = {
            start + timedelta(days=i): 80.0 for i in range(13)
        }  # stops at day_j - 2
        weights_gap_j1 = {**weights_gap_j, day_j1: 79.6}
        res_gap_j = simulate_daily_tdee_series_pure(
            base_tdee=2100.0,
            all_intake_rows=intakes_j,
            weight_by_date=weights_gap_j,
            ref_date=day_j,
        )
        res_gap_j1 = simulate_daily_tdee_series_pure(
            base_tdee=2100.0,
            all_intake_rows=intakes_j1,
            weight_by_date=weights_gap_j1,
            ref_date=day_j1,
        )
        self.assertEqual(res_gap_j1.daily_tdee[day_j], res_gap_j.daily_tdee[day_j])
        self.assertNotEqual(res_gap_j1.daily_tdee[day_j1], res_gap_j1.daily_tdee[day_j])

    def test_analytics_trend_weight_has_no_flat_tail_after_latest_weigh_in(self) -> None:
        d1 = date(2026, 6, 10)
        d2 = date(2026, 6, 12)  # 1-day gap on June 11
        d3 = date(2026, 6, 14)  # latest weigh-in; today is June 16 (no weigh-in on June 15 or 16)
        today = date(2026, 6, 16)

        weight_by_day = {
            d1: (80.0, 80.0),
            d2: (79.6, 79.88),
            d3: (79.2, 79.72),
        }
        latest_w = d3

        # Days with real weigh-ins return their values
        self.assertEqual(
            resolve_analytics_day_weight(
                day=d3, weight_by_day=weight_by_day, latest_weight_date=latest_w
            ),
            (79.2, 79.72),
        )
        # Days strictly AFTER latest_weight_date (June 15 & June 16) MUST return (None, None)
        for after_day in (date(2026, 6, 15), today):
            self.assertEqual(
                resolve_analytics_day_weight(
                    day=after_day,
                    weight_by_day=weight_by_day,
                    latest_weight_date=latest_w,
                ),
                (None, None),
            )

        # Strict interpolation interpolates between weigh-ins (June 11) but returns None before d1 or after d3
        w_dates = [d1, d2, d3]
        w_trends = [80.0, 79.88, 79.72]
        self.assertIsNone(interpolate_trend_strict(date(2026, 6, 9), w_dates, w_trends))
        self.assertAlmostEqual(
            interpolate_trend_strict(date(2026, 6, 11), w_dates, w_trends),
            79.94,
            places=3,
        )
        self.assertIsNone(interpolate_trend_strict(date(2026, 6, 15), w_dates, w_trends))
        self.assertIsNone(interpolate_trend_strict(today, w_dates, w_trends))


class TestCheckinAvailability(unittest.TestCase):
    def test_eve_returns_early_available_and_not_due(self) -> None:
        # Check-in configured on Monday (0); today is Sunday 2026-11-29 (weekday == 6).
        sunday = date(2026, 11, 29)
        self.assertEqual(sunday.weekday(), 6)

        # First ever check-in on Sunday -> Early only
        is_due, is_early, can_checkin = compute_checkin_availability(
            ref_date=sunday,
            checkin_day=0,
            last_checkin_date=None,
        )
        self.assertFalse(is_due)
        self.assertTrue(is_early)
        self.assertTrue(can_checkin)

        # Previous check-in was last Monday (6 days ago -> >= 5 and < 7) -> Early only
        is_due2, is_early2, can_checkin2 = compute_checkin_availability(
            ref_date=sunday,
            checkin_day=0,
            last_checkin_date=date(2026, 11, 23),
        )
        self.assertFalse(is_due2)
        self.assertTrue(is_early2)
        self.assertTrue(can_checkin2)

    def test_scheduled_day_and_overdue_return_due_and_not_early(self) -> None:
        # Monday 2026-11-30 (weekday == 0), configured Monday (0)
        monday = date(2026, 11, 30)
        self.assertEqual(monday.weekday(), 0)
        is_due, is_early, can_checkin = compute_checkin_availability(
            ref_date=monday,
            checkin_day=0,
            last_checkin_date=date(2026, 11, 23),
        )
        self.assertTrue(is_due)
        self.assertFalse(is_early)
        self.assertTrue(can_checkin)

        # Tuesday 2026-12-01 (missed Monday, last check-in 8 days ago -> overdue >= 7d)
        tuesday = date(2026, 12, 1)
        is_due_ov, is_early_ov, can_ov = compute_checkin_availability(
            ref_date=tuesday,
            checkin_day=0,
            last_checkin_date=date(2026, 11, 23),
        )
        self.assertTrue(is_due_ov)
        self.assertFalse(is_early_ov)
        self.assertTrue(can_ov)

    def test_locked_after_recent_early_checkin_or_midweek(self) -> None:
        # User already accepted Early Check-In on Sunday; on Monday (1 day later) -> locked
        monday = date(2026, 11, 30)
        is_due, is_early, can_checkin = compute_checkin_availability(
            ref_date=monday,
            checkin_day=0,
            last_checkin_date=date(2026, 11, 29),
        )
        self.assertFalse(is_due)
        self.assertFalse(is_early)
        self.assertFalse(can_checkin)

        # Mid-week Wednesday with no prior check-in -> locked
        wednesday = date(2026, 12, 2)
        is_due_w, is_early_w, can_w = compute_checkin_availability(
            ref_date=wednesday,
            checkin_day=0,
            last_checkin_date=None,
        )
        self.assertFalse(is_due_w)
        self.assertFalse(is_early_w)
        self.assertFalse(can_w)


if __name__ == "__main__":
    unittest.main()
