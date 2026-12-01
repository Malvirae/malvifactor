from datetime import date, timedelta
from typing import Any
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import desc, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_current_user
from app.api.v1.profile import _get_or_create_profile
from app.core.database import get_db
from app.core.timezone import (
    local_today,
    to_local_date,
)
from app.models.tracking import FoodLog, TargetHistory, WeeklyCheckin, WeightLog
from app.models.user import User
from app.schemas.checkins import (
    AnalyticsPoint,
    AnalyticsResponse,
    CheckinPreviewResponse,
    CoachHighlightSchema,
    CoachNarrativeSchema,
    WeeklyCheckinResponse,
    WeeklyRecapDay,
    WeeklyRecapResponse,
)
from app.services.tdee_engine import (
    WeeklyRecapResult,
    compute_adaptive_checkin,
    compute_daily_tdee_series,
    compute_weekly_recap,
    get_target_history_rows,
    get_user_weight_trend_series,
    is_real_weekly_checkin_clause,
    upsert_target_history,
)
from app.services.weekly_recap_snapshot import (
    CheckinNotFoundError,
    resolve_checkin_weekly_recap,
    resolve_weekly_recap_anchor_date,
    snapshot_dict_to_weekly_recap,
    weekly_recap_to_snapshot_dict,
)

router = APIRouter(prefix="/checkins", tags=["checkins"])


def _serialize_weekly_recap(recap: WeeklyRecapResult) -> WeeklyRecapResponse:
    narrative_payload: CoachNarrativeSchema | None = None
    if recap.coach_narrative is not None:
        n = recap.coach_narrative
        narrative_payload = CoachNarrativeSchema(
            headline=n.headline,
            summary=n.summary,
            tdee_explanation=n.tdee_explanation,
            highlights=[
                CoachHighlightSchema(emoji=h.emoji, text=h.text)
                for h in n.highlights
            ],
        )

    return WeeklyRecapResponse(
        period_start=recap.period_start,
        period_end=recap.period_end,
        logged_days=recap.logged_days,
        days_on_target=recap.days_on_target,
        avg_kcal=recap.avg_kcal,
        avg_protein_g=recap.avg_protein_g,
        avg_fat_g=recap.avg_fat_g,
        avg_carbs_g=recap.avg_carbs_g,
        target_kcal=recap.target_kcal,
        target_protein_g=recap.target_protein_g,
        trend_weight_start_kg=recap.trend_weight_start_kg,
        trend_weight_end_kg=recap.trend_weight_end_kg,
        trend_weight_delta_kg=recap.trend_weight_delta_kg,
        tdee_start_kcal=recap.tdee_start_kcal,
        tdee_end_kcal=recap.tdee_end_kcal,
        tdee_delta_kcal=recap.tdee_delta_kcal,
        daily_status=[
            WeeklyRecapDay(
                date=day.date,
                day_letter=day.day_letter,
                kcal=day.kcal,
                target_kcal=day.target_kcal,
                status=day.status,
            )
            for day in recap.daily_status
        ],
        coach_narrative=narrative_payload,
    )


