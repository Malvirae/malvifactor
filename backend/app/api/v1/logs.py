from datetime import date
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from sqlalchemy import delete, func, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import joinedload

from app.api.deps import get_current_user
from app.api.v1.profile import _get_or_create_profile
from app.core.database import get_db
from app.core.timezone import APP_TZ, local_today
from app.models.food import Food, FoodSource, Recipe
from app.models.tracking import FoodLog
from app.models.user import User
from app.services.access_control import can_access_food, can_access_recipe
from app.services.food_log_scaling import resolve_free_log_update
from app.services.household_log_sharing import (
    HouseholdMemberBrief,
    build_household_copy_specs,
    filter_active_household_recipients,
    resolve_added_by_name,
    resolve_slot_bounds,
)
from app.services.tdee_engine import get_targets_for_date, refresh_profile_daily_tdee
from app.schemas.logs import (
    DayLogsResponse,
    DaySummaryItem,
    FoodLogBatchCreateRequest,
    FoodLogBatchCreateResponse,
    FoodLogBatchDeleteRequest,
    FoodLogBatchDeleteResponse,
    FoodLogCopyRequest,
    FoodLogCreate,
    FoodLogItem,
    FoodLogMoveRequest,
    FoodLogShareHouseholdResponse,
    FoodLogShareSlotHouseholdRequest,
    FoodLogUpdate,
    MacroSummary,
)

router = APIRouter(prefix="/logs", tags=["logs"])


def _serialize_log_item(
    log: FoodLog,
    food: Food | None,
    recipe: Recipe | None,
    *,
    added_by_user: User | None = None,
    shared_with_names: list[str] | None = None,
) -> FoodLogItem:
    if food is not None:
        display_name = food.name
        brand = food.brand
        stores = food.stores
        source = "openfoodfacts" if food.source == FoodSource.OFF else food.source.value
        category = None
    elif recipe is not None:
        display_name = recipe.name
        brand = None
        stores = None
        source = "recipe"
        category = None
    else:
        display_name = log.custom_name or "Ajout rapide"
        brand = None
        stores = None
        source = "quick_add"
        category = None

    recipe_servings: float | None = None
    recipe_total_weight_g: float | None = None
    recipe_serving_weight_g: float | None = None
    if recipe is not None:
        recipe_servings = float(recipe.servings_count) if recipe.servings_count else None
        recipe_total_weight_g = float(recipe.total_weight_g)
        if recipe_servings and recipe_servings > 0:
            recipe_serving_weight_g = round(recipe.total_weight_g / recipe_servings, 1)

    added_by_name = resolve_added_by_name(
        added_by_user_id=log.added_by_user_id,
        owner_user_id=log.user_id,
        added_by_display_name=(
            added_by_user.display_name if added_by_user is not None else None
        ),
    )

    return FoodLogItem(
        id=log.id,
        logged_date=log.logged_date,
        logged_time=log.logged_time,
        food_id=log.food_id,
        recipe_id=log.recipe_id,
        custom_name=log.custom_name,
        display_name=display_name,
        brand=brand,
        stores=stores,
        source=source,
        category=category,
        quantity_g=log.quantity_g,
        kcal=log.kcal,
        protein_g=log.protein_g,
        fat_g=log.fat_g,
        carbs_g=log.carbs_g,
        created_at=log.created_at,
        serving_size_g=food.serving_size_g if food is not None else None,
        serving_label=food.serving_label if food is not None else None,
        recipe_servings=recipe_servings,
        recipe_total_weight_g=recipe_total_weight_g,
        recipe_serving_weight_g=recipe_serving_weight_g,
        added_by_name=added_by_name,
        shared_with_names=list(shared_with_names or []),
    )


