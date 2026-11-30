import sys
import unittest
from datetime import date, timedelta
from pathlib import Path
from uuid import uuid4

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.services.barcode_utils import (  # noqa: E402
    ERR_DUPLICATE_HOUSEHOLD_BARCODE,
    ERR_INVALID_BARCODE,
    ensure_no_household_barcode_collision,
    normalize_custom_barcode,
)
from app.services.checkin_coach_service import (  # noqa: E402
    build_weekly_coach_narrative,
)
from app.services.tdee_math import (  # noqa: E402
    WeeklyRecapDayResult,
    WeeklyRecapResult,
)


def _make_recap(
    *,
    logged_days: int = 7,
    days_on_target: int = 6,
    avg_kcal: float | None = 2140.0,
    avg_protein_g: float | None = 146.0,
    target_kcal: float | None = 2150.0,
    target_protein_g: float | None = 150.0,
    trend_start: float | None = 72.18,
    trend_end: float | None = 72.10,
    trend_delta: float | None = -0.08,
    tdee_start: float | None = 2150.0,
    tdee_end: float | None = 2165.0,
    tdee_delta: float | None = 15.0,
) -> WeeklyRecapResult:
    start = date(2026, 11, 23)
    end = date(2026, 11, 29)
    letters = ("L", "M", "M", "J", "V", "S", "D")
    daily = [
        WeeklyRecapDayResult(
            date=start + timedelta(days=i),
            day_letter=letters[i],
            kcal=(avg_kcal or 0.0) if i < logged_days else 0.0,
            target_kcal=target_kcal,
            status=(
                "on_target"
                if i < days_on_target
                else ("under" if i < logged_days else "missing")
            ),
        )
        for i in range(7)
    ]
    return WeeklyRecapResult(
        period_start=start,
        period_end=end,
        logged_days=logged_days,
        days_on_target=days_on_target,
        avg_kcal=avg_kcal,
        avg_protein_g=avg_protein_g,
        avg_fat_g=68.0 if logged_days > 0 else None,
        avg_carbs_g=225.0 if logged_days > 0 else None,
        target_kcal=target_kcal,
        target_protein_g=target_protein_g,
        trend_weight_start_kg=trend_start,
        trend_weight_end_kg=trend_end,
        trend_weight_delta_kg=trend_delta,
        tdee_start_kcal=tdee_start,
        tdee_end_kcal=tdee_end,
        tdee_delta_kcal=tdee_delta,
        daily_status=daily,
    )


class CustomFoodBarcodeEditTests(unittest.TestCase):
    def test_valid_update_and_clear_to_none(self) -> None:
        self.assertEqual(
            normalize_custom_barcode(" 3017 6204 22003 "),
            "3017620422003",
        )
        self.assertEqual(
            normalize_custom_barcode("ABC123456789"),
            "ABC123456789",
        )
        self.assertIsNone(normalize_custom_barcode(""))
        self.assertIsNone(normalize_custom_barcode("   "))
        self.assertIsNone(normalize_custom_barcode(None))

    def test_invalid_characters_or_excessive_length_rejected(self) -> None:
        with self.assertRaisesRegex(ValueError, "32 caractères maximum"):
            normalize_custom_barcode("1" * 33)
        with self.assertRaises(ValueError) as ctx:
            normalize_custom_barcode("3017-6204!")
        self.assertEqual(str(ctx.exception), ERR_INVALID_BARCODE)
        with self.assertRaises(ValueError):
            normalize_custom_barcode("ééé12345")

    def test_duplicate_in_same_household_raises_conflict_but_other_household_allowed(self) -> None:
        food_a = uuid4()
        food_b = uuid4()
        food_other_household = uuid4()
        user_1 = uuid4()
        user_2 = uuid4()

        existing = [
            (food_a, 1, user_1, "3017620422003"),
            (food_b, 1, user_1, "96385074"),
            (food_other_household, 2, user_2, "3017620422003"),
        ]

        # Re-saving food_a with its own barcode must NOT collide
        ensure_no_household_barcode_collision(
            "3017620422003",
            current_food_id=food_a,
            household_id=1,
            user_id=user_1,
            existing_custom_foods=existing,
        )

        # Updating food_b in household 1 to food_a's barcode -> collision (409)
        with self.assertRaises(ValueError) as ctx:
            ensure_no_household_barcode_collision(
                "3017620422003",
                current_food_id=food_b,
                household_id=1,
                user_id=user_1,
                existing_custom_foods=existing,
            )
        self.assertEqual(str(ctx.exception), ERR_DUPLICATE_HOUSEHOLD_BARCODE)

        # Setting same barcode in a DIFFERENT household (household 3) -> allowed!
        ensure_no_household_barcode_collision(
            "3017620422003",
            current_food_id=uuid4(),
            household_id=3,
            user_id=uuid4(),
            existing_custom_foods=existing,
        )

        # Clearing barcode to None never collides
        ensure_no_household_barcode_collision(
            None,
            current_food_id=food_b,
            household_id=1,
            user_id=user_1,
            existing_custom_foods=existing,
        )


