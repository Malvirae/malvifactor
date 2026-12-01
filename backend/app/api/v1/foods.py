import time as time_mod
from datetime import date, datetime, time, timedelta
from typing import Literal
from uuid import UUID

from fastapi import (
    APIRouter,
    Depends,
    File,
    Form,
    HTTPException,
    Query,
    Request,
    Response,
    UploadFile,
    status,
)
from sqlalchemy import and_, case, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import joinedload

from app.api.deps import get_current_user
from app.core.config import settings
from app.core.database import get_db
from app.core.timezone import local_now, local_today
from app.models.food import Food, FoodSource, Recipe, RecipeIngredient
from app.models.tracking import FoodLog
from app.models.user import User
from app.services.access_control import (
    can_access_food,
    can_access_recipe,
    can_manage_custom_food,
)
from app.services.ai_usage_service import (
    AI_FEATURE_FOOD_ESTIMATE,
    AI_FEATURE_LABEL_SCAN,
    AI_STATUS_ERROR,
    AI_STATUS_OK,
    check_ai_quota,
    record_ai_usage,
)
from app.services.barcode_utils import (
    ERR_DUPLICATE_HOUSEHOLD_BARCODE,
    normalize_custom_barcode,
)
from app.schemas.food import (
    FoodCreate,
    FoodCustomizeRequest,
    FoodResponse,
    FoodServingUpdate,
    FoodSuggestionItem,
    FoodSuggestionsResponse,
    FoodUpdate,
    GroupedFoodItem,
    GroupedFoodSearchResponse,
    GroupedFoodSection,
    MealAiEstimateResponse,
    NutritionLabelParseResponse,
)
from app.services.label_vision_service import (
    LabelVisionNotConfiguredError,
    LabelVisionUpstreamError,
    MAX_LABEL_IMAGE_BYTES,
    decode_base64_image,
    detect_image_mime_type,
    parse_nutrition_label_with_gemini,
)
from app.services.meal_ai_service import (
    MealAiNotConfiguredError,
    MealAiUpstreamError,
    estimate_meal_with_gemini,
)
from app.services.openfoodfacts import (
    get_or_fetch_food_by_barcode,
    normalize_search_text,
    search_openfoodfacts_products,
    tokenize_search_query,
)
from app.services.serving_parser import normalize_serving_input

router = APIRouter(prefix="/foods", tags=["foods"])


def _custom_household_filter(user: User):
    """Match custom foods belonging strictly to the current user's household."""
    if user.household_id is not None:
        return and_(
            Food.source == FoodSource.CUSTOM,
            Food.household_id == user.household_id,
        )
    return and_(
        Food.source == FoodSource.CUSTOM,
        Food.household_id.is_(None),
        Food.created_by_user_id == user.id,
    )


def _visibility_filter(user: User):
    """3-tier visibility: global catalog (Ciqual/OFF, household_id IS NULL) + household custom foods."""
    return or_(
        and_(
            Food.source != FoodSource.CUSTOM,
            Food.household_id.is_(None),
        ),
        _custom_household_filter(user),
    )


def _recipe_visibility_filter(user: User):
    """Strict household isolation for recipes."""
    if user.household_id is not None:
        return Recipe.household_id == user.household_id
    return and_(
        Recipe.household_id.is_(None),
        Recipe.created_by_user_id == user.id,
    )


def _circular_minutes_diff(log_time: time, target_hour: int) -> int:
    log_mins = log_time.hour * 60 + log_time.minute
    target_mins = target_hour * 60
    diff = abs(log_mins - target_mins)
    return min(diff, 1440 - diff)


def _format_serving_label(
    quantity_g: float, base_size_g: float | None, base_label: str | None
) -> str:
    if (
        base_size_g is not None
        and base_size_g > 0
        and base_label
        and abs(quantity_g - base_size_g) < 0.05
    ):
        return base_label
    qty_str = (
        f"{round(quantity_g)}"
        if abs(quantity_g - round(quantity_g)) < 0.05
        else f"{quantity_g:.1f}"
    )
    return f"{qty_str} g"


def _recipe_portion_fields(recipe: Recipe) -> dict[str, float | None]:
    servings = float(recipe.servings_count) if recipe.servings_count else 0.0
    total_weight = float(recipe.total_weight_g)
    if servings <= 0 or total_weight <= 0:
        return {
            "servings": servings if servings > 0 else None,
            "total_weight_g": total_weight if total_weight > 0 else None,
            "serving_weight_g": None,
            "kcal_per_serving": None,
            "protein_per_serving": None,
            "fat_per_serving": None,
            "carbs_per_serving": None,
        }
    serving_weight = round(total_weight / servings, 1)
    factor = serving_weight / 100.0
    return {
        "servings": servings,
        "total_weight_g": total_weight,
        "serving_weight_g": serving_weight,
        "kcal_per_serving": round(recipe.kcal_per_100g * factor, 1),
        "protein_per_serving": round(recipe.protein_per_100g * factor, 1),
        "fat_per_serving": round(recipe.fat_per_100g * factor, 1),
        "carbs_per_serving": round(recipe.carbs_per_100g * factor, 1),
    }


async def _attach_last_quantities(
    db: AsyncSession,
    user_id: UUID,
    foods: list[Food],
) -> list[FoodResponse]:
    if not foods:
        return []
    food_ids = [f.id for f in foods]
    latest_stmt = (
        select(FoodLog.food_id, FoodLog.quantity_g)
        .distinct(FoodLog.food_id)
        .where(
            FoodLog.user_id == user_id,
            FoodLog.food_id.in_(food_ids),
        )
        .order_by(
            FoodLog.food_id,
            FoodLog.logged_date.desc(),
            FoodLog.logged_time.desc(),
            FoodLog.created_at.desc(),
        )
    )
    res = await db.execute(latest_stmt)
    last_qty_by_id = {
        row[0]: float(row[1])
        for row in res.all()
        if row[0] is not None and row[1] is not None
    }
    return [
        FoodResponse.model_validate(f).model_copy(
            update={"last_quantity_g": last_qty_by_id.get(f.id)}
        )
        for f in foods
    ]


