"""Frozen weekly check-in recap anchoring and JSON snapshot helpers.

Kept strictly independent of SQLAlchemy/FastAPI so every rule can be unit-tested
directly with the Python standard library.
"""

from collections.abc import Awaitable
from datetime import date, timedelta
from typing import Any, Callable, Literal, cast

from app.services.checkin_coach_service import CoachHighlight, CoachNarrative
from app.services.tdee_math import (
    WeeklyRecapDayResult,
    WeeklyRecapDayStatus,
    WeeklyRecapResult,
)

_VALID_DAY_STATUSES: frozenset[str] = frozenset(
    {"on_target", "over", "under", "missing"}
)


def resolve_weekly_recap_anchor_date(
    *,
    today: date,
    last_checkin_date: date | None,
) -> date:
    """Resolve the strict anchor date for `GET /api/v1/checkins/weekly-recap`.

    Never uses a sliding `[today - 7d, today - 1d]` window:
    - If the user has an accepted weekly check-in, strictly anchor on that
      check-in's local (`Europe/Paris`) date so the recap covers
      `[last_checkin_date - 7d, last_checkin_date - 1d]`.
    - Otherwise (no accepted check-in yet), anchor on the Monday of the current
      week in `Europe/Paris` so the recap stays frozen on the last completed
      calendar week (`L -> D`).
    """
    if last_checkin_date is not None:
        return last_checkin_date
    return today - timedelta(days=today.weekday())


def weekly_recap_to_snapshot_dict(recap: WeeklyRecapResult) -> dict[str, Any]:
    """Serialize a WeeklyRecapResult (with coach_narrative) to a JSONB-ready dict."""
    narrative_dict: dict[str, Any] | None = None
    if recap.coach_narrative is not None:
        narrative = recap.coach_narrative
        narrative_dict = {
            "headline": str(narrative.headline),
            "summary": str(narrative.summary),
            "tdee_explanation": str(narrative.tdee_explanation),
            "highlights": [
                {"emoji": str(h.emoji), "text": str(h.text)}
                for h in narrative.highlights
            ],
        }

    return {
        "period_start": recap.period_start.isoformat(),
        "period_end": recap.period_end.isoformat(),
        "logged_days": int(recap.logged_days),
        "days_on_target": int(recap.days_on_target),
        "avg_kcal": recap.avg_kcal,
        "avg_protein_g": recap.avg_protein_g,
        "avg_fat_g": recap.avg_fat_g,
        "avg_carbs_g": recap.avg_carbs_g,
        "target_kcal": recap.target_kcal,
        "target_protein_g": recap.target_protein_g,
        "trend_weight_start_kg": recap.trend_weight_start_kg,
        "trend_weight_end_kg": recap.trend_weight_end_kg,
        "trend_weight_delta_kg": recap.trend_weight_delta_kg,
        "tdee_start_kcal": recap.tdee_start_kcal,
        "tdee_end_kcal": recap.tdee_end_kcal,
        "tdee_delta_kcal": recap.tdee_delta_kcal,
        "daily_status": [
            {
                "date": day.date.isoformat(),
                "day_letter": str(day.day_letter),
                "kcal": float(day.kcal),
                "target_kcal": day.target_kcal,
                "status": str(day.status),
            }
            for day in recap.daily_status
        ],
        "coach_narrative": narrative_dict,
    }


def _opt_float(value: Any) -> float | None:
    if value is None:
        return None
    return float(value)


