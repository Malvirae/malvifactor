import json
import sys
import unittest
from datetime import date, timedelta
from pathlib import Path
from typing import Any
from uuid import uuid4

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.services.checkin_coach_service import build_weekly_coach_narrative  # noqa: E402
from app.services.tdee_math import compute_weekly_recap_pure  # noqa: E402
from app.services.weekly_recap_snapshot import (  # noqa: E402
    CheckinNotFoundError,
    resolve_checkin_weekly_recap,
    weekly_recap_to_snapshot_dict,
)


def _build_sample_recap(anchor_date: date):
    period_start = anchor_date - timedelta(days=7)
    daily_macros = {
        period_start + timedelta(days=i): (2020.0 + i * 15.0, 158.0, 64.0, 206.0)
        for i in range(7)
    }
    recap = compute_weekly_recap_pure(
        checkin_date=anchor_date,
        daily_macros=daily_macros,
        target_history=[(date(2026, 11, 1), 2080.0, 155.0)],
        fallback_target_kcal=2080.0,
        fallback_target_protein_g=155.0,
        weight_by_date={
            period_start: 75.80,
            anchor_date: 75.42,
        },
        daily_tdee={
            period_start: 2410.0,
            anchor_date: 2435.0,
        },
        earliest_history_day=date(2026, 11, 1),
    )
    recap.coach_narrative = build_weekly_coach_narrative(
        recap,
        goal_type="lose",
        target_rate_kg_per_week=-0.4,
        algorithm_status="calibrated",
    )
    return recap