@router.get("/suggestions", response_model=FoodSuggestionsResponse)
async def get_food_suggestions(
    target_hour: int | None = Query(default=None, ge=0, le=23),
    limit_picks: int = Query(default=5, ge=1, le=5),
    limit_recent: int = Query(default=30, ge=1, le=100),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> FoodSuggestionsResponse:
    """Return habitual time-window picks (±90 min over 90d) and recent foods/recipes."""
    resolved_hour = target_hour if target_hour is not None else local_now().hour
    today = local_today()
    min_window_date = today - timedelta(days=90)

    logs_res = await db.execute(
        select(FoodLog)
        .where(
            FoodLog.user_id == current_user.id,
            FoodLog.logged_date <= today + timedelta(days=1),
            or_(
                FoodLog.food_id.is_not(None),
                FoodLog.recipe_id.is_not(None),
                FoodLog.custom_name.is_not(None),
            ),
        )
        .order_by(
            FoodLog.logged_date.desc(),
            FoodLog.logged_time.desc(),
            FoodLog.created_at.desc(),
        )
        .limit(2500)
    )
    logs = list(logs_res.scalars().all())

    if not logs:
        return FoodSuggestionsResponse(
            target_hour=resolved_hour,
            time_picks=[],
            recent_foods=[],
        )

    global_last_qty: dict[tuple[str, UUID | str], float] = {}
    global_last_dt: dict[tuple[str, UUID | str], datetime] = {}
    global_quick_log: dict[str, FoodLog] = {}
    recent_keys: list[tuple[str, UUID | str]] = []

    window_scores: dict[tuple[str, UUID | str], float] = {}
    window_counts: dict[tuple[str, UUID | str], int] = {}
    window_last_qty: dict[tuple[str, UUID | str], float] = {}
    window_last_dt: dict[tuple[str, UUID | str], datetime] = {}
    window_quick_log: dict[str, FoodLog] = {}

    for log in logs:
        key: tuple[str, UUID | str]
        if log.food_id is not None:
            key = ("food", log.food_id)
        elif log.recipe_id is not None:
            key = ("recipe", log.recipe_id)
        elif log.custom_name and log.custom_name.strip():
            norm_quick = normalize_search_text(log.custom_name)
            if not norm_quick:
                continue
            key = ("quick", norm_quick)
        else:
            continue

        log_dt = datetime.combine(
            log.logged_date, log.logged_time, tzinfo=log.created_at.tzinfo
        )

        if key not in global_last_qty:
            global_last_qty[key] = (
                float(log.quantity_g)
                if log.quantity_g > 0
                else (0.0 if key[0] == "quick" else 1.0)
            )
            global_last_dt[key] = log_dt
            if key[0] == "quick":
                global_quick_log[str(key[1])] = log
            if len(recent_keys) < limit_recent * 2:
                recent_keys.append(key)

        if log.logged_date >= min_window_date:
            if _circular_minutes_diff(log.logged_time, resolved_hour) <= 90:
                days_since = max(0, (today - log.logged_date).days)
                weight = 1.0 / (1.0 + days_since / 21.0)
                window_scores[key] = window_scores.get(key, 0.0) + weight
                window_counts[key] = window_counts.get(key, 0) + 1
                if key not in window_last_qty:
                    window_last_qty[key] = (
                        float(log.quantity_g)
                        if log.quantity_g > 0
                        else (0.0 if key[0] == "quick" else 1.0)
                    )
                    window_last_dt[key] = log_dt
                    if key[0] == "quick":
                        window_quick_log[str(key[1])] = log

    sorted_pick_keys = sorted(
        window_scores.keys(),
        key=lambda k: (window_scores[k], window_last_dt[k]),
        reverse=True,
    )

    candidate_keys = list(dict.fromkeys([*sorted_pick_keys[: limit_picks * 2], *recent_keys]))
    food_ids = [uid for kind, uid in candidate_keys if kind == "food" and isinstance(uid, UUID)]
    recipe_ids = [uid for kind, uid in candidate_keys if kind == "recipe" and isinstance(uid, UUID)]

    foods_map: dict[UUID, Food] = {}
    if food_ids:
        f_res = await db.execute(
            select(Food).where(Food.id.in_(food_ids), _visibility_filter(current_user))
        )
        foods_map = {f.id: f for f in f_res.scalars().all()}

    recipes_map: dict[UUID, Recipe] = {}
    if recipe_ids:
        r_res = await db.execute(
            select(Recipe).where(
                Recipe.id.in_(recipe_ids),
                _recipe_visibility_filter(current_user),
            )
        )
        recipes_map = {r.id: r for r in r_res.scalars().all()}

    def _build_item(
        key: tuple[str, UUID | str],
        *,
        for_window: bool,
    ) -> FoodSuggestionItem | None:
        kind, uid = key
        qty = (
            window_last_qty.get(key) if for_window else None
        ) or global_last_qty.get(key)
        last_dt = (
            window_last_dt.get(key) if for_window else None
        ) or global_last_dt.get(key)
        if qty is None or qty <= 0 or last_dt is None:
            return None

        if kind == "quick":
            qlog = (
                window_quick_log.get(str(uid)) if for_window else None
            ) or global_quick_log.get(str(uid))
            if qlog is None or not qlog.custom_name:
                return None
            return FoodSuggestionItem(
                id=qlog.id,
                item_type="quick_add",
                source="quick_add",
                name=qlog.custom_name.strip(),
                brand=None,
                stores=None,
                serving_size_g=round(qty, 1),
                serving_label="Ajout libre",
                kcal_per_100g=round(qlog.kcal, 1),
                protein_per_100g=round(qlog.protein_g, 1),
                fat_per_100g=round(qlog.fat_g, 1),
                carbs_per_100g=round(qlog.carbs_g, 1),
                fiber_per_100g=0.0,
                last_quantity_g=round(qty, 1),
                last_serving_label="Ajout libre",
                preview_kcal=round(qlog.kcal, 1),
                preview_protein_g=round(qlog.protein_g, 1),
                preview_fat_g=round(qlog.fat_g, 1),
                preview_carbs_g=round(qlog.carbs_g, 1),
                last_logged_at=last_dt,
                times_logged_at_hour=window_counts.get(key, 0) if for_window else 0,
            )

        factor = qty / 100.0
        if kind == "food" and isinstance(uid, UUID):
            food = foods_map.get(uid)
            if food is None:
                return None
            item_type = "custom" if food.source == FoodSource.CUSTOM else "standard"
            return FoodSuggestionItem(
                id=food.id,
                item_type=item_type,
                source=food.source.value,
                name=food.name,
                brand=food.brand,
                stores=food.stores,
                serving_size_g=food.serving_size_g,
                serving_label=food.serving_label,
                kcal_per_100g=food.kcal_per_100g,
                protein_per_100g=food.protein_per_100g,
                fat_per_100g=food.fat_per_100g,
                carbs_per_100g=food.carbs_per_100g,
                fiber_per_100g=food.fiber_per_100g,
                last_quantity_g=round(qty, 1),
                last_serving_label=_format_serving_label(
                    qty, food.serving_size_g, food.serving_label
                ),
                preview_kcal=round(food.kcal_per_100g * factor, 1),
                preview_protein_g=round(food.protein_per_100g * factor, 1),
                preview_fat_g=round(food.fat_per_100g * factor, 1),
                preview_carbs_g=round(food.carbs_per_100g * factor, 1),
                last_logged_at=last_dt,
                times_logged_at_hour=window_counts.get(key, 0) if for_window else 0,
            )

        if not isinstance(uid, UUID):
            return None
        recipe = recipes_map.get(uid)
        if recipe is None:
            return None
        portion_fields = _recipe_portion_fields(recipe)
        serving_weight = portion_fields["serving_weight_g"] or 100.0
        return FoodSuggestionItem(
            id=recipe.id,
            item_type="recipe",
            source="recipe",
            name=recipe.name,
            brand=None,
            serving_size_g=serving_weight,
            serving_label="1 portion" if portion_fields["serving_weight_g"] else None,
            kcal_per_100g=recipe.kcal_per_100g,
            protein_per_100g=recipe.protein_per_100g,
            fat_per_100g=recipe.fat_per_100g,
            carbs_per_100g=recipe.carbs_per_100g,
            fiber_per_100g=0.0,
            last_quantity_g=round(qty, 1),
            last_serving_label=_format_serving_label(
                qty,
                serving_weight,
                f"1 portion ({serving_weight:.1f} g)"
                if portion_fields["serving_weight_g"]
                else None,
            ),
            preview_kcal=round(recipe.kcal_per_100g * factor, 1),
            preview_protein_g=round(recipe.protein_per_100g * factor, 1),
            preview_fat_g=round(recipe.fat_per_100g * factor, 1),
            preview_carbs_g=round(recipe.carbs_per_100g * factor, 1),
            last_logged_at=last_dt,
            times_logged_at_hour=window_counts.get(key, 0) if for_window else 0,
            **portion_fields,
        )

    max_picks = min(limit_picks, 5)
    time_picks: list[FoodSuggestionItem] = []
    for k in sorted_pick_keys:
        if len(time_picks) >= max_picks:
            break
        built = _build_item(k, for_window=True)
        if built is not None:
            time_picks.append(built)

    recent_foods: list[FoodSuggestionItem] = []
    for k in recent_keys:
        if len(recent_foods) >= limit_recent:
            break
        built = _build_item(k, for_window=False)
        if built is not None:
            recent_foods.append(built)

    return FoodSuggestionsResponse(
        target_hour=resolved_hour,
        time_picks=time_picks,
        recent_foods=recent_foods,
    )


@router.get("/search", response_model=list[FoodResponse])
async def search_foods(
    q: str = Query(default="", description="Search query (food name, brand, or store)"),
    limit: int = Query(default=30, ge=1, le=100),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[FoodResponse]:
    """Search Ciqual, custom foods, recipes, and OpenFoodFacts using multi-token accent-insensitive matching."""
    query_text = q.strip()
    visibility = _visibility_filter(current_user)

    if not query_text:
        recent_ids_result = await db.execute(
            select(FoodLog.food_id)
            .where(
                FoodLog.user_id == current_user.id,
                FoodLog.food_id.is_not(None),
            )
            .group_by(FoodLog.food_id)
            .order_by(func.max(FoodLog.created_at).desc())
            .limit(limit)
        )
        recent_ids = [row[0] for row in recent_ids_result.all() if row[0] is not None]

        foods: list[Food] = []
        if recent_ids:
            recent_foods_res = await db.execute(
                select(Food).where(Food.id.in_(recent_ids), visibility)
            )
            by_id = {f.id: f for f in recent_foods_res.scalars().all()}
            foods = [by_id[fid] for fid in recent_ids if fid in by_id]

        remaining = limit - len(foods)
        if remaining > 0:
            fallback_stmt = select(Food).where(visibility)
            if foods:
                fallback_stmt = fallback_stmt.where(
                    Food.id.notin_([f.id for f in foods])
                )
            fallback_stmt = fallback_stmt.order_by(Food.name.asc()).limit(remaining)
            fallback_res = await db.execute(fallback_stmt)
            foods.extend(fallback_res.scalars().all())
        return await _attach_last_quantities(db, current_user.id, foods)

    tokens = tokenize_search_query(query_text)
    if not tokens:
        return []

    # 1. Local Food search (Ciqual, custom, cached OFF) across name, brand, stores
    token_filters = [
        or_(
            func.unaccent(Food.name).ilike(f"%{token}%"),
            func.unaccent(func.coalesce(Food.brand, "")).ilike(f"%{token}%"),
            func.unaccent(func.coalesce(Food.stores, "")).ilike(f"%{token}%"),
        )
        for token in tokens
    ]
    custom_priority = case(
        (_custom_household_filter(current_user), 0),
        else_=1,
    )
    local_stmt = (
        select(Food)
        .where(visibility, and_(*token_filters))
        .order_by(
            custom_priority.asc(),
            func.similarity(Food.name, query_text).desc(),
            Food.name.asc(),
        )
        .limit(45)
    )
    local_res = await db.execute(local_stmt)
    local_foods = list(local_res.scalars().all())

    # 2. Local household Recipes search
    recipe_filters = [
        or_(
            func.unaccent(Recipe.name).ilike(f"%{token}%"),
            func.unaccent(func.coalesce(Recipe.description, "")).ilike(f"%{token}%"),
        )
        for token in tokens
    ]
    recipe_stmt = (
        select(Recipe)
        .where(
            _recipe_visibility_filter(current_user),
            and_(*recipe_filters),
        )
        .order_by(Recipe.name.asc())
        .limit(15)
    )
    recipe_res = await db.execute(recipe_stmt)
    matched_recipes = list(recipe_res.scalars().all())

    # 3. Live French OpenFoodFacts search + DB cache upsert
    off_foods = await search_openfoodfacts_products(
        db,
        query=query_text,
        tokens=tokens,
        limit=25,
    )

    # 4. Merge deduplicating foods by id and (source, external_id)
    merged_foods: list[Food] = []
    seen_food_ids: set[UUID] = set()
    seen_external: set[tuple[str, str]] = set()
    for food in [*local_foods, *off_foods]:
        if food.id in seen_food_ids:
            continue
        ext_key = (food.source.value, food.external_id) if food.external_id else None
        if ext_key is not None and ext_key in seen_external:
            continue
        seen_food_ids.add(food.id)
        if ext_key is not None:
            seen_external.add(ext_key)
        merged_foods.append(food)

    # 5. Fetch personal log frequency & last_quantity_g for foods and recipes
    food_ids = [f.id for f in merged_foods]
    recipe_ids = [r.id for r in matched_recipes]

    food_counts: dict[UUID, int] = {}
    food_last_qty: dict[UUID, float] = {}
    if food_ids:
        cnt_res = await db.execute(
            select(FoodLog.food_id, func.count(FoodLog.id))
            .where(FoodLog.user_id == current_user.id, FoodLog.food_id.in_(food_ids))
            .group_by(FoodLog.food_id)
        )
        food_counts = {row[0]: int(row[1]) for row in cnt_res.all() if row[0] is not None}

        qty_res = await db.execute(
            select(FoodLog.food_id, FoodLog.quantity_g)
            .distinct(FoodLog.food_id)
            .where(FoodLog.user_id == current_user.id, FoodLog.food_id.in_(food_ids))
            .order_by(
                FoodLog.food_id,
                FoodLog.logged_date.desc(),
                FoodLog.logged_time.desc(),
                FoodLog.created_at.desc(),
            )
        )
        food_last_qty = {
            row[0]: float(row[1])
            for row in qty_res.all()
            if row[0] is not None and row[1] is not None
        }

    recipe_counts: dict[UUID, int] = {}
    recipe_last_qty: dict[UUID, float] = {}
    if recipe_ids:
        rcnt_res = await db.execute(
            select(FoodLog.recipe_id, func.count(FoodLog.id))
            .where(FoodLog.user_id == current_user.id, FoodLog.recipe_id.in_(recipe_ids))
            .group_by(FoodLog.recipe_id)
        )
        recipe_counts = {row[0]: int(row[1]) for row in rcnt_res.all() if row[0] is not None}

        rqty_res = await db.execute(
            select(FoodLog.recipe_id, FoodLog.quantity_g)
            .distinct(FoodLog.recipe_id)
            .where(FoodLog.user_id == current_user.id, FoodLog.recipe_id.in_(recipe_ids))
            .order_by(
                FoodLog.recipe_id,
                FoodLog.logged_date.desc(),
                FoodLog.logged_time.desc(),
                FoodLog.created_at.desc(),
            )
        )
        recipe_last_qty = {
            row[0]: float(row[1])
            for row in rqty_res.all()
            if row[0] is not None and row[1] is not None
        }

    norm_query = normalize_search_text(query_text)
    scored_responses: list[tuple[float, str, FoodResponse]] = []

    for food in merged_foods:
        norm_name = normalize_search_text(food.name)
        norm_brand = normalize_search_text(food.brand)
        norm_stores = normalize_search_text(food.stores)
        combined = f"{norm_name} {norm_brand} {norm_stores}".strip()

        score = 0.0
        if norm_name == norm_query:
            score += 120.0
        elif norm_name.startswith(norm_query):
            score += 70.0
        elif norm_query in norm_name:
            score += 35.0

        matched_tokens = sum(1 for t in tokens if t in combined)
        score += matched_tokens * 18.0
        if matched_tokens == len(tokens):
            score += 45.0

        name_matches = sum(1 for t in tokens if t in norm_name)
        score += name_matches * 8.0

        if food.source == FoodSource.CUSTOM and can_manage_custom_food(
            food_source=food.source.value,
            food_household_id=food.household_id,
            food_created_by_user_id=food.created_by_user_id,
            user_household_id=current_user.household_id,
            user_id=current_user.id,
        ):
            score += 22.0
        elif food.source == FoodSource.CIQUAL and name_matches == len(tokens):
            score += 14.0

        usage = food_counts.get(food.id, 0)
        if usage > 0:
            score += min(30.0, usage * 5.0)

        resp = FoodResponse.model_validate(food).model_copy(
            update={"last_quantity_g": food_last_qty.get(food.id)}
        )
        scored_responses.append((score, norm_name, resp))

    for recipe in matched_recipes:
        norm_name = normalize_search_text(recipe.name)
        norm_desc = normalize_search_text(recipe.description)
        combined = f"{norm_name} {norm_desc}".strip()

        score = 20.0
        if norm_name == norm_query:
            score += 120.0
        elif norm_name.startswith(norm_query):
            score += 70.0
        elif norm_query in norm_name:
            score += 35.0

        matched_tokens = sum(1 for t in tokens if t in combined)
        score += matched_tokens * 18.0
        if matched_tokens == len(tokens):
            score += 45.0

        usage = recipe_counts.get(recipe.id, 0)
        if usage > 0:
            score += min(30.0, usage * 5.0)

        portion_fields = _recipe_portion_fields(recipe)
        default_serving = portion_fields["serving_weight_g"] or 100.0
        resp = FoodResponse(
            id=recipe.id,
            source="recipe",
            external_id=None,
            name=recipe.name,
            brand=None,
            stores=None,
            serving_size_g=default_serving,
            serving_label="1 portion" if portion_fields["serving_weight_g"] else None,
            kcal_per_100g=recipe.kcal_per_100g,
            protein_per_100g=recipe.protein_per_100g,
            fat_per_100g=recipe.fat_per_100g,
            carbs_per_100g=recipe.carbs_per_100g,
            fiber_per_100g=0.0,
            created_by_user_id=recipe.created_by_user_id,
            created_at=recipe.created_at,
            last_quantity_g=recipe_last_qty.get(recipe.id),
            **portion_fields,
        )
        scored_responses.append((score, norm_name, resp))

    scored_responses.sort(key=lambda item: (-item[0], len(item[1]), item[1]))
    return [item[2] for item in scored_responses[:limit]]


def _score_text_match(
    norm_query: str,
    tokens: list[str],
    norm_name: str,
    norm_extra: str = "",
) -> float:
    combined = f"{norm_name} {norm_extra}".strip()
    score = 0.0
    if norm_name == norm_query:
        score += 120.0
    elif norm_name.startswith(norm_query):
        score += 75.0
    elif norm_query in norm_name:
        score += 40.0

    matched_tokens = sum(1 for t in tokens if t in combined)
    score += matched_tokens * 18.0
    if matched_tokens == len(tokens):
        score += 45.0

    name_matches = sum(1 for t in tokens if t in norm_name)
    score += name_matches * 10.0
    return score


def _build_grouped_food_item(
    food: Food,
    *,
    last_qty: float | None = None,
    times_logged: int = 0,
) -> GroupedFoodItem:
    preview_qty = (
        last_qty
        if (last_qty is not None and last_qty > 0)
        else (
            food.serving_size_g
            if (food.serving_size_g is not None and food.serving_size_g > 0)
            else 100.0
        )
    )
    factor = preview_qty / 100.0
    source_str = "openfoodfacts" if food.source == FoodSource.OFF else food.source.value
    item_type: Literal["standard", "custom"] = (
        "custom" if food.source == FoodSource.CUSTOM else "standard"
    )
    return GroupedFoodItem(
        id=food.id,
        item_type=item_type,
        source=source_str,
        category=None,
        name=food.name,
        brand=food.brand,
        stores=food.stores,
        serving_size_g=food.serving_size_g,
        serving_label=food.serving_label,
        kcal_per_100g=food.kcal_per_100g,
        protein_per_100g=food.protein_per_100g,
        fat_per_100g=food.fat_per_100g,
        carbs_per_100g=food.carbs_per_100g,
        fiber_per_100g=food.fiber_per_100g,
        last_quantity_g=round(last_qty, 1) if last_qty is not None else None,
        preview_kcal=round(food.kcal_per_100g * factor, 1),
        preview_protein_g=round(food.protein_per_100g * factor, 1),
        preview_fat_g=round(food.fat_per_100g * factor, 1),
        preview_carbs_g=round(food.carbs_per_100g * factor, 1),
        times_logged=times_logged,
    )


def _build_grouped_recipe_item(
    recipe: Recipe,
    *,
    last_qty: float | None = None,
    times_logged: int = 0,
) -> GroupedFoodItem:
    portion_fields = _recipe_portion_fields(recipe)
    serving_weight = portion_fields["serving_weight_g"] or 100.0
    preview_qty = last_qty if (last_qty is not None and last_qty > 0) else serving_weight
    factor = preview_qty / 100.0
    return GroupedFoodItem(
        id=recipe.id,
        item_type="recipe",
        source="recipe",
        category=None,
        name=recipe.name,
        brand=None,
        stores=None,
        serving_size_g=serving_weight,
        serving_label="1 portion" if portion_fields["serving_weight_g"] else None,
        kcal_per_100g=recipe.kcal_per_100g,
        protein_per_100g=recipe.protein_per_100g,
        fat_per_100g=recipe.fat_per_100g,
        carbs_per_100g=recipe.carbs_per_100g,
        fiber_per_100g=0.0,
        last_quantity_g=round(last_qty, 1) if last_qty is not None else None,
        preview_kcal=round(recipe.kcal_per_100g * factor, 1),
        preview_protein_g=round(recipe.protein_per_100g * factor, 1),
        preview_fat_g=round(recipe.fat_per_100g * factor, 1),
        preview_carbs_g=round(recipe.carbs_per_100g * factor, 1),
        times_logged=times_logged,
        **portion_fields,
    )


@router.get("/search/grouped", response_model=GroupedFoodSearchResponse)
async def search_foods_grouped(
    q: str = Query(default="", description="Multi-token accent-insensitive search query"),
    scope: Literal["local", "off", "all"] = Query(default="all"),
    limit_per_group: int = Query(default=25, ge=1, le=50),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> GroupedFoodSearchResponse:
    """Two-phase categorized search: fast local PostgreSQL (history, custom, common) + async OpenFoodFacts."""
    query_text = q.strip()
    tokens = tokenize_search_query(query_text)
    if not tokens:
        empty = GroupedFoodSection(total=0, items=[])
        return GroupedFoodSearchResponse(
            query=query_text,
            scope=scope,
            history=empty if scope in ("local", "all") else None,
            custom=empty if scope in ("local", "all") else None,
            common=empty if scope in ("local", "all") else None,
            openfoodfacts=empty if scope in ("off", "all") else None,
        )

    norm_query = normalize_search_text(query_text)
    today = local_today()

    history_section: GroupedFoodSection | None = None
    custom_section: GroupedFoodSection | None = None
    common_section: GroupedFoodSection | None = None
    off_section: GroupedFoodSection | None = None

    food_last_qty: dict[UUID, float] = {}
    food_counts: dict[UUID, int] = {}
    recipe_last_qty: dict[UUID, float] = {}
    recipe_counts: dict[UUID, int] = {}

    if scope in ("local", "all"):
        # 1. History: single joinedload query over user's logged foods, recipes & quick-adds
        hist_res = await db.execute(
            select(FoodLog)
            .options(joinedload(FoodLog.food), joinedload(FoodLog.recipe))
            .where(
                FoodLog.user_id == current_user.id,
                FoodLog.logged_date <= today + timedelta(days=1),
                or_(
                    FoodLog.food_id.is_not(None),
                    FoodLog.recipe_id.is_not(None),
                    FoodLog.custom_name.is_not(None),
                ),
            )
            .order_by(
                FoodLog.logged_date.desc(),
                FoodLog.logged_time.desc(),
                FoodLog.created_at.desc(),
            )
            .limit(2000)
        )
        hist_logs = list(hist_res.scalars().all())

        seen_history: dict[tuple[str, UUID | str], tuple[FoodLog, int, datetime]] = {}
        for log in hist_logs:
            log_dt = datetime.combine(
                log.logged_date, log.logged_time, tzinfo=log.created_at.tzinfo
            )
            if log.food_id is not None:
                key: tuple[str, UUID | str] = ("food", log.food_id)
                food_counts[log.food_id] = food_counts.get(log.food_id, 0) + 1
                if log.food_id not in food_last_qty:
                    food_last_qty[log.food_id] = float(log.quantity_g)
            elif log.recipe_id is not None:
                key = ("recipe", log.recipe_id)
                recipe_counts[log.recipe_id] = recipe_counts.get(log.recipe_id, 0) + 1
                if log.recipe_id not in recipe_last_qty:
                    recipe_last_qty[log.recipe_id] = float(log.quantity_g)
            elif log.custom_name and log.custom_name.strip():
                norm_q = normalize_search_text(log.custom_name)
                if not norm_q:
                    continue
                key = ("quick", norm_q)
            else:
                continue

            if key not in seen_history:
                seen_history[key] = (log, 1, log_dt)
            else:
                prev_log, prev_cnt, prev_dt = seen_history[key]
                seen_history[key] = (prev_log, prev_cnt + 1, prev_dt)

        scored_history: list[tuple[float, datetime, str, GroupedFoodItem]] = []
        for (kind, _uid), (log, cnt, last_dt) in seen_history.items():
            if kind == "food" and log.food is not None:
                f = log.food
                if not can_access_food(
                    food_source=f.source.value,
                    food_household_id=f.household_id,
                    food_created_by_user_id=f.created_by_user_id,
                    user_household_id=current_user.household_id,
                    user_id=current_user.id,
                ):
                    continue
                n_name = normalize_search_text(f.name)
                n_extra = f"{normalize_search_text(f.brand)} {normalize_search_text(f.stores)}".strip()
                combined = f"{n_name} {n_extra}".strip()
                if not all(t in combined for t in tokens):
                    continue
                score = _score_text_match(norm_query, tokens, n_name, n_extra) + min(40.0, cnt * 4.0)
                item = _build_grouped_food_item(
                    f, last_qty=float(log.quantity_g), times_logged=cnt
                )
                scored_history.append((score, last_dt, n_name, item))
            elif kind == "recipe" and log.recipe is not None:
                r = log.recipe
                if not can_access_recipe(
                    recipe_household_id=r.household_id,
                    recipe_created_by_user_id=r.created_by_user_id,
                    user_household_id=current_user.household_id,
                    user_id=current_user.id,
                ):
                    continue
                n_name = normalize_search_text(r.name)
                n_extra = normalize_search_text(r.description)
                combined = f"{n_name} {n_extra}".strip()
                if not all(t in combined for t in tokens):
                    continue
                score = _score_text_match(norm_query, tokens, n_name, n_extra) + min(40.0, cnt * 4.0)
                item = _build_grouped_recipe_item(
                    r, last_qty=float(log.quantity_g), times_logged=cnt
                )
                scored_history.append((score, last_dt, n_name, item))
            elif kind == "quick" and log.custom_name:
                n_name = normalize_search_text(log.custom_name)
                if not all(t in n_name for t in tokens):
                    continue
                qty = float(log.quantity_g) if log.quantity_g > 0 else 0.0
                score = _score_text_match(norm_query, tokens, n_name) + min(40.0, cnt * 4.0)
                item = GroupedFoodItem(
                    id=log.id,
                    item_type="quick_add",
                    source="quick_add",
                    category=None,
                    name=log.custom_name.strip(),
                    brand=None,
                    stores=None,
                    serving_size_g=round(qty, 1),
                    serving_label="Ajout libre",
                    kcal_per_100g=round(log.kcal, 1),
                    protein_per_100g=round(log.protein_g, 1),
                    fat_per_100g=round(log.fat_g, 1),
                    carbs_per_100g=round(log.carbs_g, 1),
                    fiber_per_100g=0.0,
                    last_quantity_g=round(qty, 1),
                    preview_kcal=round(log.kcal, 1),
                    preview_protein_g=round(log.protein_g, 1),
                    preview_fat_g=round(log.fat_g, 1),
                    preview_carbs_g=round(log.carbs_g, 1),
                    times_logged=cnt,
                )
                scored_history.append((score, last_dt, n_name, item))

        scored_history.sort(key=lambda x: (-x[0], -x[1].timestamp(), x[2]))
        history_section = GroupedFoodSection(
            total=len(scored_history),
            items=[x[3] for x in scored_history[:limit_per_group]],
        )

        # 2. Custom foods & Recipes (strictly scoped to current user's household)
        food_token_filters = [
            or_(
                func.unaccent(Food.name).ilike(f"%{token}%"),
                func.unaccent(func.coalesce(Food.brand, "")).ilike(f"%{token}%"),
                func.unaccent(func.coalesce(Food.stores, "")).ilike(f"%{token}%"),
            )
            for token in tokens
        ]
        custom_foods_res = await db.execute(
            select(Food)
            .where(
                _custom_household_filter(current_user),
                and_(*food_token_filters),
            )
            .order_by(Food.name.asc())
            .limit(60)
        )
        custom_foods = list(custom_foods_res.scalars().all())

        recipe_token_filters = [
            or_(
                func.unaccent(Recipe.name).ilike(f"%{token}%"),
                func.unaccent(func.coalesce(Recipe.description, "")).ilike(f"%{token}%"),
            )
            for token in tokens
        ]
        recipes_res = await db.execute(
            select(Recipe)
            .where(
                _recipe_visibility_filter(current_user),
                and_(*recipe_token_filters),
            )
            .order_by(Recipe.name.asc())
            .limit(40)
        )
        matched_recipes = list(recipes_res.scalars().all())

        scored_custom: list[tuple[float, str, GroupedFoodItem]] = []
        for f in custom_foods:
            n_name = normalize_search_text(f.name)
            n_extra = f"{normalize_search_text(f.brand)} {normalize_search_text(f.stores)}".strip()
            score = _score_text_match(norm_query, tokens, n_name, n_extra) + min(
                25.0, food_counts.get(f.id, 0) * 3.0
            )
            scored_custom.append(
                (
                    score,
                    n_name,
                    _build_grouped_food_item(
                        f,
                        last_qty=food_last_qty.get(f.id),
                        times_logged=food_counts.get(f.id, 0),
                    ),
                )
            )
        for r in matched_recipes:
            n_name = normalize_search_text(r.name)
            n_extra = normalize_search_text(r.description)
            score = _score_text_match(norm_query, tokens, n_name, n_extra) + min(
                25.0, recipe_counts.get(r.id, 0) * 3.0
            )
            scored_custom.append(
                (
                    score,
                    n_name,
                    _build_grouped_recipe_item(
                        r,
                        last_qty=recipe_last_qty.get(r.id),
                        times_logged=recipe_counts.get(r.id, 0),
                    ),
                )
            )
        scored_custom.sort(key=lambda x: (-x[0], len(x[1]), x[1]))
        custom_section = GroupedFoodSection(
            total=len(scored_custom),
            items=[x[2] for x in scored_custom[:limit_per_group]],
        )

        # 3. Common (official Ciqual foods, global household_id IS NULL)
        common_res = await db.execute(
            select(Food)
            .where(
                Food.source == FoodSource.CIQUAL,
                Food.household_id.is_(None),
                and_(*food_token_filters),
            )
            .order_by(func.similarity(Food.name, query_text).desc(), Food.name.asc())
            .limit(60)
        )
        common_foods = list(common_res.scalars().all())
        scored_common: list[tuple[float, str, GroupedFoodItem]] = []
        for f in common_foods:
            n_name = normalize_search_text(f.name)
            score = _score_text_match(norm_query, tokens, n_name) + min(
                20.0, food_counts.get(f.id, 0) * 3.0
            )
            scored_common.append(
                (
                    score,
                    n_name,
                    _build_grouped_food_item(
                        f,
                        last_qty=food_last_qty.get(f.id),
                        times_logged=food_counts.get(f.id, 0),
                    ),
                )
            )
        scored_common.sort(key=lambda x: (-x[0], len(x[1]), x[1]))
        common_section = GroupedFoodSection(
            total=len(scored_common),
            items=[x[2] for x in scored_common[:limit_per_group]],
        )

    if scope in ("off", "all"):
        # 4. OpenFoodFacts: local cached OFF + live French OpenFoodFacts search
        off_token_filters = [
            or_(
                func.unaccent(Food.name).ilike(f"%{token}%"),
                func.unaccent(func.coalesce(Food.brand, "")).ilike(f"%{token}%"),
                func.unaccent(func.coalesce(Food.stores, "")).ilike(f"%{token}%"),
            )
            for token in tokens
        ]
        cached_off_res = await db.execute(
            select(Food)
            .where(
                Food.source == FoodSource.OFF,
                Food.household_id.is_(None),
                and_(*off_token_filters),
            )
            .order_by(func.similarity(Food.name, query_text).desc(), Food.name.asc())
            .limit(35)
        )
        cached_off = list(cached_off_res.scalars().all())
        live_off = await search_openfoodfacts_products(
            db,
            query=query_text,
            tokens=tokens,
            limit=limit_per_group,
        )

        merged_off: list[Food] = []
        seen_ids: set[UUID] = set()
        seen_ext: set[str] = set()
        for f in [*cached_off, *live_off]:
            if f.id in seen_ids:
                continue
            if f.external_id and f.external_id in seen_ext:
                continue
            seen_ids.add(f.id)
            if f.external_id:
                seen_ext.add(f.external_id)
            merged_off.append(f)

        if merged_off and not food_last_qty:
            off_ids = [f.id for f in merged_off]
            qty_res = await db.execute(
                select(FoodLog.food_id, FoodLog.quantity_g)
                .distinct(FoodLog.food_id)
                .where(
                    FoodLog.user_id == current_user.id,
                    FoodLog.food_id.in_(off_ids),
                )
                .order_by(
                    FoodLog.food_id,
                    FoodLog.logged_date.desc(),
                    FoodLog.logged_time.desc(),
                    FoodLog.created_at.desc(),
                )
            )
            for row in qty_res.all():
                if row[0] is not None and row[1] is not None:
                    food_last_qty[row[0]] = float(row[1])

        scored_off: list[tuple[float, str, GroupedFoodItem]] = []
        for f in merged_off:
            n_name = normalize_search_text(f.name)
            n_extra = f"{normalize_search_text(f.brand)} {normalize_search_text(f.stores)}".strip()
            score = _score_text_match(norm_query, tokens, n_name, n_extra)
            scored_off.append(
                (
                    score,
                    n_name,
                    _build_grouped_food_item(
                        f,
                        last_qty=food_last_qty.get(f.id),
                        times_logged=food_counts.get(f.id, 0),
                    ),
                )
            )
        scored_off.sort(key=lambda x: (-x[0], len(x[1]), x[1]))
        off_section = GroupedFoodSection(
            total=len(scored_off),
            items=[x[2] for x in scored_off[:limit_per_group]],
        )

    return GroupedFoodSearchResponse(
        query=query_text,
        scope=scope,
        history=history_section,
        custom=custom_section,
        common=common_section,
        openfoodfacts=off_section,
    )


@router.get("/custom", response_model=list[FoodResponse])
async def list_custom_foods(
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[Food]:
    """List all custom foods belonging strictly to the current user's household."""
    stmt = (
        select(Food)
        .where(_custom_household_filter(current_user))
        .order_by(Food.name.asc())
    )
    result = await db.execute(stmt)
    return list(result.scalars().all())


@router.post("/parse-label", response_model=NutritionLabelParseResponse)
async def parse_nutrition_label(
    request: Request,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> NutritionLabelParseResponse:
    """Analyze a nutrition label image (multipart upload or JSON base64) via Gemini Vision."""
    content_type = (request.headers.get("content-type") or "").lower()
    image_bytes: bytes = b""
    declared_mime: str | None = None

    if "multipart/form-data" in content_type:
        form = await request.form()
        upload = form.get("file") or form.get("image")
        if upload is None or not hasattr(upload, "read"):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Fichier image manquant (champ 'file').",
            )
        image_bytes = await upload.read()
        declared_mime = getattr(upload, "content_type", None)
    else:
        try:
            body = await request.json()
        except Exception as exc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Requête invalide : envoyez un fichier multipart ou un JSON avec image_base64.",
            ) from exc

        if not isinstance(body, dict) or not body.get("image_base64"):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Champ 'image_base64' requis.",
            )
        try:
            image_bytes, data_uri_mime = decode_base64_image(str(body["image_base64"]))
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=str(exc),
            ) from exc
        declared_mime = body.get("mime_type") or data_uri_mime

    if not image_bytes:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Image vide.",
        )
    if len(image_bytes) > MAX_LABEL_IMAGE_BYTES:
        raise HTTPException(
            status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
            detail="Image trop volumineuse (maximum 8 Mo).",
        )

    try:
        resolved_mime = detect_image_mime_type(image_bytes, declared_mime)
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(exc),
        ) from exc

    model_name = settings.GEMINI_VISION_MODEL
    await check_ai_quota(
        db,
        current_user,
        AI_FEATURE_LABEL_SCAN,
        model=model_name,
    )

    if not settings.GEMINI_API_KEY or not settings.GEMINI_API_KEY.strip():
        msg = "Service Vision IA non configuré (GEMINI_API_KEY absente)."
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_LABEL_SCAN,
            model=model_name,
            latency_ms=0,
            status=AI_STATUS_ERROR,
            error_message=msg,
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "vision_not_configured",
                "message": msg,
            },
        )

    usage_meta: dict[str, int | None] = {}
    t0 = time_mod.perf_counter()
    try:
        parsed = await parse_nutrition_label_with_gemini(
            image_bytes=image_bytes,
            mime_type=resolved_mime,
            api_key=settings.GEMINI_API_KEY,
            model=model_name,
            usage_out=usage_meta,
        )
    except LabelVisionNotConfiguredError as exc:
        latency_ms = int((time_mod.perf_counter() - t0) * 1000)
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_LABEL_SCAN,
            model=model_name,
            latency_ms=latency_ms,
            status=AI_STATUS_ERROR,
            error_message=str(exc),
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "vision_not_configured",
                "message": str(exc),
            },
        ) from exc
    except LabelVisionUpstreamError as exc:
        latency_ms = int((time_mod.perf_counter() - t0) * 1000)
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_LABEL_SCAN,
            model=model_name,
            latency_ms=latency_ms,
            status=AI_STATUS_ERROR,
            prompt_tokens=usage_meta.get("prompt_tokens"),
            response_tokens=usage_meta.get("response_tokens"),
            error_message=str(exc),
        )
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=str(exc),
        ) from exc
    except ValueError as exc:
        latency_ms = int((time_mod.perf_counter() - t0) * 1000)
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_LABEL_SCAN,
            model=model_name,
            latency_ms=latency_ms,
            status=AI_STATUS_ERROR,
            error_message=str(exc),
        )
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(exc),
        ) from exc

    latency_ms = int((time_mod.perf_counter() - t0) * 1000)
    await record_ai_usage(
        db,
        user_id=current_user.id,
        feature=AI_FEATURE_LABEL_SCAN,
        model=model_name,
        latency_ms=latency_ms,
        status=AI_STATUS_OK,
        prompt_tokens=usage_meta.get("prompt_tokens"),
        response_tokens=usage_meta.get("response_tokens"),
    )
    return NutritionLabelParseResponse(**parsed)


