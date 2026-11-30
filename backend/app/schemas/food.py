from datetime import datetime
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field

from app.models.food import FoodSource


class FoodBase(BaseModel):
    """Shared nutritional attributes for a food item."""

    name: str = Field(..., min_length=1, max_length=255)
    brand: str | None = Field(default=None, max_length=255)
    stores: str | None = Field(default=None, max_length=255)
    external_id: str | None = Field(default=None, max_length=128)
    serving_size_g: float | None = Field(default=None, gt=0.0, le=5000.0)
    serving_label: str | None = Field(default=None, max_length=100)
    kcal_per_100g: float = Field(..., ge=0.0)
    protein_per_100g: float = Field(..., ge=0.0)
    fat_per_100g: float = Field(..., ge=0.0)
    carbs_per_100g: float = Field(..., ge=0.0)
    fiber_per_100g: float = Field(default=0.0, ge=0.0)


class FoodCreate(FoodBase):
    """Payload to create a custom food."""

    barcode: str | None = Field(default=None, max_length=64)


class FoodUpdate(BaseModel):
    """Payload to update an existing custom food."""

    name: str | None = Field(default=None, min_length=1, max_length=255)
    brand: str | None = Field(default=None, max_length=255)
    stores: str | None = Field(default=None, max_length=255)
    external_id: str | None = Field(default=None, max_length=64)
    barcode: str | None = Field(default=None, max_length=64)
    serving_size_g: float | None = Field(default=None, gt=0.0, le=5000.0)
    serving_label: str | None = Field(default=None, max_length=100)
    kcal_per_100g: float | None = Field(default=None, ge=0.0)
    protein_per_100g: float | None = Field(default=None, ge=0.0)
    fat_per_100g: float | None = Field(default=None, ge=0.0)
    carbs_per_100g: float | None = Field(default=None, ge=0.0)
    fiber_per_100g: float | None = Field(default=None, ge=0.0)


class FoodCustomizeRequest(BaseModel):
    """Payload to customize or override a food's 100g nutrition values."""

    name: str | None = Field(default=None, min_length=1, max_length=255)
    brand: str | None = Field(default=None, max_length=255)
    stores: str | None = Field(default=None, max_length=255)
    external_id: str | None = Field(default=None, max_length=64)
    barcode: str | None = Field(default=None, max_length=64)
    serving_size_g: float | None = Field(default=None, gt=0.0, le=5000.0)
    serving_label: str | None = Field(default=None, max_length=100)
    kcal_per_100g: float | None = Field(default=None, ge=0.0)
    protein_per_100g: float | None = Field(default=None, ge=0.0)
    fat_per_100g: float | None = Field(default=None, ge=0.0)
    carbs_per_100g: float | None = Field(default=None, ge=0.0)
    fiber_per_100g: float | None = Field(default=None, ge=0.0)


class FoodServingUpdate(BaseModel):
    """Payload to set, update, or clear a food's default portion."""

    serving_size_g: float | None = Field(default=None, gt=0.0, le=5000.0)
    serving_label: str | None = Field(default=None, max_length=100)


class NutritionLabelParseResponse(BaseModel):
    """Structured nutrition label values extracted by Vision AI."""

    kcal_per_100g: float | None = None
    protein_per_100g: float | None = None
    fat_per_100g: float | None = None
    carbs_per_100g: float | None = None
    fiber_per_100g: float | None = None
    serving_size_g: float | None = None
    serving_label: str | None = None
    name: str | None = None
    brand: str | None = None
    engine: Literal["gemini_vision"] = "gemini_vision"
    confidence: Literal["high", "medium", "low"] = "low"
    warnings: list[str] = Field(default_factory=list)


class MealAiBreakdownItem(BaseModel):
    """Single detected component inside an AI meal nutrition estimate."""

    item: str
    weight_g: float = Field(ge=0.0)
    kcal: float = Field(ge=0.0)


