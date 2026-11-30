import re
from datetime import date
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import delete, func, select, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.api.deps import require_admin
from app.core.database import get_db
from app.core.security import hash_password
from app.core.timezone import to_local_date
from app.models.food import Food, FoodSource, Recipe, RecipeIngredient
from app.models.tracking import FoodLog, WeightLog
from app.models.user import AppSetting, Household, User, UserProfile
from app.schemas.admin import (
    AdminCreateUserRequest,
    AdminHouseholdCreateRequest,
    AdminHouseholdItem,
    AdminHouseholdUpdateRequest,
    AdminOverviewResponse,
    AdminResetPasswordRequest,
    AdminSettingsResponse,
    AdminSettingsUpdateRequest,
    AdminUpdateUserRequest,
    AdminUserItem,
)
from app.services.access_control import (
    SETTING_ALLOW_PUBLIC_REGISTRATION,
    parse_bool_setting,
    validate_admin_user_deletion,
    validate_admin_user_mutation,
    validate_household_deletion,
)

router = APIRouter(
    prefix="/admin",
    tags=["admin"],
    dependencies=[Depends(require_admin)],
)


def _slugify_email_local(value: str) -> str:
    slug = re.sub(r"[^a-z0-9._-]+", "", value.strip().lower())
    return slug or "user"


async def _get_allow_public_registration(db: AsyncSession) -> bool:
    row = await db.get(AppSetting, SETTING_ALLOW_PUBLIC_REGISTRATION)
    return parse_bool_setting(row.value if row else None, default=False)


async def _serialize_single_user(
    db: AsyncSession,
    user_id: UUID,
) -> AdminUserItem:
    res = await db.execute(
        select(User)
        .options(selectinload(User.household), selectinload(User.profile))
        .where(User.id == user_id)
    )
    user = res.scalar_one()

    max_food_res = await db.execute(
        select(func.max(FoodLog.logged_date)).where(FoodLog.user_id == user.id)
    )
    max_food_date = max_food_res.scalar_one_or_none()

    max_weight_res = await db.execute(
        select(func.max(WeightLog.measured_at)).where(WeightLog.user_id == user.id)
    )
    max_weight_dt = max_weight_res.scalar_one_or_none()
    max_weight_date = to_local_date(max_weight_dt) if max_weight_dt is not None else None

    last_activity: date | None = None
    if max_food_date and max_weight_date:
        last_activity = max(max_food_date, max_weight_date)
    else:
        last_activity = max_food_date or max_weight_date

    return AdminUserItem(
        id=user.id,
        username=user.username,
        email=user.email,
        display_name=user.display_name,
        is_admin=bool(user.is_admin),
        is_active=bool(user.is_active),
        household_id=user.household_id,
        household_name=user.household.name if user.household is not None else None,
        created_at=user.created_at,
        onboarding_completed=(
            bool(user.profile.onboarding_completed) if user.profile is not None else False
        ),
        last_activity_date=last_activity,
    )


async def _serialize_single_household(
    db: AsyncSession,
    household: Household,
) -> AdminHouseholdItem:
    member_cnt = (
        await db.execute(
            select(func.count(User.id)).where(User.household_id == household.id)
        )
    ).scalar_one() or 0
    recipe_cnt = (
        await db.execute(
            select(func.count(Recipe.id)).where(Recipe.household_id == household.id)
        )
    ).scalar_one() or 0
    custom_cnt = (
        await db.execute(
            select(func.count(Food.id)).where(
                Food.source == FoodSource.CUSTOM,
                Food.household_id == household.id,
            )
        )
    ).scalar_one() or 0
    return AdminHouseholdItem(
        id=household.id,
        name=household.name,
        created_at=household.created_at,
        member_count=int(member_cnt),
        recipes_count=int(recipe_cnt),
        custom_foods_count=int(custom_cnt),
    )