class PerCheckinWeeklyRecapTests(unittest.IsolatedAsyncioTestCase):
    async def test_returns_frozen_snapshot_verbatim_without_recomputing(self) -> None:
        user_id = uuid4()
        checkin_date = date(2026, 11, 30)
        original = _build_sample_recap(checkin_date)
        persisted_snapshot = json.loads(
            json.dumps(weekly_recap_to_snapshot_dict(original))
        )

        recompute_calls = 0
        persist_calls = 0

        async def _compute(_anchor: date):
            nonlocal recompute_calls
            recompute_calls += 1
            raise AssertionError("Must not recompute when a valid snapshot exists")

        async def _persist(_snapshot: dict[str, Any]) -> None:
            nonlocal persist_calls
            persist_calls += 1
            raise AssertionError("Must not overwrite an already valid snapshot")

        recap, source = await resolve_checkin_weekly_recap(
            checkin_exists=True,
            checkin_user_id=user_id,
            requesting_user_id=user_id,
            checkin_date=checkin_date,
            checkin_snapshot=persisted_snapshot,
            compute_for_anchor=_compute,
            persist_snapshot=_persist,
        )

        self.assertEqual(source, "snapshot")
        self.assertEqual(recompute_calls, 0)
        self.assertEqual(persist_calls, 0)
        self.assertEqual(recap.period_start, date(2026, 11, 23))
        self.assertEqual(recap.period_end, date(2026, 11, 29))
        self.assertEqual(recap.avg_kcal, original.avg_kcal)
        self.assertEqual(recap.trend_weight_delta_kg, original.trend_weight_delta_kg)
        self.assertEqual(recap.tdee_delta_kcal, original.tdee_delta_kcal)
        self.assertEqual(recap.coach_narrative, original.coach_narrative)

    async def test_historical_checkin_without_snapshot_computes_and_freezes_on_anchor(
        self,
    ) -> None:
        user_id = uuid4()
        historical_checkin_date = date(2026, 11, 30)
        seen_anchors: list[date] = []
        stored_snapshot: dict[str, Any] | None = None

        async def _compute(anchor: date):
            seen_anchors.append(anchor)
            return _build_sample_recap(anchor)

        async def _persist(snapshot: dict[str, Any]) -> None:
            nonlocal stored_snapshot
            stored_snapshot = json.loads(json.dumps(snapshot))

        recap, source = await resolve_checkin_weekly_recap(
            checkin_exists=True,
            checkin_user_id=user_id,
            requesting_user_id=user_id,
            checkin_date=historical_checkin_date,
            checkin_snapshot=None,
            compute_for_anchor=_compute,
            persist_snapshot=_persist,
        )

        self.assertEqual(source, "computed_and_frozen")
        self.assertEqual(seen_anchors, [date(2026, 11, 30)])
        self.assertEqual(recap.period_start, date(2026, 11, 23))
        self.assertEqual(recap.period_end, date(2026, 11, 29))
        self.assertIsNotNone(recap.coach_narrative)
        self.assertIsNotNone(stored_snapshot)
        self.assertEqual(stored_snapshot["period_start"], "2026-11-23")
        self.assertEqual(stored_snapshot["period_end"], "2026-11-29")
        self.assertIsInstance(stored_snapshot["coach_narrative"], dict)

        # Second read must now hit the frozen snapshot without recomputing
        async def _fail_if_recomputed(_anchor: date):
            raise AssertionError("Frozen snapshot should be reused on subsequent calls")

        async def _fail_if_repersisted(_snapshot: dict[str, Any]) -> None:
            raise AssertionError("Frozen snapshot should not be re-persisted")

        restored, second_source = await resolve_checkin_weekly_recap(
            checkin_exists=True,
            checkin_user_id=user_id,
            requesting_user_id=user_id,
            checkin_date=historical_checkin_date,
            checkin_snapshot=stored_snapshot,
            compute_for_anchor=_fail_if_recomputed,
            persist_snapshot=_fail_if_repersisted,
        )
        self.assertEqual(second_source, "snapshot")
        self.assertEqual(restored.period_start, recap.period_start)
        self.assertEqual(restored.period_end, recap.period_end)
        self.assertEqual(restored.coach_narrative, recap.coach_narrative)

    async def test_other_users_or_missing_checkin_raises_not_found_for_404(
        self,
    ) -> None:
        owner_id = uuid4()
        attacker_id = uuid4()
        compute_called = False
        persist_called = False

        async def _compute(_anchor: date):
            nonlocal compute_called
            compute_called = True
            return _build_sample_recap(_anchor)

        async def _persist(_snapshot: dict[str, Any]) -> None:
            nonlocal persist_called
            persist_called = True

        # Cross-user access -> 404 (CheckinNotFoundError)
        with self.assertRaises(CheckinNotFoundError):
            await resolve_checkin_weekly_recap(
                checkin_exists=True,
                checkin_user_id=owner_id,
                requesting_user_id=attacker_id,
                checkin_date=date(2026, 11, 30),
                checkin_snapshot=None,
                compute_for_anchor=_compute,
                persist_snapshot=_persist,
            )

        # Non-existent check-in -> 404 (CheckinNotFoundError)
        with self.assertRaises(CheckinNotFoundError):
            await resolve_checkin_weekly_recap(
                checkin_exists=False,
                checkin_user_id=None,
                requesting_user_id=owner_id,
                checkin_date=None,
                checkin_snapshot=None,
                compute_for_anchor=_compute,
                persist_snapshot=_persist,
            )

        self.assertFalse(compute_called)
        self.assertFalse(persist_called)

    def test_checkins_router_wires_route_ownership_404_and_desc_ordering(self) -> None:
        src = (BACKEND_DIR / "app" / "api" / "v1" / "checkins.py").read_text(
            encoding="utf-8"
        )
        self.assertIn('@router.get("/{checkin_id}/weekly-recap"', src)
        self.assertIn("WeeklyCheckin.id == checkin_id", src)
        self.assertIn("WeeklyCheckin.user_id == current_user.id", src)
        self.assertIn("status.HTTP_404_NOT_FOUND", src)
        self.assertIn("checkin.weekly_recap_snapshot = snapshot_dict", src)
        self.assertIn(
            ".order_by(desc(WeeklyCheckin.checkin_date), desc(WeeklyCheckin.created_at))",
            src,
        )


if __name__ == "__main__":
    unittest.main()
