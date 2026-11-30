import sys
import unittest
from datetime import date, timedelta
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.services.barcode_utils import build_barcode_lookup_candidates  # noqa: E402
from app.services.tdee_math import compute_weekly_recap_pure  # noqa: E402


class BarcodeNormalizationTests(unittest.TestCase):
    def test_upca_12_digits_falls_back_to_zero_prefixed_ean13(self) -> None:
        self.assertEqual(
            build_barcode_lookup_candidates("036000291452"),
            ["036000291452", "0036000291452"],
        )

    def test_zero_prefixed_ean13_falls_back_to_12_digit_upca(self) -> None:
        self.assertEqual(
            build_barcode_lookup_candidates("0036000291452"),
            ["0036000291452", "036000291452"],
        )

    def test_french_ean13_and_ean8_keep_single_candidate(self) -> None:
        self.assertEqual(
            build_barcode_lookup_candidates("3017620422003"),
            ["3017620422003"],
        )
        self.assertEqual(
            build_barcode_lookup_candidates("96385074"),
            ["96385074"],
        )

    def test_whitespace_stripped_and_empty_rejected(self) -> None:
        self.assertEqual(
            build_barcode_lookup_candidates(" 0360 0029 1452 "),
            ["036000291452", "0036000291452"],
        )
        self.assertEqual(build_barcode_lookup_candidates("   "), [])


