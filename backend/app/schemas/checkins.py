from datetime import date, datetime
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict


class WeeklyRecapDay(BaseModel):
    """Per-day status inside the 7-day weekly check-in recap."""

    date: date
    day_letter: str
    kcal: float
    target_kcal: float | None = None
    status: Literal["on_target", "over", "under", "missing"]


class CoachHighlightSchema(BaseModel):
    """Short emoji-prefixed highlight pill for the weekly check-in recap."""

    emoji: str
    text: str


class CoachNarrativeSchema(BaseModel):
    """Deterministic friendly coach narrative for the weekly check-in recap."""

    headline: str
    summary: str
    tdee_explanation: str
    highlights: list[CoachHighlightSchema]


class WeeklyRecapResponse(BaseModel):
    """Summary of the 7 completed days strictly preceding a weekly check-in."""

    period_start: date
    period_end: date
    logged_days: int
    days_on_target: int
    avg_kcal: float | None = None
    avg_protein_g: float | None = None
    avg_fat_g: float | None = None
    avg_carbs_g: float | None = None
    target_kcal: float | None = None
    target_protein_g: float | None = None
    trend_weight_start_kg: float | None = None
    trend_weight_end_kg: float | None = None
    trend_weight_delta_kg: float | None = None
    tdee_start_kcal: float | None = None
    tdee_end_kcal: float | None = None
    tdee_delta_kcal: float | None = None
    daily_status: list[WeeklyRecapDay]
    coach_narrative: CoachNarrativeSchema | None = None


class CheckinPreviewResponse(BaseModel):
    """Non-persisted preview of the weekly adaptive TDEE check-in."""

    checkin_date: date
    period_start: date
    period_end: date
    avg_intake_kcal: float
    days_logged_count: int
    valid_nutrition_days_21d: int = 0
    window_days: int = 21
    weights_in_window_count: int = 0
    algorithm_status: Literal["paused", "updating", "calibrated"] = "paused"
    start_trend_weight_kg: float
    end_trend_weight_kg: float
    previous_tdee_kcal: float
    calculated_tdee_kcal: float
    tdee_delta_kcal: float
    new_calorie_target: float
    new_protein_g: float
    new_fat_g: float
    new_carbs_g: float
    confidence: Literal["low", "medium", "high"]
    is_due: bool
    is_early_available: bool = False
    can_checkin: bool = False
    weekly_recap: WeeklyRecapResponse | None = None


class WeeklyCheckinResponse(BaseModel):
    """Persisted weekly check-in record."""

    model_config = ConfigDict(from_attributes=True)

    id: UUID
    checkin_date: date
    period_start: date
    period_end: date
    avg_intake_kcal: float
    days_logged_count: int
    start_trend_weight_kg: float
    end_trend_weight_kg: float
    calculated_tdee_kcal: float
    new_calorie_target: float
    new_protein_g: float
    new_fat_g: float
    new_carbs_g: float
    accepted: bool
    created_at: datetime


class AnalyticsPoint(BaseModel):
    """Daily time-series point for charts."""

    date: date
    intake_kcal: float
    target_kcal: float | None
    weight_kg: float | None
    scale_weight_kg: float | None = None
    trend_weight_kg: float | None
    daily_slope_kg: float | None = None
    estimated_tdee_kcal: float


class AnalyticsResponse(BaseModel):
    """Daily analytics series plus exact backend horizon deltas and algorithm status."""

    points: list[AnalyticsPoint]
    tdee_deltas: dict[str, float | None]
    weight_trend_deltas: dict[str, float | None]
    algorithm_status: Literal["paused", "updating", "calibrated"]
    valid_nutrition_days_21d: int
    window_days: int
    weights_in_window_count: int
    weight_trend_mode: Literal["v1", "v2"] = "v2"
    weight_trend_use_goal: bool = False