@router.post("/estimate-ai", response_model=MealAiEstimateResponse)
async def estimate_meal_ai(
    description: str | None = Form(default=None),
    image: UploadFile | None = File(default=None),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> MealAiEstimateResponse:
    """Estimate total meal nutrition from text description, photo, or both via Gemini AI."""
    clean_description = (description or "").strip() or None
    image_bytes: bytes | None = None
    resolved_mime: str | None = None

    if image is not None:
        raw_bytes = await image.read()
        if raw_bytes:
            if len(raw_bytes) > MAX_LABEL_IMAGE_BYTES:
                raise HTTPException(
                    status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                    detail="Image trop volumineuse (maximum 8 Mo).",
                )
            try:
                resolved_mime = detect_image_mime_type(raw_bytes, image.content_type)
            except ValueError as exc:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail=str(exc),
                ) from exc
            image_bytes = raw_bytes

    if clean_description is None and image_bytes is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Fournissez une description textuelle, une photo, ou les deux.",
        )

    model_name = settings.GEMINI_VISION_MODEL
    await check_ai_quota(
        db,
        current_user,
        AI_FEATURE_FOOD_ESTIMATE,
        model=model_name,
    )

    if not settings.GEMINI_API_KEY or not settings.GEMINI_API_KEY.strip():
        msg = "Service d'estimation IA non configuré (GEMINI_API_KEY absente)."
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_FOOD_ESTIMATE,
            model=model_name,
            latency_ms=0,
            status=AI_STATUS_ERROR,
            error_message=msg,
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "ai_not_configured",
                "message": msg,
            },
        )

    usage_meta: dict[str, int | None] = {}
    t0 = time_mod.perf_counter()
    try:
        estimated = await estimate_meal_with_gemini(
            description=clean_description,
            image_bytes=image_bytes,
            mime_type=resolved_mime,
            api_key=settings.GEMINI_API_KEY,
            model=model_name,
            usage_out=usage_meta,
        )
    except MealAiNotConfiguredError as exc:
        latency_ms = int((time_mod.perf_counter() - t0) * 1000)
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_FOOD_ESTIMATE,
            model=model_name,
            latency_ms=latency_ms,
            status=AI_STATUS_ERROR,
            error_message=str(exc),
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "ai_not_configured",
                "message": str(exc),
            },
        ) from exc
    except MealAiUpstreamError as exc:
        latency_ms = int((time_mod.perf_counter() - t0) * 1000)
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_FOOD_ESTIMATE,
            model=model_name,
            latency_ms=latency_ms,
            status=AI_STATUS_ERROR,
            prompt_tokens=usage_meta.get("prompt_tokens"),
            response_tokens=usage_meta.get("response_tokens"),
            error_message=str(exc),
        )
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=str(exc),
        ) from exc
    except ValueError as exc:
        latency_ms = int((time_mod.perf_counter() - t0) * 1000)
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_FOOD_ESTIMATE,
            model=model_name,
            latency_ms=latency_ms,
            status=AI_STATUS_ERROR,
            error_message=str(exc),
        )
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(exc),
        ) from exc

    latency_ms = int((time_mod.perf_counter() - t0) * 1000)
    await record_ai_usage(
        db,
        user_id=current_user.id,
        feature=AI_FEATURE_FOOD_ESTIMATE,
        model=model_name,
        latency_ms=latency_ms,
        status=AI_STATUS_OK,
        prompt_tokens=usage_meta.get("prompt_tokens"),
        response_tokens=usage_meta.get("response_tokens"),
    )
    return MealAiEstimateResponse(**estimated)