class WeeklyRecapTests(unittest.TestCase):
    def test_full_monday_week_statuses_averages_and_deltas(self) -> None:
        # Monday 2026-11-30 check-in -> 7 completed days Mon 2026-11-23 .. Sun 2026-11-29
        checkin_monday = date(2026, 11, 30)
        period_start = date(2026, 11, 23)
        period_end = date(2026, 11, 29)

        # Target = 2000 kcal, 160 g protein
        # Bounds: missing < 1000; on_target in [1800, 2200]; over > 2200; under in [1000, 1800)
        daily_macros = {
            date(2026, 11, 23): (2000.0, 160.0, 65.0, 195.0),  # Mon: on_target
            date(2026, 11, 24): (1800.0, 150.0, 60.0, 165.0),  # Tue: on_target (-10% boundary)
            date(2026, 11, 25): (2200.0, 170.0, 70.0, 220.0),  # Wed: on_target (+10% boundary)
            date(2026, 11, 26): (2500.0, 180.0, 85.0, 250.0),  # Thu: over
            date(2026, 11, 27): (1500.0, 140.0, 50.0, 120.0),  # Fri: under (>= 50%)
            date(2026, 11, 28): (800.0, 60.0, 20.0, 90.0),     # Sat: missing (< 50% of 2000)
            # Sun 2026-11-29: not logged -> missing
        }
        target_history = [(date(2026, 11, 1), 2000.0, 160.0)]
        weight_by_date = {
            date(2026, 11, 23): 80.50,
            date(2026, 11, 26): 80.30,
            date(2026, 11, 30): 80.05,
        }
        daily_tdee = {
            date(2026, 11, 23) + timedelta(days=i): 2500.0 + i * 5.0
            for i in range(8)
        }

        recap = compute_weekly_recap_pure(
            checkin_date=checkin_monday,
            daily_macros=daily_macros,
            target_history=target_history,
            fallback_target_kcal=2000.0,
            fallback_target_protein_g=160.0,
            weight_by_date=weight_by_date,
            daily_tdee=daily_tdee,
            earliest_history_day=date(2026, 11, 1),
        )

        self.assertEqual(recap.period_start, period_start)
        self.assertEqual(recap.period_end, period_end)
        self.assertEqual(recap.logged_days, 5)
        self.assertEqual(recap.days_on_target, 3)

        # Averages strictly over the 5 valid logged days (Sat 800 kcal excluded)
        self.assertEqual(recap.avg_kcal, round((2000 + 1800 + 2200 + 2500 + 1500) / 5.0, 1))
        self.assertEqual(recap.avg_protein_g, round((160 + 150 + 170 + 180 + 140) / 5.0, 1))
        self.assertEqual(recap.avg_fat_g, round((65 + 60 + 70 + 85 + 50) / 5.0, 1))
        self.assertEqual(recap.avg_carbs_g, round((195 + 165 + 220 + 250 + 120) / 5.0, 1))

        self.assertEqual(recap.target_kcal, 2000.0)
        self.assertEqual(recap.target_protein_g, 160.0)

        self.assertEqual(recap.trend_weight_start_kg, 80.50)
        self.assertEqual(recap.trend_weight_end_kg, 80.05)
        self.assertEqual(recap.trend_weight_delta_kg, -0.45)

        self.assertEqual(recap.tdee_start_kcal, 2500.0)
        self.assertEqual(recap.tdee_end_kcal, 2535.0)
        self.assertEqual(recap.tdee_delta_kcal, 35.0)

        self.assertEqual(
            [d.day_letter for d in recap.daily_status],
            ["L", "M", "M", "J", "V", "S", "D"],
        )
        self.assertEqual(
            [d.status for d in recap.daily_status],
            ["on_target", "on_target", "on_target", "over", "under", "missing", "missing"],
        )

    def test_versioned_target_history_mid_week_change(self) -> None:
        checkin_monday = date(2026, 11, 30)
        # Mon-Wed target = 2000, Thu-Sun target = 2400
        target_history = [
            (date(2026, 11, 1), 2000.0, 150.0),
            (date(2026, 11, 26), 2400.0, 170.0),
        ]
        daily_macros = {
            date(2026, 11, 23): (2000.0, 150.0, 60.0, 210.0),  # on_target vs 2000
            date(2026, 11, 26): (2350.0, 170.0, 70.0, 260.0),  # on_target vs 2400 (would be over vs 2000!)
            date(2026, 11, 27): (2000.0, 160.0, 65.0, 190.0),  # under vs 2400 (< 2160)
        }

        recap = compute_weekly_recap_pure(
            checkin_date=checkin_monday,
            daily_macros=daily_macros,
            target_history=target_history,
            fallback_target_kcal=2400.0,
            fallback_target_protein_g=170.0,
            weight_by_date={},
            daily_tdee={},
        )

        self.assertEqual(recap.logged_days, 3)
        self.assertEqual(recap.days_on_target, 2)
        self.assertEqual(recap.daily_status[0].target_kcal, 2000.0)
        self.assertEqual(recap.daily_status[0].status, "on_target")
        self.assertEqual(recap.daily_status[3].target_kcal, 2400.0)
        self.assertEqual(recap.daily_status[3].status, "on_target")
        self.assertEqual(recap.daily_status[4].status, "under")

    def test_partial_first_week_handles_null_deltas_gracefully(self) -> None:
        checkin_monday = date(2026, 11, 30)
        daily_macros = {
            date(2026, 11, 28): (2100.0, 155.0, 70.0, 210.0),
            date(2026, 11, 29): (1950.0, 165.0, 62.0, 185.0),
        }
        # Only a single weigh-in so far -> end weight exists, delta is None
        weight_by_date = {date(2026, 11, 29): 78.40}
        daily_tdee = {
            date(2026, 11, 28): 2400.0,
            date(2026, 11, 29): 2400.0,
            date(2026, 11, 30): 2400.0,
        }

        recap = compute_weekly_recap_pure(
            checkin_date=checkin_monday,
            daily_macros=daily_macros,
            target_history=[],
            fallback_target_kcal=2000.0,
            fallback_target_protein_g=160.0,
            weight_by_date=weight_by_date,
            daily_tdee=daily_tdee,
            earliest_history_day=date(2026, 11, 28),
        )

        self.assertEqual(recap.logged_days, 2)
        self.assertEqual(recap.days_on_target, 2)
        self.assertEqual(recap.avg_kcal, 2025.0)
        self.assertEqual(recap.avg_protein_g, 160.0)
        self.assertIsNone(recap.trend_weight_start_kg)
        self.assertEqual(recap.trend_weight_end_kg, 78.40)
        self.assertIsNone(recap.trend_weight_delta_kg)
        self.assertEqual(recap.tdee_start_kcal, 2400.0)
        self.assertEqual(recap.tdee_end_kcal, 2400.0)
        self.assertEqual(recap.tdee_delta_kcal, 0.0)

    def test_empty_week_returns_none_averages_and_all_missing(self) -> None:
        checkin_sunday_early = date(2026, 11, 29)
        recap = compute_weekly_recap_pure(
            checkin_date=checkin_sunday_early,
            daily_macros={},
            target_history=[],
            fallback_target_kcal=2100.0,
            fallback_target_protein_g=150.0,
            weight_by_date={},
            daily_tdee={},
            earliest_history_day=None,
        )

        self.assertEqual(recap.period_start, date(2026, 11, 22))
        self.assertEqual(recap.period_end, date(2026, 11, 28))
        self.assertEqual(recap.logged_days, 0)
        self.assertEqual(recap.days_on_target, 0)
        self.assertIsNone(recap.avg_kcal)
        self.assertIsNone(recap.avg_protein_g)
        self.assertIsNone(recap.avg_fat_g)
        self.assertIsNone(recap.avg_carbs_g)
        self.assertIsNone(recap.trend_weight_start_kg)
        self.assertIsNone(recap.trend_weight_end_kg)
        self.assertIsNone(recap.trend_weight_delta_kg)
        self.assertIsNone(recap.tdee_start_kcal)
        self.assertIsNone(recap.tdee_end_kcal)
        self.assertIsNone(recap.tdee_delta_kcal)
        self.assertEqual(
            [d.day_letter for d in recap.daily_status],
            ["D", "L", "M", "M", "J", "V", "S"],
        )
        self.assertTrue(all(d.status == "missing" for d in recap.daily_status))


if __name__ == "__main__":
    unittest.main()