@router.get("/overview", response_model=AdminOverviewResponse)
async def get_admin_overview(
    db: AsyncSession = Depends(get_db),
) -> AdminOverviewResponse:
    """Return global security settings, households with stats, and all users."""
    allow_public = await _get_allow_public_registration(db)

    hh_res = await db.execute(select(Household).order_by(Household.id.asc()))
    households = list(hh_res.scalars().all())

    member_counts = {
        row[0]: int(row[1])
        for row in (
            await db.execute(
                select(User.household_id, func.count(User.id))
                .where(User.household_id.is_not(None))
                .group_by(User.household_id)
            )
        ).all()
    }
    recipe_counts = {
        row[0]: int(row[1])
        for row in (
            await db.execute(
                select(Recipe.household_id, func.count(Recipe.id))
                .where(Recipe.household_id.is_not(None))
                .group_by(Recipe.household_id)
            )
        ).all()
    }
    custom_food_counts = {
        row[0]: int(row[1])
        for row in (
            await db.execute(
                select(Food.household_id, func.count(Food.id))
                .where(
                    Food.source == FoodSource.CUSTOM,
                    Food.household_id.is_not(None),
                )
                .group_by(Food.household_id)
            )
        ).all()
    }

    household_items = [
        AdminHouseholdItem(
            id=hh.id,
            name=hh.name,
            created_at=hh.created_at,
            member_count=member_counts.get(hh.id, 0),
            recipes_count=recipe_counts.get(hh.id, 0),
            custom_foods_count=custom_food_counts.get(hh.id, 0),
        )
        for hh in households
    ]

    users_res = await db.execute(
        select(User)
        .options(selectinload(User.household), selectinload(User.profile))
        .order_by(User.is_admin.desc(), User.created_at.asc())
    )
    users = list(users_res.scalars().all())

    last_food_by_user: dict[UUID, date] = {
        row[0]: row[1]
        for row in (
            await db.execute(
                select(FoodLog.user_id, func.max(FoodLog.logged_date)).group_by(
                    FoodLog.user_id
                )
            )
        ).all()
        if row[1] is not None
    }
    last_weight_by_user: dict[UUID, date] = {
        row[0]: to_local_date(row[1])
        for row in (
            await db.execute(
                select(WeightLog.user_id, func.max(WeightLog.measured_at)).group_by(
                    WeightLog.user_id
                )
            )
        ).all()
        if row[1] is not None
    }

    user_items: list[AdminUserItem] = []
    for u in users:
        lf = last_food_by_user.get(u.id)
        lw = last_weight_by_user.get(u.id)
        last_act = max(lf, lw) if (lf and lw) else (lf or lw)
        user_items.append(
            AdminUserItem(
                id=u.id,
                username=u.username,
                email=u.email,
                display_name=u.display_name,
                is_admin=bool(u.is_admin),
                is_active=bool(u.is_active),
                household_id=u.household_id,
                household_name=u.household.name if u.household is not None else None,
                created_at=u.created_at,
                onboarding_completed=(
                    bool(u.profile.onboarding_completed)
                    if u.profile is not None
                    else False
                ),
                last_activity_date=last_act,
            )
        )

    return AdminOverviewResponse(
        allow_public_registration=allow_public,
        households=household_items,
        users=user_items,
    )