@router.get("/barcode/{barcode}", response_model=FoodResponse)
async def get_food_by_barcode(
    barcode: str,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> Food:
    """Lookup food by EAN barcode prioritizing the household's custom food over global OFF."""
    return await get_or_fetch_food_by_barcode(
        db,
        barcode,
        household_id=current_user.household_id,
        user_id=current_user.id,
    )


@router.post("", response_model=FoodResponse, status_code=status.HTTP_201_CREATED)
@router.post("/custom", response_model=FoodResponse, status_code=status.HTTP_201_CREATED)
async def create_custom_food(
    payload: FoodCreate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> Food:
    """Create or upsert (by barcode) a custom food scoped to the current user's household."""
    raw_ext = (
        payload.external_id
        if payload.external_id is not None
        else payload.barcode
    )
    try:
        clean_ext = normalize_custom_barcode(raw_ext)
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=str(exc),
        ) from exc
    try:
        norm_serving_g, norm_serving_label = normalize_serving_input(
            payload.serving_size_g, payload.serving_label
        )
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=str(exc),
        ) from exc

    if clean_ext:
        existing_res = await db.execute(
            select(Food)
            .where(
                _custom_household_filter(current_user),
                Food.external_id == clean_ext,
            )
            .limit(1)
        )
        existing = existing_res.scalar_one_or_none()
        if existing is not None:
            existing.name = payload.name.strip()
            existing.brand = payload.brand.strip() if payload.brand else None
            existing.stores = payload.stores.strip() if payload.stores else None
            existing.serving_size_g = norm_serving_g
            existing.serving_label = norm_serving_label
            existing.kcal_per_100g = payload.kcal_per_100g
            existing.protein_per_100g = payload.protein_per_100g
            existing.fat_per_100g = payload.fat_per_100g
            existing.carbs_per_100g = payload.carbs_per_100g
            existing.fiber_per_100g = payload.fiber_per_100g
            await db.commit()
            await db.refresh(existing)
            return existing

    food = Food(
        source=FoodSource.CUSTOM,
        external_id=clean_ext,
        name=payload.name.strip(),
        brand=payload.brand.strip() if payload.brand else None,
        stores=payload.stores.strip() if payload.stores else None,
        serving_size_g=norm_serving_g,
        serving_label=norm_serving_label,
        kcal_per_100g=payload.kcal_per_100g,
        protein_per_100g=payload.protein_per_100g,
        fat_per_100g=payload.fat_per_100g,
        carbs_per_100g=payload.carbs_per_100g,
        fiber_per_100g=payload.fiber_per_100g,
        created_by_user_id=current_user.id,
        household_id=current_user.household_id,
    )
    db.add(food)
    await db.commit()
    await db.refresh(food)
    return food