async def _load_active_household_recipients(
    db: AsyncSession,
    current_user: User,
) -> tuple[list[HouseholdMemberBrief], list[User]]:
    """Load other active users in the exact same household."""
    if current_user.household_id is None:
        return [], []
    res = await db.execute(
        select(User).where(
            User.household_id == current_user.household_id,
            User.is_active.is_(True),
            User.id != current_user.id,
        )
    )
    users = list(res.scalars().all())
    recipients = filter_active_household_recipients(
        users,
        actor_user_id=current_user.id,
        actor_household_id=current_user.household_id,
    )
    users_by_id = {u.id: u for u in users}
    ordered_users = [users_by_id[r.id] for r in recipients if r.id in users_by_id]
    return recipients, ordered_users


def _enqueue_household_copies(
    db: AsyncSession,
    source_logs: list[FoodLog],
    *,
    actor_user_id: UUID,
    recipients: list[HouseholdMemberBrief],
) -> list[FoodLog]:
    """Create independent FoodLog copies for each active household recipient."""
    specs = build_household_copy_specs(
        source_logs,
        actor_user_id=actor_user_id,
        recipients=recipients,
    )
    copies: list[FoodLog] = []
    for spec in specs:
        copy_row = FoodLog(
            user_id=spec.user_id,
            added_by_user_id=spec.added_by_user_id,
            logged_date=spec.logged_date,
            logged_time=spec.logged_time,
            food_id=spec.food_id,
            recipe_id=spec.recipe_id,
            custom_name=spec.custom_name,
            quantity_g=spec.quantity_g,
            kcal=spec.kcal,
            protein_g=spec.protein_g,
            fat_g=spec.fat_g,
            carbs_g=spec.carbs_g,
        )
        db.add(copy_row)
        copies.append(copy_row)
    return copies


async def _refresh_recipients_tdee_if_past(
    db: AsyncSession,
    recipient_users: list[User],
    target_date: date,
) -> None:
    if not recipient_users or target_date >= local_today():
        return
    for recipient_user in recipient_users:
        recipient_profile = await _get_or_create_profile(db, recipient_user)
        await refresh_profile_daily_tdee(db, recipient_profile, commit=True)


async def _load_enriched_logs(
    db: AsyncSession,
    logs: list[FoodLog],
) -> list[FoodLogItem]:
    food_ids = list({log.food_id for log in logs if log.food_id is not None})
    recipe_ids = list({log.recipe_id for log in logs if log.recipe_id is not None})
    author_ids = list(
        {log.added_by_user_id for log in logs if log.added_by_user_id is not None}
    )

    foods_map: dict[UUID, Food] = {}
    if food_ids:
        res = await db.execute(select(Food).where(Food.id.in_(food_ids)))
        foods_map = {f.id: f for f in res.scalars().all()}

    recipes_map: dict[UUID, Recipe] = {}
    if recipe_ids:
        res = await db.execute(select(Recipe).where(Recipe.id.in_(recipe_ids)))
        recipes_map = {r.id: r for r in res.scalars().all()}

    authors_map: dict[UUID, User] = {}
    if author_ids:
        res = await db.execute(select(User).where(User.id.in_(author_ids)))
        authors_map = {u.id: u for u in res.scalars().all()}

    return [
        _serialize_log_item(
            log,
            foods_map.get(log.food_id) if log.food_id else None,
            recipes_map.get(log.recipe_id) if log.recipe_id else None,
            added_by_user=(
                authors_map.get(log.added_by_user_id)
                if log.added_by_user_id
                else None
            ),
        )
        for log in logs
    ]