@router.get("/weekly-recap", response_model=WeeklyRecapResponse)
async def get_weekly_recap(
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> WeeklyRecapResponse:
    """Return the weekly recap strictly frozen on the latest accepted check-in.

    1. Loads the latest accepted weekly check-in for the user.
    2. If it stores a persisted `weekly_recap_snapshot`, returns that frozen
       snapshot directly (zero drift).
    3. Otherwise (legacy check-in before snapshot persistence), recomputes the
       7-day recap strictly anchored on that check-in's local `Europe/Paris`
       date (`[anchor - 7d, anchor - 1d]`) with both TDEE and weight-trend
       series bounded to `anchor`.
    4. If the user has no accepted check-in yet, anchors on the Monday of the
       current week in `Europe/Paris` (last completed `L -> D` calendar week)
       rather than a daily sliding window.
    """
    last_checkin_res = await db.execute(
        select(WeeklyCheckin)
        .where(
            WeeklyCheckin.user_id == current_user.id,
            WeeklyCheckin.accepted.is_(True),
            is_real_weekly_checkin_clause(),
        )
        .order_by(desc(WeeklyCheckin.checkin_date), desc(WeeklyCheckin.created_at))
        .limit(1)
    )
    last_checkin = last_checkin_res.scalar_one_or_none()

    if last_checkin is not None and last_checkin.weekly_recap_snapshot is not None:
        restored = snapshot_dict_to_weekly_recap(last_checkin.weekly_recap_snapshot)
        if restored is not None:
            return _serialize_weekly_recap(restored)

    profile = await _get_or_create_profile(db, current_user)
    anchor_date = resolve_weekly_recap_anchor_date(
        today=local_today(),
        last_checkin_date=(
            last_checkin.checkin_date if last_checkin is not None else None
        ),
    )
    recap_start = anchor_date - timedelta(days=7)
    series = await compute_daily_tdee_series(
        db,
        profile,
        start_date=recap_start,
        end_date=anchor_date,
    )
    recap = await compute_weekly_recap(
        db,
        profile,
        checkin_date=anchor_date,
        series=series,
    )
    if last_checkin is not None:
        last_checkin.weekly_recap_snapshot = weekly_recap_to_snapshot_dict(recap)
        await db.commit()
    return _serialize_weekly_recap(recap)


@router.get("/{checkin_id}/weekly-recap", response_model=WeeklyRecapResponse)
async def get_checkin_weekly_recap(
    checkin_id: UUID,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> WeeklyRecapResponse:
    """Return the weekly recap for one specific check-in, lazily freezing legacy rows.

    - Checks that the check-in exists and belongs to `current_user` (else 404).
    - If `checkin.weekly_recap_snapshot` is already persisted and valid, returns it verbatim.
    - Otherwise (legacy check-in before snapshot persistence), computes the full recap
      (including `coach_narrative`) strictly anchored on `checkin.checkin_date`
      (`[anchor_date - 7d, anchor_date - 1d]`, with TDEE and weight-trend series bounded
      to `anchor_date`), saves it to `checkin.weekly_recap_snapshot` to freeze it
      permanently, and returns it.
    """
    res = await db.execute(
        select(WeeklyCheckin).where(
            WeeklyCheckin.id == checkin_id,
            WeeklyCheckin.user_id == current_user.id,
        )
    )
    checkin = res.scalar_one_or_none()

    async def _compute_for_anchor(anchor_date: date) -> WeeklyRecapResult:
        profile = await _get_or_create_profile(db, current_user)
        recap_start = anchor_date - timedelta(days=7)
        series = await compute_daily_tdee_series(
            db,
            profile,
            start_date=recap_start,
            end_date=anchor_date,
        )
        return await compute_weekly_recap(
            db,
            profile,
            checkin_date=anchor_date,
            series=series,
        )

    async def _persist_snapshot(snapshot_dict: dict[str, Any]) -> None:
        if checkin is not None:
            checkin.weekly_recap_snapshot = snapshot_dict
            await db.commit()

    try:
        recap, _ = await resolve_checkin_weekly_recap(
            checkin_exists=checkin is not None,
            checkin_user_id=checkin.user_id if checkin is not None else None,
            requesting_user_id=current_user.id,
            checkin_date=checkin.checkin_date if checkin is not None else None,
            checkin_snapshot=(
                checkin.weekly_recap_snapshot if checkin is not None else None
            ),
            compute_for_anchor=_compute_for_anchor,
            persist_snapshot=_persist_snapshot,
        )
    except CheckinNotFoundError as exc:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Check-in introuvable.",
        ) from exc

    return _serialize_weekly_recap(recap)


@router.get("/preview", response_model=CheckinPreviewResponse)
async def preview_checkin(
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> CheckinPreviewResponse:
    """Compute adaptive TDEE and macro recommendations without persisting targets."""
    profile = await _get_or_create_profile(db, current_user)
    comp = await compute_adaptive_checkin(db, profile)

    # Keep live daily TDEE fresh on profile without ever altering frozen weekly targets.
    if (
        comp.calculated_tdee_kcal > 0
        and round(profile.current_tdee_kcal, 0) != comp.calculated_tdee_kcal
    ):
        profile.current_tdee_kcal = comp.calculated_tdee_kcal
        await db.commit()

    weekly_recap_payload: WeeklyRecapResponse | None = (
        _serialize_weekly_recap(comp.weekly_recap)
        if comp.weekly_recap is not None
        else None
    )

    return CheckinPreviewResponse(
        checkin_date=comp.checkin_date,
        period_start=comp.period_start,
        period_end=comp.period_end,
        avg_intake_kcal=comp.avg_intake_kcal,
        days_logged_count=comp.days_logged_count,
        valid_nutrition_days_21d=comp.valid_nutrition_days_21d,
        window_days=comp.window_days,
        weights_in_window_count=comp.weights_in_window_count,
        algorithm_status=comp.algorithm_status,
        start_trend_weight_kg=comp.start_trend_weight_kg,
        end_trend_weight_kg=comp.end_trend_weight_kg,
        previous_tdee_kcal=comp.previous_tdee_kcal,
        calculated_tdee_kcal=comp.calculated_tdee_kcal,
        tdee_delta_kcal=comp.tdee_delta_kcal,
        new_calorie_target=comp.new_calorie_target,
        new_protein_g=comp.new_protein_g,
        new_fat_g=comp.new_fat_g,
        new_carbs_g=comp.new_carbs_g,
        confidence=comp.confidence,
        is_due=comp.is_due,
        is_early_available=comp.is_early_available,
        can_checkin=comp.can_checkin,
        weekly_recap=weekly_recap_payload,
    )


@router.post(
    "/accept",
    response_model=WeeklyCheckinResponse,
    status_code=status.HTTP_201_CREATED,
)
async def accept_checkin(
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> WeeklyCheckin:
    """Persist weekly check-in, update profile targets, and version target_history."""
    profile = await _get_or_create_profile(db, current_user)
    old_kcal = profile.current_calorie_target
    old_protein = profile.current_protein_g
    old_fat = profile.current_fat_g
    old_carbs = profile.current_carbs_g

    comp = await compute_adaptive_checkin(db, profile)
    if not comp.can_checkin:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Le check-in n'est disponible que la veille (Early) ou le jour prévu.",
        )

    recap_snapshot = (
        weekly_recap_to_snapshot_dict(comp.weekly_recap)
        if comp.weekly_recap is not None
        else None
    )

    checkin = WeeklyCheckin(
        user_id=current_user.id,
        checkin_date=comp.checkin_date,
        period_start=comp.period_start,
        period_end=comp.period_end,
        avg_intake_kcal=comp.avg_intake_kcal,
        days_logged_count=comp.days_logged_count,
        start_trend_weight_kg=comp.start_trend_weight_kg,
        end_trend_weight_kg=comp.end_trend_weight_kg,
        calculated_tdee_kcal=comp.calculated_tdee_kcal,
        new_calorie_target=comp.new_calorie_target,
        new_protein_g=comp.new_protein_g,
        new_fat_g=comp.new_fat_g,
        new_carbs_g=comp.new_carbs_g,
        accepted=True,
        weekly_recap_snapshot=recap_snapshot,
    )
    db.add(checkin)

    profile.current_tdee_kcal = comp.calculated_tdee_kcal
    profile.current_calorie_target = comp.new_calorie_target
    profile.current_protein_g = comp.new_protein_g
    profile.current_fat_g = comp.new_fat_g
    profile.current_carbs_g = comp.new_carbs_g

    await upsert_target_history(
        db,
        current_user.id,
        effective_from=comp.checkin_date,
        target_kcal=comp.new_calorie_target,
        target_protein_g=comp.new_protein_g,
        target_fat_g=comp.new_fat_g,
        target_carbs_g=comp.new_carbs_g,
        source="checkin",
        preserve_previous=(
            to_local_date(current_user.created_at),
            old_kcal,
            old_protein,
            old_fat,
            old_carbs,
        ),
    )

    await db.commit()
    await db.refresh(checkin)
    return checkin


@router.get("", response_model=list[WeeklyCheckinResponse])
async def list_checkins(
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[WeeklyCheckin]:
    """List accepted weekly check-ins ordered from newest to oldest."""
    res = await db.execute(
        select(WeeklyCheckin)
        .where(
            WeeklyCheckin.user_id == current_user.id,
            WeeklyCheckin.accepted.is_(True),
            is_real_weekly_checkin_clause(),
        )
        .order_by(desc(WeeklyCheckin.checkin_date), desc(WeeklyCheckin.created_at))
    )
    return list(res.scalars().all())


@router.get("/analytics", response_model=AnalyticsResponse)
async def get_analytics(
    days: int = Query(default=30, ge=0, le=3650),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> AnalyticsResponse:
    """Return daily series, exact horizon deltas (3/7/14/30/90d), and explicit algorithm status."""
    profile = await _get_or_create_profile(db, current_user)
    end_date = local_today()
    if days == 0:
        min_weight_res = await db.execute(
            select(func.min(WeightLog.measured_at)).where(
                WeightLog.user_id == current_user.id
            )
        )
        min_food_res = await db.execute(
            select(func.min(FoodLog.logged_date)).where(
                FoodLog.user_id == current_user.id
            )
        )
        min_target_res = await db.execute(
            select(func.min(TargetHistory.effective_from)).where(
                TargetHistory.user_id == current_user.id
            )
        )
        candidates: list[date] = []
        min_w = min_weight_res.scalar_one_or_none()
        if min_w is not None:
            candidates.append(to_local_date(min_w))
        min_f = min_food_res.scalar_one_or_none()
        if min_f is not None:
            candidates.append(min_f)
        min_t = min_target_res.scalar_one_or_none()
        if min_t is not None:
            candidates.append(min_t)
        earliest = min(candidates) if candidates else (end_date - timedelta(days=29))
        earliest = min(earliest, end_date)
        computed_days = max(7, (end_date - earliest).days + 1)
        start_date = end_date - timedelta(days=min(computed_days, 3650) - 1)
        days = (end_date - start_date).days + 1
    else:
        days = max(7, days)
        start_date = end_date - timedelta(days=days - 1)

    intake_res = await db.execute(
        select(
            FoodLog.logged_date,
            func.sum(FoodLog.kcal).label("total_kcal"),
        )
        .where(
            FoodLog.user_id == current_user.id,
            FoodLog.logged_date >= start_date,
            FoodLog.logged_date <= end_date,
        )
        .group_by(FoodLog.logged_date)
    )
    intake_by_day = {
        row.logged_date: round(float(row.total_kcal or 0.0), 1)
        for row in intake_res.all()
    }

    trend_points, weight_trend_mode, weight_trend_use_goal = (
        await get_user_weight_trend_series(
            db,
            current_user.id,
            up_to_date=end_date,
            profile=profile,
            user=current_user,
        )
    )
    trend_by_day = {pt.date: pt for pt in trend_points}

    tdee_series = await compute_daily_tdee_series(
        db,
        profile,
        start_date=start_date,
        end_date=end_date,
        user=current_user,
        prefetched_trend_points=trend_points,
    )
    if (
        tdee_series.latest_tdee_kcal > 0
        and round(profile.current_tdee_kcal, 0) != tdee_series.latest_tdee_kcal
    ):
        profile.current_tdee_kcal = tdee_series.latest_tdee_kcal
        await db.commit()

    # Batch-resolve versioned targets from target_history (zero N+1 queries, zero retroactive overwrite).
    history_rows = await get_target_history_rows(db, current_user.id, end_date)
    target_idx = 0
    fallback_target_kcal: float | None = (
        round(history_rows[0].target_kcal, 0)
        if history_rows
        else (
            round(profile.current_calorie_target, 0)
            if profile.current_calorie_target > 0
            else None
        )
    )
    current_target_kcal: float | None = fallback_target_kcal

    points: list[AnalyticsPoint] = []
    for offset in range(days):
        day = start_date + timedelta(days=offset)
        while (
            target_idx < len(history_rows)
            and history_rows[target_idx].effective_from <= day
        ):
            if history_rows[target_idx].target_kcal > 0:
                current_target_kcal = round(history_rows[target_idx].target_kcal, 0)
            target_idx += 1

        trend_pt = trend_by_day.get(day)
        scale_weight_kg = trend_pt.scale_weight_kg if trend_pt is not None else None
        trend_weight_kg = trend_pt.trend_weight_kg if trend_pt is not None else None
        daily_slope_kg = trend_pt.daily_slope_kg if trend_pt is not None else None

        points.append(
            AnalyticsPoint(
                date=day,
                intake_kcal=intake_by_day.get(day, 0.0),
                target_kcal=current_target_kcal,
                weight_kg=scale_weight_kg,
                scale_weight_kg=scale_weight_kg,
                trend_weight_kg=trend_weight_kg,
                daily_slope_kg=daily_slope_kg,
                estimated_tdee_kcal=tdee_series.daily_tdee.get(
                    day, tdee_series.latest_tdee_kcal
                ),
            )
        )

    return AnalyticsResponse(
        points=points,
        tdee_deltas=tdee_series.tdee_deltas,
        weight_trend_deltas=tdee_series.weight_trend_deltas,
        algorithm_status=tdee_series.algorithm_status,
        valid_nutrition_days_21d=tdee_series.valid_nutrition_days_21d,
        window_days=tdee_series.window_days,
        weights_in_window_count=tdee_series.weights_in_window_count,
        weight_trend_mode=weight_trend_mode,
        weight_trend_use_goal=weight_trend_use_goal,
    )