@router.post("/users", response_model=AdminUserItem, status_code=status.HTTP_201_CREATED)
async def create_user_admin(
    payload: AdminCreateUserRequest,
    db: AsyncSession = Depends(get_db),
) -> AdminUserItem:
    """Create a user account ready for onboarding, in an existing or newly created household."""
    raw_username = payload.username.strip()
    if not raw_username:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="L'identifiant est requis.",
        )

    if "@" in raw_username and not (payload.email and payload.email.strip()):
        clean_email = raw_username.lower()
        clean_username = raw_username.split("@", 1)[0].strip() or raw_username.lower()
    else:
        clean_username = raw_username
        if payload.email and payload.email.strip():
            clean_email = payload.email.strip().lower()
        else:
            base_slug = _slugify_email_local(clean_username)
            clean_email = f"{base_slug}@malvifactor.local"
            suffix = 2
            while True:
                check_mail = await db.execute(
                    select(User.id).where(func.lower(User.email) == clean_email)
                )
                if check_mail.scalar_one_or_none() is None:
                    break
                clean_email = f"{base_slug}{suffix}@malvifactor.local"
                suffix += 1

    if "@" not in clean_email or "." not in clean_email.split("@", 1)[-1]:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Adresse email invalide.",
        )

    existing_res = await db.execute(
        select(User).where(
            (func.lower(User.username) == clean_username.lower())
            | (func.lower(User.email) == clean_email.lower())
        )
    )
    if existing_res.scalar_one_or_none() is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Un compte avec cet identifiant ou cet email existe déjà.",
        )

    target_household_id: int | None = None
    new_hh_name = (payload.new_household_name or "").strip()
    if new_hh_name:
        dup_hh = await db.execute(
            select(Household.id).where(func.lower(Household.name) == new_hh_name.lower())
        )
        if dup_hh.scalar_one_or_none() is not None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Un foyer nommé « {new_hh_name} » existe déjà.",
            )
        new_hh = Household(name=new_hh_name)
        db.add(new_hh)
        await db.flush()
        target_household_id = new_hh.id
    elif payload.household_id is not None:
        hh = await db.get(Household, payload.household_id)
        if hh is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Foyer sélectionné introuvable.",
            )
        target_household_id = hh.id
    else:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Sélectionnez un foyer existant ou créez un nouveau foyer.",
        )

    clean_display = (payload.display_name or "").strip() or clean_username

    user = User(
        username=clean_username,
        email=clean_email,
        display_name=clean_display,
        hashed_password=hash_password(payload.password),
        is_admin=bool(payload.is_admin),
        is_active=True,
        household_id=target_household_id,
    )
    user.profile = UserProfile(
        onboarding_completed=False,
        initial_tdee_kcal=0.0,
        current_tdee_kcal=0.0,
        current_calorie_target=0.0,
        current_protein_g=0.0,
        current_fat_g=0.0,
        current_carbs_g=0.0,
    )
    db.add(user)
    await db.commit()
    return await _serialize_single_user(db, user.id)


@router.patch("/users/{user_id}", response_model=AdminUserItem)
async def update_user_admin(
    user_id: UUID,
    payload: AdminUpdateUserRequest,
    current_admin: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> AdminUserItem:
    """Update a user's household, active status, or admin status with self-lockout guardrails."""
    user = await db.get(User, user_id)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Utilisateur introuvable.",
        )

    try:
        validate_admin_user_mutation(
            actor_user_id=current_admin.id,
            target_user_id=user.id,
            new_is_active=payload.is_active,
            new_is_admin=payload.is_admin,
        )
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(exc),
        ) from exc

    if payload.household_id is not None:
        hh = await db.get(Household, payload.household_id)
        if hh is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Foyer introuvable.",
            )
        user.household_id = hh.id

    if payload.is_active is not None:
        user.is_active = payload.is_active

    if payload.is_admin is not None:
        user.is_admin = payload.is_admin

    await db.commit()
    return await _serialize_single_user(db, user.id)


@router.post("/users/{user_id}/reset-password")
async def reset_user_password_admin(
    user_id: UUID,
    payload: AdminResetPasswordRequest,
    db: AsyncSession = Depends(get_db),
) -> dict[str, str]:
    """Reset a user's password with Argon2 hashing."""
    user = await db.get(User, user_id)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Utilisateur introuvable.",
        )

    user.hashed_password = hash_password(payload.new_password)
    await db.commit()
    return {"message": "Mot de passe réinitialisé avec succès."}