@router.get("/day/{target_date}", response_model=DayLogsResponse)
async def get_day_logs(
    target_date: date,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> DayLogsResponse:
    """Return chronological food timeline and macro totals/targets/remaining for a day."""
    stmt = (
        select(FoodLog)
        .options(
            joinedload(FoodLog.food),
            joinedload(FoodLog.recipe),
            joinedload(FoodLog.added_by_user),
        )
        .where(
            FoodLog.user_id == current_user.id,
            FoodLog.logged_date == target_date,
        )
        .order_by(FoodLog.logged_time.asc(), FoodLog.created_at.asc())
    )
    result = await db.execute(stmt)
    logs = list(result.scalars().all())
    entries = [
        _serialize_log_item(
            log,
            log.food,
            log.recipe,
            added_by_user=log.added_by_user,
        )
        for log in logs
    ]

    total_kcal = round(sum(e.kcal for e in entries), 1)
    total_protein = round(sum(e.protein_g for e in entries), 1)
    total_fat = round(sum(e.fat_g for e in entries), 1)
    total_carbs = round(sum(e.carbs_g for e in entries), 1)

    profile = await _get_or_create_profile(db, current_user)
    date_targets = await get_targets_for_date(
        db, current_user.id, target_date, profile
    )
    totals = MacroSummary(
        kcal=total_kcal,
        protein_g=total_protein,
        fat_g=total_fat,
        carbs_g=total_carbs,
    )
    targets = MacroSummary(
        kcal=round(date_targets.calorie_target, 1),
        protein_g=round(date_targets.protein_g, 1),
        fat_g=round(date_targets.fat_g, 1),
        carbs_g=round(date_targets.carbs_g, 1),
    )
    remaining = MacroSummary(
        kcal=round(targets.kcal - totals.kcal, 1),
        protein_g=round(targets.protein_g - totals.protein_g, 1),
        fat_g=round(targets.fat_g - totals.fat_g, 1),
        carbs_g=round(targets.carbs_g - totals.carbs_g, 1),
    )
    return DayLogsResponse(
        date=target_date,
        entries=entries,
        totals=totals,
        targets=targets,
        remaining=remaining,
    )


@router.post("", response_model=FoodLogItem, status_code=status.HTTP_201_CREATED)
async def create_food_log(
    payload: FoodLogCreate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> FoodLogItem:
    """Log food intake from a food item, recipe, or free quick-add."""
    food: Food | None = None
    recipe: Recipe | None = None

    if payload.food_id is not None:
        res = await db.execute(select(Food).where(Food.id == payload.food_id))
        food = res.scalar_one_or_none()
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
        qty = payload.quantity_g or 100.0
        factor = qty / 100.0
        kcal = round(food.kcal_per_100g * factor, 2)
        protein_g = round(food.protein_per_100g * factor, 2)
        fat_g = round(food.fat_per_100g * factor, 2)
        carbs_g = round(food.carbs_per_100g * factor, 2)
    elif payload.recipe_id is not None:
        res = await db.execute(select(Recipe).where(Recipe.id == payload.recipe_id))
        recipe = res.scalar_one_or_none()
        if recipe is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Recette introuvable",
            )
        if not can_access_recipe(
            recipe_household_id=recipe.household_id,
            recipe_created_by_user_id=recipe.created_by_user_id,
            user_household_id=current_user.household_id,
            user_id=current_user.id,
        ):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Accès refusé à cette recette d'un autre foyer",
            )
        qty = payload.quantity_g or 100.0
        factor = qty / 100.0
        kcal = round(recipe.kcal_per_100g * factor, 2)
        protein_g = round(recipe.protein_per_100g * factor, 2)
        fat_g = round(recipe.fat_per_100g * factor, 2)
        carbs_g = round(recipe.carbs_per_100g * factor, 2)
    else:
        qty = (
            payload.quantity_g
            if (payload.quantity_g is not None and payload.quantity_g > 0.0)
            else 0.0
        )
        kcal = round(payload.kcal or 0.0, 2)
        protein_g = round(payload.protein_g or 0.0, 2)
        fat_g = round(payload.fat_g or 0.0, 2)
        carbs_g = round(payload.carbs_g or 0.0, 2)

    log = FoodLog(
        user_id=current_user.id,
        added_by_user_id=None,
        logged_date=payload.logged_date,
        logged_time=payload.logged_time,
        food_id=payload.food_id,
        recipe_id=payload.recipe_id,
        custom_name=payload.custom_name.strip() if payload.custom_name else None,
        quantity_g=qty,
        kcal=kcal,
        protein_g=protein_g,
        fat_g=fat_g,
        carbs_g=carbs_g,
    )
    db.add(log)

    shared_with_names: list[str] = []
    recipient_users: list[User] = []
    if payload.share_with_household and current_user.household_id is not None:
        recipients, recipient_users = await _load_active_household_recipients(
            db, current_user
        )
        if recipients:
            _enqueue_household_copies(
                db,
                [log],
                actor_user_id=current_user.id,
                recipients=recipients,
            )
            shared_with_names = [r.display_name for r in recipients]

    await db.commit()
    await db.refresh(log)
    if log.logged_date < local_today():
        profile = await _get_or_create_profile(db, current_user)
        await refresh_profile_daily_tdee(db, profile, commit=True)
        await _refresh_recipients_tdee_if_past(db, recipient_users, log.logged_date)
    return _serialize_log_item(
        log,
        food,
        recipe,
        shared_with_names=shared_with_names,
    )