async def _get_owned_custom_food(
    db: AsyncSession,
    food_id: UUID,
    user: User,
) -> Food:
    result = await db.execute(select(Food).where(Food.id == food_id))
    food = result.scalar_one_or_none()
    if food is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Aliment introuvable",
        )
    if not can_manage_custom_food(
        food_source=food.source.value,
        food_household_id=food.household_id,
        food_created_by_user_id=food.created_by_user_id,
        user_household_id=user.household_id,
        user_id=user.id,
    ):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Seuls les aliments personnalisés de votre foyer peuvent être modifiés ou supprimés",
        )
    return food


@router.patch("/{food_id}/serving", response_model=FoodResponse)
async def update_food_serving(
    food_id: UUID,
    payload: FoodServingUpdate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> Food:
    """Set, update, or clear the default serving size and label on an accessible food."""
    result = await db.execute(select(Food).where(Food.id == food_id))
    food = result.scalar_one_or_none()
    if food is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Aliment introuvable",
        )
    if not can_access_food(
        food_source=food.source.value,
        food_household_id=food.household_id,
        food_created_by_user_id=food.created_by_user_id,
        user_household_id=current_user.household_id,
        user_id=current_user.id,
    ):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Accès refusé à cet aliment d'un autre foyer",
        )

    try:
        norm_g, norm_label = normalize_serving_input(
            payload.serving_size_g, payload.serving_label
        )
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=str(exc),
        ) from exc

    food.serving_size_g = norm_g
    food.serving_label = norm_label
    await db.commit()
    await db.refresh(food)
    return food


