from datetime import date, datetime
from typing import Any, Literal
from uuid import UUID

from pydantic import BaseModel, Field

from app.schemas.food import FoodResponse


class RemainingMacroBudget(BaseModel):
    """Remaining daily calorie and macro budget sent to the Menu Scanner."""

    target_kcal: float
    consumed_kcal: float
    remaining_kcal: float
    remaining_protein_g: float
    remaining_fat_g: float
    remaining_carbs_g: float


class MenuRecommendationItem(BaseModel):
    """Ranked restaurant dish recommendation."""

    dish_name: str
    rank: int = Field(..., ge=1, le=3)
    fit_badge: Literal["Idéal", "Très bon choix", "Option plaisir"]
    estimated_kcal: float
    protein_g: float
    fat_g: float
    carbs_g: float
    reason: str
    tip: str


class MenuScanResponse(BaseModel):
    """Top 3 dishes extracted from a restaurant menu photo."""

    summary: str
    remaining_budget: RemainingMacroBudget
    recommendations: list[MenuRecommendationItem]


class DiagnosticPatternItem(BaseModel):
    """Quantified coaching pattern spotted across the last 30 days."""

    emoji: str
    title: str
    detail: str


class Diagnostic30dResponse(BaseModel):
    """Persisted or freshly generated 30-day AI coaching diagnostic."""

    id: UUID
    period_start: date
    period_end: date
    created_at: datetime
    can_refresh: bool
    hours_until_refresh: int = 0
    metrics: dict[str, Any] = Field(default_factory=dict)
    headline: str
    overview: str
    patterns: list[DiagnosticPatternItem]
    action_plan: list[str]


class DiagnosticLatestResponse(BaseModel):
    """Zero-quota cache lookup response for `GET /api/v1/ai/diagnostic-30d/latest`."""

    has_diagnostic: bool
    can_refresh: bool
    hours_until_refresh: int = 0
    diagnostic: Diagnostic30dResponse | None = None


class ImportedRecipeIngredient(BaseModel):
    """Extracted recipe ingredient with optional local DB food match."""

    raw_name: str
    search_query: str
    quantity_g: float
    unmatched: bool = False
    match_source: Literal["custom", "ciqual", "off"] | None = None
    matched_food: FoodResponse | None = None
    fallback_kcal_100g: float = 0.0
    fallback_protein_100g: float = 0.0
    fallback_fat_100g: float = 0.0
    fallback_carbs_100g: float = 0.0


class RecipeImportResponse(BaseModel):
    """Pre-assembled recipe returned by `POST /api/v1/ai/recipe-import`."""

    name: str
    servings: int = Field(..., ge=1)
    matched_count: int = 0
    unmatched_count: int = 0
    ingredients: list[ImportedRecipeIngredient]


class RecipeOptimizeRequest(BaseModel):
    """Request body for `POST /api/v1/ai/recipe-optimize`."""

    recipe_id: UUID
    goal: Literal["more_protein", "fewer_calories"]


class RecipePerServingMacros(BaseModel):
    """Per-serving macro snapshot for before/after comparison."""

    kcal: float
    protein_g: float
    fat_g: float
    carbs_g: float


class RecipeOptimizeSwap(BaseModel):
    """Single actionable ingredient optimization swap with optional local DB match."""

    action: Literal["replace", "adjust", "add"]
    original_ingredient: str | None = None
    suggested_ingredient: str
    suggested_quantity_g: float
    reason: str
    match_source: Literal["custom", "ciqual", "off"] | None = None
    matched_food: FoodResponse | None = None


class RecipeOptimizeResponse(BaseModel):
    """Before/after comparison and concrete swaps returned by `POST /api/v1/ai/recipe-optimize`."""

    recipe_id: UUID
    recipe_name: str
    goal: Literal["more_protein", "fewer_calories"]
    summary: str
    current_per_serving: RecipePerServingMacros
    estimated_new_per_serving: RecipePerServingMacros
    swaps: list[RecipeOptimizeSwap]