@router.post(
    "/batch",
    response_model=FoodLogBatchCreateResponse,
    status_code=status.HTTP_201_CREATED,
)
async def batch_create_food_logs(
    payload: FoodLogBatchCreateRequest,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> FoodLogBatchCreateResponse:
    """Atomically insert a meal basket of food/recipe/free log items in one transaction."""
    food_ids = list({item.food_id for item in payload.items if item.food_id is not None})
    recipe_ids = list({item.recipe_id for item in payload.items if item.recipe_id is not None})

    foods_map: dict[UUID, Food] = {}
    if food_ids:
        res = await db.execute(select(Food).where(Food.id.in_(food_ids)))
        foods_map = {f.id: f for f in res.scalars().all()}
        for fid in food_ids:
            f = foods_map.get(fid)
            if f is None:
                raise HTTPException(
                    status_code=status.HTTP_404_NOT_FOUND,
                    detail="Aliment introuvable",
                )
            if not can_access_food(
                food_source=f.source.value,
                food_household_id=f.household_id,
                food_created_by_user_id=f.created_by_user_id,
                user_household_id=current_user.household_id,
                user_id=current_user.id,
            ):
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail="Accès refusé à cet aliment d'un autre foyer",
                )

    recipes_map: dict[UUID, Recipe] = {}
    if recipe_ids:
        res = await db.execute(select(Recipe).where(Recipe.id.in_(recipe_ids)))
        recipes_map = {r.id: r for r in res.scalars().all()}
        for rid in recipe_ids:
            r = recipes_map.get(rid)
            if r is None:
                raise HTTPException(
                    status_code=status.HTTP_404_NOT_FOUND,
                    detail="Recette introuvable",
                )
            if not can_access_recipe(
                recipe_household_id=r.household_id,
                recipe_created_by_user_id=r.created_by_user_id,
                user_household_id=current_user.household_id,
                user_id=current_user.id,
            ):
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail="Accès refusé à cette recette d'un autre foyer",
                )

    created_logs: list[FoodLog] = []
    for item in payload.items:
        if item.food_id is not None:
            food = foods_map[item.food_id]
            qty = item.quantity_g or 100.0
            factor = qty / 100.0
            kcal = round(food.kcal_per_100g * factor, 2)
            protein_g = round(food.protein_per_100g * factor, 2)
            fat_g = round(food.fat_per_100g * factor, 2)
            carbs_g = round(food.carbs_per_100g * factor, 2)
        elif item.recipe_id is not None:
            recipe = recipes_map[item.recipe_id]
            qty = item.quantity_g or 100.0
            factor = qty / 100.0
            kcal = round(recipe.kcal_per_100g * factor, 2)
            protein_g = round(recipe.protein_per_100g * factor, 2)
            fat_g = round(recipe.fat_per_100g * factor, 2)
            carbs_g = round(recipe.carbs_per_100g * factor, 2)
        else:
            qty = (
                item.quantity_g
                if (item.quantity_g is not None and item.quantity_g > 0.0)
                else 0.0
            )
            kcal = round(item.kcal or 0.0, 2)
            protein_g = round(item.protein_g or 0.0, 2)
            fat_g = round(item.fat_g or 0.0, 2)
            carbs_g = round(item.carbs_g or 0.0, 2)

        log = FoodLog(
            user_id=current_user.id,
            added_by_user_id=None,
            logged_date=payload.logged_date,
            logged_time=payload.logged_time,
            food_id=item.food_id,
            recipe_id=item.recipe_id,
            custom_name=item.custom_name.strip() if item.custom_name else None,
            quantity_g=qty,
            kcal=kcal,
            protein_g=protein_g,
            fat_g=fat_g,
            carbs_g=carbs_g,
        )
        db.add(log)
        created_logs.append(log)

    shared_with_names: list[str] = []
    recipient_users: list[User] = []
    if payload.share_with_household and current_user.household_id is not None:
        recipients, recipient_users = await _load_active_household_recipients(
            db, current_user
        )
        if recipients:
            _enqueue_household_copies(
                db,
                created_logs,
                actor_user_id=current_user.id,
                recipients=recipients,
            )
            shared_with_names = [r.display_name for r in recipients]

    await db.commit()
    for log in created_logs:
        await db.refresh(log)

    if payload.logged_date < local_today():
        profile = await _get_or_create_profile(db, current_user)
        await refresh_profile_daily_tdee(db, profile, commit=True)
        await _refresh_recipients_tdee_if_past(
            db, recipient_users, payload.logged_date
        )

    totals_res = await db.execute(
        select(
            func.sum(FoodLog.kcal),
            func.sum(FoodLog.protein_g),
            func.sum(FoodLog.fat_g),
            func.sum(FoodLog.carbs_g),
        ).where(
            FoodLog.user_id == current_user.id,
            FoodLog.logged_date == payload.logged_date,
        )
    )
    row = totals_res.one()
    totals = MacroSummary(
        kcal=round(float(row[0] or 0.0), 1),
        protein_g=round(float(row[1] or 0.0), 1),
        fat_g=round(float(row[2] or 0.0), 1),
        carbs_g=round(float(row[3] or 0.0), 1),
    )

    entries = await _load_enriched_logs(db, created_logs)
    return FoodLogBatchCreateResponse(
        created_entries=entries,
        totals=totals,
        shared_with_names=shared_with_names,
    )