def snapshot_dict_to_weekly_recap(snapshot: Any) -> WeeklyRecapResult | None:
    """Restore a WeeklyRecapResult from a persisted JSONB snapshot, or None if invalid."""
    if not isinstance(snapshot, dict):
        return None
    try:
        period_start = date.fromisoformat(str(snapshot["period_start"]))
        period_end = date.fromisoformat(str(snapshot["period_end"]))
        raw_days = snapshot.get("daily_status")
        if not isinstance(raw_days, list) or len(raw_days) == 0:
            return None

        daily_status: list[WeeklyRecapDayResult] = []
        for item in raw_days:
            if not isinstance(item, dict):
                return None
            raw_status = str(item["status"])
            if raw_status not in _VALID_DAY_STATUSES:
                return None
            daily_status.append(
                WeeklyRecapDayResult(
                    date=date.fromisoformat(str(item["date"])),
                    day_letter=str(item["day_letter"]),
                    kcal=float(item["kcal"]),
                    target_kcal=_opt_float(item.get("target_kcal")),
                    status=cast(WeeklyRecapDayStatus, raw_status),
                )
            )

        coach_narrative: CoachNarrative | None = None
        raw_narrative = snapshot.get("coach_narrative")
        if isinstance(raw_narrative, dict):
            raw_highlights = raw_narrative.get("highlights")
            highlights: list[CoachHighlight] = []
            if isinstance(raw_highlights, list):
                for h in raw_highlights:
                    if isinstance(h, dict):
                        highlights.append(
                            CoachHighlight(
                                emoji=str(h.get("emoji", "")),
                                text=str(h.get("text", "")),
                            )
                        )
            coach_narrative = CoachNarrative(
                headline=str(raw_narrative["headline"]),
                summary=str(raw_narrative["summary"]),
                tdee_explanation=str(raw_narrative["tdee_explanation"]),
                highlights=highlights,
            )

        return WeeklyRecapResult(
            period_start=period_start,
            period_end=period_end,
            logged_days=int(snapshot["logged_days"]),
            days_on_target=int(snapshot["days_on_target"]),
            avg_kcal=_opt_float(snapshot.get("avg_kcal")),
            avg_protein_g=_opt_float(snapshot.get("avg_protein_g")),
            avg_fat_g=_opt_float(snapshot.get("avg_fat_g")),
            avg_carbs_g=_opt_float(snapshot.get("avg_carbs_g")),
            target_kcal=_opt_float(snapshot.get("target_kcal")),
            target_protein_g=_opt_float(snapshot.get("target_protein_g")),
            trend_weight_start_kg=_opt_float(snapshot.get("trend_weight_start_kg")),
            trend_weight_end_kg=_opt_float(snapshot.get("trend_weight_end_kg")),
            trend_weight_delta_kg=_opt_float(snapshot.get("trend_weight_delta_kg")),
            tdee_start_kcal=_opt_float(snapshot.get("tdee_start_kcal")),
            tdee_end_kcal=_opt_float(snapshot.get("tdee_end_kcal")),
            tdee_delta_kcal=_opt_float(snapshot.get("tdee_delta_kcal")),
            daily_status=daily_status,
            coach_narrative=coach_narrative,
        )
    except (KeyError, TypeError, ValueError):
        return None


def resolve_frozen_weekly_recap(
    *,
    today: date,
    last_checkin_date: date | None,
    last_checkin_snapshot: Any | None,
    compute_for_anchor: Callable[[date], WeeklyRecapResult],
) -> tuple[WeeklyRecapResult, Literal["snapshot", "anchored_recompute"]]:
    """Return the frozen weekly recap from snapshot if present, else recompute strictly at anchor."""
    if last_checkin_date is not None and last_checkin_snapshot is not None:
        restored = snapshot_dict_to_weekly_recap(last_checkin_snapshot)
        if restored is not None:
            return restored, "snapshot"

    anchor_date = resolve_weekly_recap_anchor_date(
        today=today,
        last_checkin_date=last_checkin_date,
    )
    return compute_for_anchor(anchor_date), "anchored_recompute"


class CheckinNotFoundError(LookupError):
    """Raised when a check-in does not exist or does not belong to the requesting user."""


async def resolve_checkin_weekly_recap(
    *,
    checkin_exists: bool,
    checkin_user_id: Any | None,
    requesting_user_id: Any,
    checkin_date: date | None,
    checkin_snapshot: Any | None,
    compute_for_anchor: Callable[[date], Awaitable[WeeklyRecapResult]],
    persist_snapshot: Callable[[dict[str, Any]], Awaitable[None]],
) -> tuple[WeeklyRecapResult, Literal["snapshot", "computed_and_frozen"]]:
    """Resolve the weekly recap for one specific check-in with ownership check and lazy freeze.

    - Raises `CheckinNotFoundError` if the check-in is missing or owned by another user.
    - Returns the persisted snapshot verbatim if present and valid (zero recomputation).
    - Otherwise computes the full recap strictly anchored on `checkin_date`, persists it
      via `persist_snapshot` to freeze it permanently, and returns it.
    """
    if (
        not checkin_exists
        or checkin_user_id is None
        or checkin_date is None
        or str(checkin_user_id) != str(requesting_user_id)
    ):
        raise CheckinNotFoundError("Check-in introuvable.")

    if checkin_snapshot is not None:
        restored = snapshot_dict_to_weekly_recap(checkin_snapshot)
        if restored is not None:
            return restored, "snapshot"

    recap = await compute_for_anchor(checkin_date)
    snapshot_dict = weekly_recap_to_snapshot_dict(recap)
    await persist_snapshot(snapshot_dict)
    return recap, "computed_and_frozen"