class CheckinCoachNarrativeTests(unittest.TestCase):
    def test_perfect_7_of_7_maintain_week_with_slight_tdee_increase(self) -> None:
        recap = _make_recap(
            logged_days=7,
            days_on_target=6,
            avg_kcal=2140.0,
            avg_protein_g=146.0,
            target_protein_g=150.0,
            trend_start=72.18,
            trend_end=72.10,
            trend_delta=-0.08,
            tdee_start=2150.0,
            tdee_end=2165.0,
            tdee_delta=15.0,
        )
        narrative = build_weekly_coach_narrative(
            recap,
            goal_type="maintain",
            algorithm_status="calibrated",
        )

        self.assertTrue(narrative.headline)
        self.assertIn("2 140 kcal", narrative.summary)
        self.assertIn("146 g", narrative.summary)
        self.assertIn("72,1 kg", narrative.summary)
        self.assertIn("+15 kcal", narrative.tdee_explanation)
        self.assertGreaterEqual(len(narrative.highlights), 3)
        self.assertTrue(any("7/7" in h.text for h in narrative.highlights))
        self.assertTrue(any(h.emoji == "🥩" and "tenu" in h.text for h in narrative.highlights))
        self.assertTrue(any(h.emoji == "⚖️" and "stable" in h.text for h in narrative.highlights))

    def test_tdee_drop_on_lose_goal_gives_reassuring_explanation(self) -> None:
        recap = _make_recap(
            logged_days=6,
            days_on_target=5,
            avg_kcal=1850.0,
            avg_protein_g=120.0,
            target_kcal=1900.0,
            target_protein_g=160.0,
            trend_start=82.50,
            trend_end=82.10,
            trend_delta=-0.40,
            tdee_start=2450.0,
            tdee_end=2410.0,
            tdee_delta=-40.0,
        )
        narrative = build_weekly_coach_narrative(
            recap,
            goal_type="lose",
            algorithm_status="calibrated",
        )

        self.assertIn("-40 kcal", narrative.tdee_explanation)
        self.assertIn("rétention d'eau", narrative.tdee_explanation)
        # Low protein (< 90% of 160 = 144) triggers gentle nudge
        self.assertIn("protéines", narrative.summary.lower())
        self.assertTrue(any(h.emoji == "🥩" and "booster" in h.text for h in narrative.highlights))

    def test_partial_week_and_paused_algorithm_handled_without_guilt(self) -> None:
        recap = _make_recap(
            logged_days=2,
            days_on_target=1,
            avg_kcal=2010.0,
            avg_protein_g=135.0,
            target_kcal=2100.0,
            target_protein_g=140.0,
            trend_start=None,
            trend_end=75.0,
            trend_delta=None,
            tdee_start=None,
            tdee_end=2300.0,
            tdee_delta=None,
        )
        narrative = build_weekly_coach_narrative(
            recap,
            goal_type="gain",
            algorithm_status="paused",
        )

        self.assertTrue(narrative.headline)
        self.assertIn("2 jours", narrative.summary)
        self.assertIn("2 300 kcal", narrative.tdee_explanation)
        self.assertTrue(any("2/7" in h.text for h in narrative.highlights))

    def test_empty_week_returns_valid_friendly_copy(self) -> None:
        recap = _make_recap(
            logged_days=0,
            days_on_target=0,
            avg_kcal=None,
            avg_protein_g=None,
            target_kcal=2000.0,
            target_protein_g=150.0,
            trend_start=None,
            trend_end=None,
            trend_delta=None,
            tdee_start=None,
            tdee_end=None,
            tdee_delta=None,
        )
        narrative = build_weekly_coach_narrative(
            recap,
            goal_type="maintain",
            algorithm_status="paused",
        )

        self.assertTrue(narrative.headline)
        self.assertTrue(narrative.summary)
        self.assertTrue(narrative.tdee_explanation)
        self.assertGreaterEqual(len(narrative.highlights), 1)


if __name__ == "__main__":
    unittest.main()