@router.post(
    "/share-slot-household",
    response_model=FoodLogShareHouseholdResponse,
    status_code=status.HTTP_201_CREATED,
)
async def share_slot_with_household(
    payload: FoodLogShareSlotHouseholdRequest,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> FoodLogShareHouseholdResponse:
    """Duplicate all of the current user's food logs in a meal time slot to active household members."""
    try:
        target_date, start_time, end_time = resolve_slot_bounds(
            logged_at=payload.logged_at,
            window_minutes=payload.window_minutes,
            logged_date=payload.logged_date,
            slot_hour=payload.slot_hour,
            local_dt_converter=lambda dt: dt.astimezone(APP_TZ),
        )
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=str(exc),
        ) from exc

    res = await db.execute(
        select(FoodLog)
        .where(
            FoodLog.user_id == current_user.id,
            FoodLog.logged_date == target_date,
            FoodLog.logged_time >= start_time,
            FoodLog.logged_time <= end_time,
        )
        .order_by(FoodLog.logged_time.asc(), FoodLog.created_at.asc())
    )
    source_logs = list(res.scalars().all())
    if not source_logs:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Aucun aliment trouvé dans ce créneau.",
        )

    recipients, recipient_users = await _load_active_household_recipients(
        db, current_user
    )
    if not recipients:
        return FoodLogShareHouseholdResponse(copied_count=0, shared_with_names=[])

    copies = _enqueue_household_copies(
        db,
        source_logs,
        actor_user_id=current_user.id,
        recipients=recipients,
    )
    await db.commit()
    await _refresh_recipients_tdee_if_past(db, recipient_users, target_date)

    return FoodLogShareHouseholdResponse(
        copied_count=len(copies),
        shared_with_names=[r.display_name for r in recipients],
    )