async def _validate_and_check_barcode_conflict(
    db: AsyncSession,
    raw_barcode: str | None,
    *,
    current_food_id: UUID,
    user: User,
) -> str | None:
    try:
        clean_barcode = normalize_custom_barcode(raw_barcode)
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=str(exc),
        ) from exc

    if clean_barcode is not None:
        dup_res = await db.execute(
            select(Food.id)
            .where(
                _custom_household_filter(user),
                Food.external_id == clean_barcode,
                Food.id != current_food_id,
            )
            .limit(1)
        )
        if dup_res.scalar_one_or_none() is not None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=ERR_DUPLICATE_HOUSEHOLD_BARCODE,
            )
    return clean_barcode


@router.put("/{food_id}", response_model=FoodResponse)
@router.patch("/{food_id}", response_model=FoodResponse)
async def update_custom_food(
    food_id: UUID,
    payload: FoodUpdate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> Food:
    """Update a custom food belonging to the current user's household (including barcode)."""
    food = await _get_owned_custom_food(db, food_id, current_user)
    updates = payload.model_dump(exclude_unset=True)
    serving_touched = "serving_size_g" in updates or "serving_label" in updates
    barcode_touched = "external_id" in updates or "barcode" in updates

    if barcode_touched:
        raw_barcode = (
            updates["external_id"]
            if "external_id" in updates
            else updates.get("barcode")
        )
        food.external_id = await _validate_and_check_barcode_conflict(
            db,
            raw_barcode,
            current_food_id=food.id,
            user=current_user,
        )

    for field, value in updates.items():
        if field in ("serving_size_g", "serving_label", "external_id", "barcode"):
            continue
        if isinstance(value, str):
            value = value.strip() or None
        setattr(food, field, value)

    if serving_touched:
        next_size = (
            updates["serving_size_g"]
            if "serving_size_g" in updates
            else food.serving_size_g
        )
        next_label = (
            updates["serving_label"]
            if "serving_label" in updates
            else food.serving_label
        )
        try:
            norm_g, norm_label = normalize_serving_input(next_size, next_label)
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail=str(exc),
            ) from exc
        food.serving_size_g = norm_g
        food.serving_label = norm_label

    await db.commit()
    await db.refresh(food)
    return food