class MealAiEstimateResponse(BaseModel):
    """Structured total meal nutrition estimate returned by Gemini AI."""

    name: str
    estimated_weight_g: float = Field(gt=0.0)
    kcal: float = Field(ge=0.0)
    protein_g: float = Field(ge=0.0)
    fat_g: float = Field(ge=0.0)
    carbs_g: float = Field(ge=0.0)
    fiber_g: float = Field(default=0.0, ge=0.0)
    confidence: Literal["high", "medium", "low"] = "medium"
    notes: str = ""
    breakdown: list[MealAiBreakdownItem] = Field(default_factory=list)
    warnings: list[str] = Field(default_factory=list)


class FoodResponse(FoodBase):
    """Serialized food representation."""

    model_config = ConfigDict(from_attributes=True)

    id: UUID
    source: str
    category: str | None = None
    external_id: str | None
    created_by_user_id: UUID | None
    created_at: datetime
    last_quantity_g: float | None = None
    servings: float | None = None
    total_weight_g: float | None = None
    serving_weight_g: float | None = None
    kcal_per_serving: float | None = None
    protein_per_serving: float | None = None
    fat_per_serving: float | None = None
    carbs_per_serving: float | None = None


class FoodSuggestionItem(BaseModel):
    """Contextual suggestion or recent food/recipe item with remembered quantity."""

    id: UUID
    item_type: Literal["standard", "custom", "recipe", "quick_add"]
    source: str
    category: str | None = None
    name: str
    brand: str | None = None
    stores: str | None = None
    serving_size_g: float | None = None
    serving_label: str | None = None
    kcal_per_100g: float
    protein_per_100g: float
    fat_per_100g: float
    carbs_per_100g: float
    fiber_per_100g: float = 0.0
    last_quantity_g: float
    last_serving_label: str | None = None
    preview_kcal: float
    preview_protein_g: float
    preview_fat_g: float
    preview_carbs_g: float
    last_logged_at: datetime
    times_logged_at_hour: int = 0
    servings: float | None = None
    total_weight_g: float | None = None
    serving_weight_g: float | None = None
    kcal_per_serving: float | None = None
    protein_per_serving: float | None = None
    fat_per_serving: float | None = None
    carbs_per_serving: float | None = None


class FoodSuggestionsResponse(BaseModel):
    """Time-windowed habitual picks and recent foods/recipes."""

    target_hour: int
    time_picks: list[FoodSuggestionItem]
    recent_foods: list[FoodSuggestionItem]


class GroupedFoodItem(BaseModel):
    """Normalized item returned inside categorized search sections."""

    id: UUID
    item_type: Literal["standard", "custom", "recipe", "quick_add"]
    source: str
    category: str | None = None
    name: str
    brand: str | None = None
    stores: str | None = None
    serving_size_g: float | None = None
    serving_label: str | None = None
    kcal_per_100g: float
    protein_per_100g: float
    fat_per_100g: float
    carbs_per_100g: float
    fiber_per_100g: float = 0.0
    last_quantity_g: float | None = None
    servings: float | None = None
    total_weight_g: float | None = None
    serving_weight_g: float | None = None
    kcal_per_serving: float | None = None
    protein_per_serving: float | None = None
    fat_per_serving: float | None = None
    carbs_per_serving: float | None = None
    preview_kcal: float
    preview_protein_g: float
    preview_fat_g: float
    preview_carbs_g: float
    times_logged: int = 0


class GroupedFoodSection(BaseModel):
    """Category bucket with total matched count and ranked items."""

    total: int
    items: list[GroupedFoodItem]


class GroupedFoodSearchResponse(BaseModel):
    """Two-phase categorized food search response (local PostgreSQL vs OpenFoodFacts)."""

    query: str
    scope: Literal["local", "off", "all"]
    history: GroupedFoodSection | None = None
    custom: GroupedFoodSection | None = None
    common: GroupedFoodSection | None = None
    openfoodfacts: GroupedFoodSection | None = None