@router.post(
    "/{log_id}/share-household",
    response_model=FoodLogShareHouseholdResponse,
    status_code=status.HTTP_201_CREATED,
)
async def share_log_with_household(
    log_id: UUID,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> FoodLogShareHouseholdResponse:
    """Duplicate a single food log owned by current_user to all other active household members."""
    res = await db.execute(
        select(FoodLog).where(
            FoodLog.id == log_id,
            FoodLog.user_id == current_user.id,
        )
    )
    source_log = res.scalar_one_or_none()
    if source_log is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Entrée introuvable.",
        )

    recipients, recipient_users = await _load_active_household_recipients(
        db, current_user
    )
    if not recipients:
        return FoodLogShareHouseholdResponse(copied_count=0, shared_with_names=[])

    copies = _enqueue_household_copies(
        db,
        [source_log],
        actor_user_id=current_user.id,
        recipients=recipients,
    )
    await db.commit()
    await _refresh_recipients_tdee_if_past(
        db, recipient_users, source_log.logged_date
    )

    return FoodLogShareHouseholdResponse(
        copied_count=len(copies),
        shared_with_names=[r.display_name for r in recipients],
    )


async def _get_owned_log(
    db: AsyncSession,
    log_id: UUID,
    user_id: UUID,
) -> FoodLog:
    res = await db.execute(select(FoodLog).where(FoodLog.id == log_id))
    log = res.scalar_one_or_none()
    if log is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Entrée introuvable",
        )
    if log.user_id != user_id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Accès refusé à cette entrée",
        )
    return log