@router.delete("/{food_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_custom_food(
    food_id: UUID,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> Response:
    """Delete a custom food belonging to the current user's household."""
    food = await _get_owned_custom_food(db, food_id, current_user)
    used_in_recipe_res = await db.execute(
        select(RecipeIngredient.id)
        .where(RecipeIngredient.food_id == food.id)
        .limit(1)
    )
    if used_in_recipe_res.scalar_one_or_none() is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Cet aliment est utilisé dans une recette du foyer. Retirez-le d'abord de la recette.",
        )
    await db.delete(food)
    await db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post("/{food_id}/customize", response_model=FoodResponse)
async def customize_food(
    food_id: UUID,
    payload: FoodCustomizeRequest,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> Food:
    """Update a household custom food or create a household custom override preserving external_id."""
    result = await db.execute(select(Food).where(Food.id == food_id))
    food = result.scalar_one_or_none()
    if food is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Aliment introuvable",
        )

    if food.source == FoodSource.CUSTOM:
        if not can_manage_custom_food(
            food_source=food.source.value,
            food_household_id=food.household_id,
            food_created_by_user_id=food.created_by_user_id,
            user_household_id=current_user.household_id,
            user_id=current_user.id,
        ):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Accès refusé à cet aliment d'un autre foyer",
            )
        updates = payload.model_dump(exclude_unset=True)
        serving_touched = "serving_size_g" in updates or "serving_label" in updates
        barcode_touched = "external_id" in updates or "barcode" in updates
        if barcode_touched:
            raw_barcode = (
                updates["external_id"]
                if "external_id" in updates
                else updates.get("barcode")
            )
            food.external_id = await _validate_and_check_barcode_conflict(
                db,
                raw_barcode,
                current_food_id=food.id,
                user=current_user,
            )
        for field, value in updates.items():
            if field in ("serving_size_g", "serving_label", "external_id", "barcode"):
                continue
            if isinstance(value, str):
                value = value.strip() or None
            setattr(food, field, value)
        if serving_touched:
            next_size = (
                updates["serving_size_g"]
                if "serving_size_g" in updates
                else food.serving_size_g
            )
            next_label = (
                updates["serving_label"]
                if "serving_label" in updates
                else food.serving_label
            )
            try:
                norm_g, norm_label = normalize_serving_input(next_size, next_label)
            except ValueError as exc:
                raise HTTPException(
                    status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                    detail=str(exc),
                ) from exc
            food.serving_size_g = norm_g
            food.serving_label = norm_label
        await db.commit()
        await db.refresh(food)
        return food

    fields_set = payload.model_fields_set
    serving_provided = "serving_size_g" in fields_set or "serving_label" in fields_set
    next_serving_size = (
        payload.serving_size_g if "serving_size_g" in fields_set else food.serving_size_g
    )
    next_serving_label = (
        payload.serving_label if "serving_label" in fields_set else food.serving_label
    )
    if serving_provided:
        try:
            resolved_serving_g, resolved_serving_label = normalize_serving_input(
                next_serving_size, next_serving_label
            )
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail=str(exc),
            ) from exc
    else:
        resolved_serving_g = food.serving_size_g
        resolved_serving_label = food.serving_label

    clean_ext = food.external_id.strip().replace(" ", "") if food.external_id else None
    if clean_ext:
        existing_res = await db.execute(
            select(Food)
            .where(
                _custom_household_filter(current_user),
                Food.external_id == clean_ext,
            )
            .limit(1)
        )
        existing_custom = existing_res.scalar_one_or_none()
        if existing_custom is not None:
            existing_custom.name = payload.name.strip() if payload.name else food.name
            if payload.brand is not None:
                existing_custom.brand = payload.brand.strip() or None
            if payload.stores is not None:
                existing_custom.stores = payload.stores.strip() or None
            if serving_provided:
                existing_custom.serving_size_g = resolved_serving_g
                existing_custom.serving_label = resolved_serving_label
            if payload.kcal_per_100g is not None:
                existing_custom.kcal_per_100g = payload.kcal_per_100g
            if payload.protein_per_100g is not None:
                existing_custom.protein_per_100g = payload.protein_per_100g
            if payload.fat_per_100g is not None:
                existing_custom.fat_per_100g = payload.fat_per_100g
            if payload.carbs_per_100g is not None:
                existing_custom.carbs_per_100g = payload.carbs_per_100g
            if payload.fiber_per_100g is not None:
                existing_custom.fiber_per_100g = payload.fiber_per_100g
            await db.commit()
            await db.refresh(existing_custom)
            return existing_custom

    customized = Food(
        source=FoodSource.CUSTOM,
        external_id=clean_ext,
        name=payload.name.strip() if payload.name else food.name,
        brand=(
            payload.brand.strip() or None
            if payload.brand is not None
            else food.brand
        ),
        stores=(
            payload.stores.strip() or None
            if payload.stores is not None
            else food.stores
        ),
        serving_size_g=resolved_serving_g,
        serving_label=resolved_serving_label,
        kcal_per_100g=(
            payload.kcal_per_100g
            if payload.kcal_per_100g is not None
            else food.kcal_per_100g
        ),
        protein_per_100g=(
            payload.protein_per_100g
            if payload.protein_per_100g is not None
            else food.protein_per_100g
        ),
        fat_per_100g=(
            payload.fat_per_100g
            if payload.fat_per_100g is not None
            else food.fat_per_100g
        ),
        carbs_per_100g=(
            payload.carbs_per_100g
            if payload.carbs_per_100g is not None
            else food.carbs_per_100g
        ),
        fiber_per_100g=(
            payload.fiber_per_100g
            if payload.fiber_per_100g is not None
            else food.fiber_per_100g
        ),
        created_by_user_id=current_user.id,
        household_id=current_user.household_id,
    )
    db.add(customized)
    await db.commit()
    await db.refresh(customized)
    return customized
