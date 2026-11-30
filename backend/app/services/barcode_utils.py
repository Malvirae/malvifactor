"""Pure barcode normalization and custom-food barcode validation helpers."""

from typing import Sequence
from uuid import UUID

MAX_CUSTOM_BARCODE_LENGTH = 32
ERR_INVALID_BARCODE = (
    "Le code-barres doit contenir uniquement des lettres ou des chiffres "
    "(32 caractères maximum)."
)
ERR_DUPLICATE_HOUSEHOLD_BARCODE = (
    "Ce code-barres est déjà associé à un autre aliment personnalisé de votre foyer."
)


def build_barcode_lookup_candidates(barcode: str) -> list[str]:
    """Return ordered, deduplicated barcode lookup candidates.

    - Always starts with the cleaned raw barcode (whitespace removed).
    - If it is a 12-digit numeric UPC-A code, also tries the 13-digit EAN-13
      equivalent prefixed with '0'.
    - If it is a 13-digit numeric EAN-13 code starting with '0', also tries
      the 12-digit UPC-A equivalent with the leading '0' stripped.
    """
    clean = "".join(barcode.split())
    if not clean:
        return []

    candidates = [clean]
    if clean.isdigit():
        if len(clean) == 12:
            candidates.append(f"0{clean}")
        elif len(clean) == 13 and clean.startswith("0"):
            candidates.append(clean[1:])
    return candidates


def normalize_custom_barcode(raw: str | None) -> str | None:
    """Normalize and validate an optional barcode attached to a custom food.

    - Strips all whitespace.
    - Empty string / None -> returns None (detaches barcode cleanly).
    - Requires ASCII alphanumeric characters only and length <= 32.
    """
    if raw is None:
        return None
    clean = "".join(str(raw).split())
    if not clean:
        return None
    if len(clean) > MAX_CUSTOM_BARCODE_LENGTH or not (clean.isascii() and clean.isalnum()):
        raise ValueError(ERR_INVALID_BARCODE)
    return clean


def ensure_no_household_barcode_collision(
    new_barcode: str | None,
    *,
    current_food_id: UUID | None,
    household_id: int | None,
    user_id: UUID | None,
    existing_custom_foods: Sequence[tuple[UUID, int | None, UUID | None, str | None]],
) -> None:
    """Raise ValueError(ERR_DUPLICATE_HOUSEHOLD_BARCODE) if another custom food
    in the same household (or same user if household_id is None) already carries
    `new_barcode`. Allows the exact same barcode in another household.
    """
    if new_barcode is None:
        return
    for food_id, food_household_id, food_user_id, food_barcode in existing_custom_foods:
        if current_food_id is not None and food_id == current_food_id:
            continue
        if food_barcode != new_barcode:
            continue
        if household_id is not None:
            if food_household_id == household_id:
                raise ValueError(ERR_DUPLICATE_HOUSEHOLD_BARCODE)
        elif food_household_id is None and user_id is not None and food_user_id == user_id:
            raise ValueError(ERR_DUPLICATE_HOUSEHOLD_BARCODE)