@router.put("/{log_id}", response_model=FoodLogItem)
@router.patch("/{log_id}", response_model=FoodLogItem)
async def update_food_log(
    log_id: UUID,
    payload: FoodLogUpdate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> FoodLogItem:
    """Update a food log entry, recalculating macros proportionally for foods, recipes, and free logs."""
    log = await _get_owned_log(db, log_id, current_user.id)
    original_date = log.logged_date
    old_quantity_g = float(log.quantity_g)

    if payload.logged_date is not None:
        log.logged_date = payload.logged_date
    if payload.logged_time is not None:
        log.logged_time = payload.logged_time
    if payload.custom_name is not None:
        log.custom_name = payload.custom_name.strip() or None

    food: Food | None = None
    recipe: Recipe | None = None
    relinked_food = False

    if payload.food_id is not None:
        res = await db.execute(select(Food).where(Food.id == payload.food_id))
        food = res.scalar_one_or_none()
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
        log.food_id = payload.food_id
        log.recipe_id = None
        log.custom_name = None
        relinked_food = True
    elif log.food_id is not None:
        res = await db.execute(select(Food).where(Food.id == log.food_id))
        food = res.scalar_one_or_none()
    elif log.recipe_id is not None:
        res = await db.execute(select(Recipe).where(Recipe.id == log.recipe_id))
        recipe = res.scalar_one_or_none()

    if food is not None or recipe is not None:
        if payload.quantity_g is not None:
            log.quantity_g = payload.quantity_g

        if payload.quantity_g is not None or relinked_food:
            if food is not None:
                factor = log.quantity_g / 100.0
                log.kcal = round(food.kcal_per_100g * factor, 2)
                log.protein_g = round(food.protein_per_100g * factor, 2)
                log.fat_g = round(food.fat_per_100g * factor, 2)
                log.carbs_g = round(food.carbs_per_100g * factor, 2)
            elif recipe is not None:
                factor = log.quantity_g / 100.0
                log.kcal = round(recipe.kcal_per_100g * factor, 2)
                log.protein_g = round(recipe.protein_per_100g * factor, 2)
                log.fat_g = round(recipe.fat_per_100g * factor, 2)
                log.carbs_g = round(recipe.carbs_per_100g * factor, 2)
    else:
        scaled = resolve_free_log_update(
            old_quantity_g=old_quantity_g,
            old_kcal=float(log.kcal),
            old_protein_g=float(log.protein_g),
            old_fat_g=float(log.fat_g),
            old_carbs_g=float(log.carbs_g),
            new_quantity_g=payload.quantity_g,
            new_kcal=payload.kcal,
            new_protein_g=payload.protein_g,
            new_fat_g=payload.fat_g,
            new_carbs_g=payload.carbs_g,
        )
        log.quantity_g = scaled.quantity_g
        log.kcal = scaled.kcal
        log.protein_g = scaled.protein_g
        log.fat_g = scaled.fat_g
        log.carbs_g = scaled.carbs_g

    await db.commit()
    await db.refresh(log)
    today = local_today()
    if original_date < today or log.logged_date < today:
        profile = await _get_or_create_profile(db, current_user)
        await refresh_profile_daily_tdee(db, profile, commit=True)
    return _serialize_log_item(log, food, recipe)


@router.delete("/{log_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_food_log(
    log_id: UUID,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> Response:
    """Delete a food log entry owned by the current user."""
    log = await _get_owned_log(db, log_id, current_user.id)
    original_date = log.logged_date
    await db.delete(log)
    await db.commit()
    if original_date < local_today():
        profile = await _get_or_create_profile(db, current_user)
        await refresh_profile_daily_tdee(db, profile, commit=True)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post("/copy", response_model=list[FoodLogItem], status_code=status.HTTP_201_CREATED)
async def copy_food_logs(
    payload: FoodLogCopyRequest,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[FoodLogItem]:
    """Duplicate selected log entries or a source date/time range to target_date."""
    stmt = select(FoodLog).where(FoodLog.user_id == current_user.id)
    if payload.log_ids:
        stmt = stmt.where(FoodLog.id.in_(payload.log_ids))
    else:
        stmt = stmt.where(FoodLog.logged_date == payload.source_date)
        if payload.start_time is not None:
            stmt = stmt.where(FoodLog.logged_time >= payload.start_time)
        if payload.end_time is not None:
            stmt = stmt.where(FoodLog.logged_time <= payload.end_time)

    stmt = stmt.order_by(FoodLog.logged_time.asc(), FoodLog.created_at.asc())
    res = await db.execute(stmt)
    source_logs = list(res.scalars().all())

    if not source_logs:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Aucune entrée trouvée à copier",
        )

    copied_logs: list[FoodLog] = []
    for src in source_logs:
        new_log = FoodLog(
            user_id=current_user.id,
            logged_date=payload.target_date,
            logged_time=payload.target_time or src.logged_time,
            food_id=src.food_id,
            recipe_id=src.recipe_id,
            custom_name=src.custom_name,
            quantity_g=src.quantity_g,
            kcal=src.kcal,
            protein_g=src.protein_g,
            fat_g=src.fat_g,
            carbs_g=src.carbs_g,
        )
        db.add(new_log)
        copied_logs.append(new_log)

    await db.commit()
    for item in copied_logs:
        await db.refresh(item)

    if payload.target_date < local_today():
        profile = await _get_or_create_profile(db, current_user)
        await refresh_profile_daily_tdee(db, profile, commit=True)

    return await _load_enriched_logs(db, copied_logs)


@router.post("/move", response_model=list[FoodLogItem])
async def move_food_logs(
    payload: FoodLogMoveRequest,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[FoodLogItem]:
    """Move selected log entries to target_date (and optional target_time) in one transaction."""
    res = await db.execute(
        select(FoodLog)
        .where(
            FoodLog.user_id == current_user.id,
            FoodLog.id.in_(payload.log_ids),
        )
        .order_by(FoodLog.logged_time.asc(), FoodLog.created_at.asc())
    )
    source_logs = list(res.scalars().all())
    if not source_logs:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Aucune entrée trouvée à déplacer",
        )

    moved_logs: list[FoodLog] = []
    affects_past = payload.target_date < local_today()
    for src in source_logs:
        if src.logged_date < local_today():
            affects_past = True
        new_log = FoodLog(
            user_id=current_user.id,
            logged_date=payload.target_date,
            logged_time=payload.target_time or src.logged_time,
            food_id=src.food_id,
            recipe_id=src.recipe_id,
            custom_name=src.custom_name,
            quantity_g=src.quantity_g,
            kcal=src.kcal,
            protein_g=src.protein_g,
            fat_g=src.fat_g,
            carbs_g=src.carbs_g,
        )
        db.add(new_log)
        moved_logs.append(new_log)
        await db.delete(src)

    await db.commit()
    for item in moved_logs:
        await db.refresh(item)

    if affects_past:
        profile = await _get_or_create_profile(db, current_user)
        await refresh_profile_daily_tdee(db, profile, commit=True)

    return await _load_enriched_logs(db, moved_logs)


@router.post("/batch-delete", response_model=FoodLogBatchDeleteResponse)
async def batch_delete_food_logs(
    payload: FoodLogBatchDeleteRequest,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> FoodLogBatchDeleteResponse:
    """Batch delete selected log entries owned by the current user."""
    dates_res = await db.execute(
        select(FoodLog.logged_date).where(
            FoodLog.user_id == current_user.id,
            FoodLog.id.in_(payload.log_ids),
        )
    )
    affected_dates = list(dates_res.scalars().all())
    res = await db.execute(
        delete(FoodLog).where(
            FoodLog.user_id == current_user.id,
            FoodLog.id.in_(payload.log_ids),
        )
    )
    await db.commit()
    today = local_today()
    if any(d < today for d in affected_dates):
        profile = await _get_or_create_profile(db, current_user)
        await refresh_profile_daily_tdee(db, profile, commit=True)
    return FoodLogBatchDeleteResponse(deleted_count=res.rowcount or 0)


@router.get("/summary", response_model=list[DaySummaryItem])
async def get_logs_summary(
    start_date: date = Query(...),
    end_date: date = Query(...),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[DaySummaryItem]:
    """Return daily macro aggregations over [start_date, end_date]."""
    stmt = (
        select(
            FoodLog.logged_date,
            func.sum(FoodLog.kcal).label("kcal"),
            func.sum(FoodLog.protein_g).label("protein_g"),
            func.sum(FoodLog.fat_g).label("fat_g"),
            func.sum(FoodLog.carbs_g).label("carbs_g"),
            func.count(FoodLog.id).label("entries_count"),
        )
        .where(
            FoodLog.user_id == current_user.id,
            FoodLog.logged_date >= start_date,
            FoodLog.logged_date <= end_date,
        )
        .group_by(FoodLog.logged_date)
        .order_by(FoodLog.logged_date.asc())
    )
    res = await db.execute(stmt)
    return [
        DaySummaryItem(
            date=row.logged_date,
            kcal=round(float(row.kcal or 0.0), 1),
            protein_g=round(float(row.protein_g or 0.0), 1),
            fat_g=round(float(row.fat_g or 0.0), 1),
            carbs_g=round(float(row.carbs_g or 0.0), 1),
            entries_count=int(row.entries_count or 0),
        )
        for row in res.all()
    ]
