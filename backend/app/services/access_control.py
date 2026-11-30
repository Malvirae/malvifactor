"""Pure-Python access-control, household isolation, and admin guardrail helpers.

Kept strictly independent of SQLAlchemy/FastAPI so every security invariant can
be verified directly with the Python standard library unit test runner.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Iterable, Sequence
from uuid import UUID

DEFAULT_HOUSEHOLD_NAME = "Foyer Principal"
SETTING_ALLOW_PUBLIC_REGISTRATION = "allow_public_registration"

ERR_ACCOUNT_DISABLED = "Ce compte a été désactivé par l'administrateur."
ERR_ADMIN_REQUIRED = "Accès réservé à l'administrateur."
ERR_PUBLIC_REGISTRATION_DISABLED = (
    "Les inscriptions publiques sont désactivées. Demandez un compte à l'administrateur."
)
ERR_CANNOT_DEACTIVATE_SELF = (
    "Vous ne pouvez pas désactiver votre propre compte administrateur."
)
ERR_CANNOT_REVOKE_OWN_ADMIN = (
    "Vous ne pouvez pas retirer vos propres droits administrateur."
)
ERR_CANNOT_DELETE_SELF = (
    "Vous ne pouvez pas supprimer votre propre compte administrateur."
)


def parse_bool_setting(raw_value: str | None, *, default: bool = False) -> bool:
    """Parse string setting values ('true'/'1'/'yes'/'on') safely."""
    if raw_value is None:
        return default
    cleaned = raw_value.strip().lower()
    if cleaned in {"true", "1", "yes", "on"}:
        return True
    if cleaned in {"false", "0", "no", "off"}:
        return False
    return default


def matches_admin_username(
    *,
    username: str | None,
    email: str | None,
    admin_username: str,
) -> bool:
    """Case-insensitively check if a user matches the configured ADMIN_USERNAME."""
    target = (admin_username or "").strip().lower()
    if not target:
        return False
    if username and username.strip().lower() == target:
        return True
    if email and "@" in email:
        local_part = email.strip().split("@", 1)[0].lower()
        if local_part == target:
            return True
    return False


def is_user_admin_allowed(*, is_active: bool, is_admin: bool) -> bool:
    """Return True strictly when user is both active and admin."""
    return bool(is_active) and bool(is_admin)


def validate_public_registration_allowed(allow_public_registration: bool) -> None:
    """Raise PermissionError when public self-registration is locked."""
    if not allow_public_registration:
        raise PermissionError(ERR_PUBLIC_REGISTRATION_DISABLED)


def validate_admin_user_mutation(
    *,
    actor_user_id: UUID,
    target_user_id: UUID,
    new_is_active: bool | None = None,
    new_is_admin: bool | None = None,
) -> None:
    """Forbid an admin from deactivating themselves or revoking their own admin role."""
    if actor_user_id != target_user_id:
        return
    if new_is_active is False:
        raise ValueError(ERR_CANNOT_DEACTIVATE_SELF)
    if new_is_admin is False:
        raise ValueError(ERR_CANNOT_REVOKE_OWN_ADMIN)


def validate_admin_user_deletion(
    *,
    actor_user_id: UUID,
    target_user_id: UUID,
) -> None:
    """Forbid an admin from deleting their own account."""
    if actor_user_id == target_user_id:
        raise ValueError(ERR_CANNOT_DELETE_SELF)


def validate_household_deletion(*, member_count: int) -> None:
    """Forbid deleting a household while it still contains members."""
    if member_count > 0:
        plural = "s" if member_count > 1 else ""
        raise ValueError(
            f"Impossible de supprimer ce foyer : il contient encore {member_count} "
            f"membre{plural}. Déplacez-les d'abord vers un autre foyer."
        )


def can_access_food(
    *,
    food_source: str,
    food_household_id: int | None,
    food_created_by_user_id: UUID | None,
    user_household_id: int | None,
    user_id: UUID,
) -> bool:
    """3-tier visibility rule for foods.

    - Global catalog (`ciqual`, `off` with `household_id is None`): visible to all users.
    - Custom/scanned foods (`source == 'custom'`): visible ONLY to users in the exact
      same household (`food_household_id == user_household_id`), never to other households.
    """
    if food_source != "custom":
        return food_household_id is None or (
            user_household_id is not None and food_household_id == user_household_id
        )
    if user_household_id is not None and food_household_id is not None:
        return food_household_id == user_household_id
    if food_household_id is None and food_created_by_user_id is not None:
        return food_created_by_user_id == user_id
    return False


def can_manage_custom_food(
    *,
    food_source: str,
    food_household_id: int | None,
    food_created_by_user_id: UUID | None,
    user_household_id: int | None,
    user_id: UUID,
) -> bool:
    """Return True if a user may edit, delete, or adjust serving of a custom food."""
    if food_source != "custom":
        return False
    return can_access_food(
        food_source=food_source,
        food_household_id=food_household_id,
        food_created_by_user_id=food_created_by_user_id,
        user_household_id=user_household_id,
        user_id=user_id,
    )


def can_access_recipe(
    *,
    recipe_household_id: int | None,
    recipe_created_by_user_id: UUID | None,
    user_household_id: int | None,
    user_id: UUID,
) -> bool:
    """Strict household visibility rule for recipes (never leaks across households)."""
    if user_household_id is not None and recipe_household_id is not None:
        return recipe_household_id == user_household_id
    if recipe_household_id is None and recipe_created_by_user_id is not None:
        return recipe_created_by_user_id == user_id
    return False


@dataclass(frozen=True, slots=True)
class FoodRecordStub:
    """Lightweight food representation used for pure barcode/search isolation logic."""

    id: str
    source: str  # 'ciqual' | 'off' | 'custom'
    external_id: str | None
    household_id: int | None
    name: str = ""
    created_by_user_id: UUID | None = None


def resolve_barcode_candidate(
    foods: Sequence[FoodRecordStub],
    *,
    barcode: str,
    user_household_id: int | None,
    user_id: UUID,
) -> FoodRecordStub | None:
    """Resolve a barcode strictly preferring the user's household custom food, then global OFF.

    Never returns a custom food belonging to another household.
    """
    clean = barcode.strip().replace(" ", "")
    if not clean:
        return None

    # 1. Household custom/scanned product first
    for f in foods:
        if (
            f.source == "custom"
            and f.external_id == clean
            and can_access_food(
                food_source=f.source,
                food_household_id=f.household_id,
                food_created_by_user_id=f.created_by_user_id,
                user_household_id=user_household_id,
                user_id=user_id,
            )
        ):
            return f

    # 2. Global OpenFoodFacts cache (household_id IS NULL)
    for f in foods:
        if f.source == "off" and f.household_id is None and f.external_id == clean:
            return f

    return None


def filter_visible_foods(
    foods: Iterable[FoodRecordStub],
    *,
    user_household_id: int | None,
    user_id: UUID,
) -> list[FoodRecordStub]:
    """Filter a food collection according to strict 3-tier household isolation."""
    return [
        f
        for f in foods
        if can_access_food(
            food_source=f.source,
            food_household_id=f.household_id,
            food_created_by_user_id=f.created_by_user_id,
            user_household_id=user_household_id,
            user_id=user_id,
        )
    ]