@router.delete("/users/{user_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_user_admin(
    user_id: UUID,
    current_admin: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> Response:
    """Delete a user and cascade their personal tracking data (forbids self-deletion)."""
    user = await db.get(User, user_id)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Utilisateur introuvable.",
        )

    try:
        validate_admin_user_deletion(
            actor_user_id=current_admin.id,
            target_user_id=user.id,
        )
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(exc),
        ) from exc

    if user.household_id is not None:
        other_member_res = await db.execute(
            select(User.id)
            .where(User.household_id == user.household_id, User.id != user.id)
            .limit(1)
        )
        other_member_id = other_member_res.scalar_one_or_none()
        if other_member_id is not None:
            await db.execute(
                update(Recipe)
                .where(
                    Recipe.household_id == user.household_id,
                    Recipe.created_by_user_id == user.id,
                )
                .values(created_by_user_id=other_member_id)
            )

    await db.delete(user)
    await db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post(
    "/households",
    response_model=AdminHouseholdItem,
    status_code=status.HTTP_201_CREATED,
)
async def create_household_admin(
    payload: AdminHouseholdCreateRequest,
    db: AsyncSession = Depends(get_db),
) -> AdminHouseholdItem:
    """Create a new isolated household."""
    clean_name = payload.name.strip()
    if not clean_name:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Le nom du foyer ne peut pas être vide.",
        )
    dup = await db.execute(
        select(Household.id).where(func.lower(Household.name) == clean_name.lower())
    )
    if dup.scalar_one_or_none() is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Un foyer nommé « {clean_name} » existe déjà.",
        )
    hh = Household(name=clean_name)
    db.add(hh)
    await db.commit()
    await db.refresh(hh)
    return await _serialize_single_household(db, hh)


@router.patch("/households/{household_id}", response_model=AdminHouseholdItem)
async def rename_household_admin(
    household_id: int,
    payload: AdminHouseholdUpdateRequest,
    db: AsyncSession = Depends(get_db),
) -> AdminHouseholdItem:
    """Rename an existing household."""
    hh = await db.get(Household, household_id)
    if hh is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Foyer introuvable.",
        )
    clean_name = payload.name.strip()
    if not clean_name:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Le nom du foyer ne peut pas être vide.",
        )
    dup = await db.execute(
        select(Household.id).where(
            func.lower(Household.name) == clean_name.lower(),
            Household.id != household_id,
        )
    )
    if dup.scalar_one_or_none() is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Un foyer nommé « {clean_name} » existe déjà.",
        )
    hh.name = clean_name
    await db.commit()
    await db.refresh(hh)
    return await _serialize_single_household(db, hh)


@router.delete("/households/{household_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_household_admin(
    household_id: int,
    db: AsyncSession = Depends(get_db),
) -> Response:
    """Delete an empty household (strictly blocked if it still has any members)."""
    hh = await db.get(Household, household_id)
    if hh is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Foyer introuvable.",
        )

    member_count = (
        await db.execute(
            select(func.count(User.id)).where(User.household_id == household_id)
        )
    ).scalar_one() or 0
    try:
        validate_household_deletion(member_count=int(member_count))
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(exc),
        ) from exc

    # Clean up orphan recipes first (cascades recipe_ingredients), then unreferenced custom foods
    await db.execute(delete(Recipe).where(Recipe.household_id == household_id))
    referenced_food_ids = select(RecipeIngredient.food_id).distinct()
    await db.execute(
        delete(Food).where(
            Food.source == FoodSource.CUSTOM,
            Food.household_id == household_id,
            Food.id.notin_(referenced_food_ids),
        )
    )
    await db.delete(hh)
    await db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.patch("/settings", response_model=AdminSettingsResponse)
async def update_admin_settings(
    payload: AdminSettingsUpdateRequest,
    db: AsyncSession = Depends(get_db),
) -> AdminSettingsResponse:
    """Toggle global application settings such as public registration."""
    value_str = "true" if payload.allow_public_registration else "false"
    row = await db.get(AppSetting, SETTING_ALLOW_PUBLIC_REGISTRATION)
    if row is None:
        db.add(AppSetting(key=SETTING_ALLOW_PUBLIC_REGISTRATION, value=value_str))
    else:
        row.value = value_str
    await db.commit()
    return AdminSettingsResponse(
        allow_public_registration=payload.allow_public_registration
    )
