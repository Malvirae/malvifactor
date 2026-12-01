import json
import sys
import unittest
from datetime import date, timedelta
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.services.barcode_utils import build_barcode_lookup_candidates  # noqa: E402
from app.services.checkin_coach_service import build_weekly_coach_narrative  # noqa: E402
from app.services.tdee_math import (  # noqa: E402
    compute_weekly_recap_pure,
    simulate_daily_tdee_series_pure,
)
from app.services.weekly_recap_snapshot import (  # noqa: E402
    resolve_frozen_weekly_recap,
    resolve_weekly_recap_anchor_date,
    snapshot_dict_to_weekly_recap,
    weekly_recap_to_snapshot_dict,
)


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


class FrozenWeeklyRecapTests(unittest.TestCase):
    def _build_anchored_recap(
        self,
        *,
        anchor_date: date,
        all_daily_macros: dict[date, tuple[float, float, float, float]],
        all_weights: dict[date, float],
        target_history: list[tuple[date, float, float]],
        base_tdee: float = 2400.0,
    ):
        """Simulate the backend GET /weekly-recap anchored recomputation strictly bounded at anchor_date."""
        period_end = anchor_date - timedelta(days=1)
        period_start = period_end - timedelta(days=6)

        bounded_intake_rows = [
            (d, macros[0])
            for d, macros in all_daily_macros.items()
            if d <= period_end
        ]
        bounded_weights = {
            d: w for d, w in all_weights.items() if d <= anchor_date
        }
        bounded_targets = [
            row for row in target_history if row[0] <= period_end
        ]
        series = simulate_daily_tdee_series_pure(
            base_tdee=base_tdee,
            all_intake_rows=bounded_intake_rows,
            weight_by_date=bounded_weights,
            ref_date=anchor_date,
            start_date=period_start,
        )
        recap = compute_weekly_recap_pure(
            checkin_date=anchor_date,
            daily_macros={
                d: m
                for d, m in all_daily_macros.items()
                if period_start <= d <= period_end
            },
            target_history=bounded_targets,
            fallback_target_kcal=2100.0,
            fallback_target_protein_g=160.0,
            weight_by_date=bounded_weights,
            daily_tdee=series.daily_tdee,
            earliest_history_day=series.earliest_history_day,
        )
        recap.coach_narrative = build_weekly_coach_narrative(
            recap,
            goal_type="lose",
            target_rate_kg_per_week=-0.35,
            algorithm_status=series.algorithm_status,
        )
        return recap

    def test_weekly_recap_stays_frozen_on_monday_checkin_at_j1_j3_j6_without_snapshot(
        self,
    ) -> None:
        # Legacy check-in validated on Monday 2026-11-30 (no snapshot yet).
        checkin_monday = date(2026, 11, 30)

        # Full week 2026-11-23 .. 2026-11-29 + prior baseline days for TDEE calibration
        base_macros: dict[date, tuple[float, float, float, float]] = {}
        for offset in range(14):
            d = date(2026, 11, 16) + timedelta(days=offset)
            base_macros[d] = (2050.0 + (offset % 3) * 40.0, 162.0, 62.0, 210.0)

        base_weights: dict[date, float] = {
            date(2026, 11, 16) + timedelta(days=offset): round(80.80 - offset * 0.04, 3)
            for offset in range(15)  # includes Monday 2026-11-30 morning weigh-in
        }
        target_history = [
            (date(2026, 11, 1), 2100.0, 160.0),
            # New target saved when Monday 30/11 check-in was accepted:
            (date(2026, 11, 30), 2250.0, 165.0),
        ]

        # Baseline computed on check-in day Monday 30/11
        monday_recap = self._build_anchored_recap(
            anchor_date=checkin_monday,
            all_daily_macros=base_macros,
            all_weights=base_weights,
            target_history=target_history,
        )

        # Simulate subsequent days J+1 (Tue 01/12), J+3 (Thu 03/12), J+6 (Sun 06/12)
        # with drastically different new food logs and weigh-ins added AFTER 30/11.
        mutated_macros = dict(base_macros)
        mutated_weights = dict(base_weights)
        for delta_days in (1, 3, 6):
            query_day = checkin_monday + timedelta(days=delta_days)
            # Add noisy post-check-in logs & weigh-ins up through query_day
            for k in range(delta_days + 1):
                post_day = checkin_monday + timedelta(days=k)
                mutated_macros[post_day] = (3600.0, 90.0, 150.0, 460.0)
                if k >= 1:
                    mutated_weights[post_day] = 84.50 + k * 0.4

            recap, source = resolve_frozen_weekly_recap(
                today=query_day,
                last_checkin_date=checkin_monday,
                last_checkin_snapshot=None,
                compute_for_anchor=lambda anchor: self._build_anchored_recap(
                    anchor_date=anchor,
                    all_daily_macros=mutated_macros,
                    all_weights=mutated_weights,
                    target_history=target_history,
                ),
            )

            self.assertEqual(source, "anchored_recompute")
            # Strictly frozen on 23/11 -> 29/11 (L -> D), NEVER sliding to 24/11 -> 30/11
            self.assertEqual(recap.period_start, date(2026, 11, 23))
            self.assertEqual(recap.period_end, date(2026, 11, 29))
            self.assertEqual(
                [d.day_letter for d in recap.daily_status],
                ["L", "M", "M", "J", "V", "S", "D"],
            )
            # Identical figures & coach narrative as on Monday 30/11
            self.assertEqual(recap.logged_days, monday_recap.logged_days)
            self.assertEqual(recap.days_on_target, monday_recap.days_on_target)
            self.assertEqual(recap.avg_kcal, monday_recap.avg_kcal)
            self.assertEqual(recap.avg_protein_g, monday_recap.avg_protein_g)
            self.assertEqual(recap.avg_fat_g, monday_recap.avg_fat_g)
            self.assertEqual(recap.avg_carbs_g, monday_recap.avg_carbs_g)
            self.assertEqual(
                recap.trend_weight_start_kg, monday_recap.trend_weight_start_kg
            )
            self.assertEqual(
                recap.trend_weight_end_kg, monday_recap.trend_weight_end_kg
            )
            self.assertEqual(
                recap.trend_weight_delta_kg, monday_recap.trend_weight_delta_kg
            )
            self.assertEqual(recap.tdee_start_kcal, monday_recap.tdee_start_kcal)
            self.assertEqual(recap.tdee_end_kcal, monday_recap.tdee_end_kcal)
            self.assertEqual(recap.tdee_delta_kcal, monday_recap.tdee_delta_kcal)
            self.assertEqual(
                recap.coach_narrative, monday_recap.coach_narrative
            )

    def test_persisted_snapshot_round_trips_and_is_returned_verbatim(self) -> None:
        checkin_monday = date(2026, 11, 30)
        original = compute_weekly_recap_pure(
            checkin_date=checkin_monday,
            daily_macros={
                date(2026, 11, 23): (2000.0, 155.0, 62.0, 205.0),
                date(2026, 11, 24): (2080.0, 160.0, 66.0, 212.0),
                date(2026, 11, 25): (1990.0, 158.0, 60.0, 204.0),
                date(2026, 11, 26): (2150.0, 164.0, 68.0, 220.0),
                date(2026, 11, 27): (2040.0, 156.0, 64.0, 210.0),
                date(2026, 11, 28): (2110.0, 162.0, 67.0, 214.0),
                date(2026, 11, 29): (2020.0, 159.0, 61.0, 209.0),
            },
            target_history=[(date(2026, 11, 1), 2050.0, 155.0)],
            fallback_target_kcal=2050.0,
            fallback_target_protein_g=155.0,
            weight_by_date={
                date(2026, 11, 23): 76.40,
                date(2026, 11, 30): 76.05,
            },
            daily_tdee={
                date(2026, 11, 23): 2380.0,
                date(2026, 11, 30): 2405.0,
            },
            earliest_history_day=date(2026, 11, 1),
        )
        original.coach_narrative = build_weekly_coach_narrative(
            original,
            goal_type="lose",
            algorithm_status="calibrated",
        )

        # Simulate JSONB persistence round-trip
        persisted_json = json.loads(json.dumps(weekly_recap_to_snapshot_dict(original)))

        recompute_called = False

        def fail_if_recomputed(_anchor: date):
            nonlocal recompute_called
            recompute_called = True
            raise AssertionError("Should return persisted snapshot without recomputing")

        for delta_days in (1, 3, 6):
            restored, source = resolve_frozen_weekly_recap(
                today=checkin_monday + timedelta(days=delta_days),
                last_checkin_date=checkin_monday,
                last_checkin_snapshot=persisted_json,
                compute_for_anchor=fail_if_recomputed,
            )
            self.assertEqual(source, "snapshot")
            self.assertFalse(recompute_called)
            self.assertEqual(restored.period_start, date(2026, 11, 23))
            self.assertEqual(restored.period_end, date(2026, 11, 29))
            self.assertEqual(restored.logged_days, original.logged_days)
            self.assertEqual(restored.days_on_target, original.days_on_target)
            self.assertEqual(restored.avg_kcal, original.avg_kcal)
            self.assertEqual(restored.avg_protein_g, original.avg_protein_g)
            self.assertEqual(
                restored.trend_weight_delta_kg, original.trend_weight_delta_kg
            )
            self.assertEqual(restored.tdee_delta_kcal, original.tdee_delta_kcal)
            self.assertEqual(restored.daily_status, original.daily_status)
            self.assertEqual(restored.coach_narrative, original.coach_narrative)

    def test_no_checkin_yet_anchors_on_current_week_monday_not_sliding_window(
        self,
    ) -> None:
        # All days from Mon 30/11 through Sun 06/12 anchor strictly on Mon 30/11 (week 23/11 -> 29/11)
        for day_offset in range(7):
            today = date(2026, 11, 30) + timedelta(days=day_offset)
            anchor = resolve_weekly_recap_anchor_date(
                today=today,
                last_checkin_date=None,
            )
            self.assertEqual(anchor, date(2026, 11, 30))

        # Next Monday 07/12 advances cleanly to 07/12 (completed calendar week 30/11 -> 06/12)
        self.assertEqual(
            resolve_weekly_recap_anchor_date(
                today=date(2026, 12, 7),
                last_checkin_date=None,
            ),
            date(2026, 12, 7),
        )

    def test_malformed_snapshot_falls_back_safely_to_checkin_anchor(self) -> None:
        self.assertIsNone(snapshot_dict_to_weekly_recap({"broken": True}))
        self.assertIsNone(snapshot_dict_to_weekly_recap("not-a-dict"))

        seen_anchors: list[date] = []

        def fake_compute(anchor: date):
            seen_anchors.append(anchor)
            return compute_weekly_recap_pure(
                checkin_date=anchor,
                daily_macros={},
                target_history=[],
                fallback_target_kcal=2000.0,
                fallback_target_protein_g=150.0,
                weight_by_date={},
                daily_tdee={},
            )

        recap, source = resolve_frozen_weekly_recap(
            today=date(2026, 12, 4),
            last_checkin_date=date(2026, 11, 30),
            last_checkin_snapshot={"corrupted": True},
            compute_for_anchor=fake_compute,
        )
        self.assertEqual(source, "anchored_recompute")
        self.assertEqual(seen_anchors, [date(2026, 11, 30)])
        self.assertEqual(recap.period_start, date(2026, 11, 23))
        self.assertEqual(recap.period_end, date(2026, 11, 29))


if __name__ == "__main__":
    unittest.main()
