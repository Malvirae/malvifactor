"""Pure stdlib proportional scaling helper for free (quick-add / AI) food log updates."""

from __future__ import annotations

from dataclasses import dataclass


@dataclass(slots=True)
class ScaledFreeLogMacros:
    """Resolved quantity and macros after applying a free-entry update."""

    quantity_g: float
    kcal: float
    protein_g: float
    fat_g: float
    carbs_g: float


def resolve_free_log_update(
    *,
    old_quantity_g: float,
    old_kcal: float,
    old_protein_g: float,
    old_fat_g: float,
    old_carbs_g: float,
    new_quantity_g: float | None = None,
    new_kcal: float | None = None,
    new_protein_g: float | None = None,
    new_fat_g: float | None = None,
    new_carbs_g: float | None = None,
) -> ScaledFreeLogMacros:
    """Resolve quantity and macros when updating a free log (`food_id is None and recipe_id is None`).

    Rules:
    - If the payload explicitly supplies any calorie/macro value (`new_kcal`, `new_protein_g`,
      `new_fat_g`, or `new_carbs_g`), keep explicit values verbatim (allowing frontend manual
      corrections) while preserving old values for any omitted field.
    - If `new_quantity_g > 0` is supplied WITHOUT any explicit calories/macros AND the previous
      log had `old_quantity_g > 0`, scale existing calories and macros proportionally by
      `new_quantity_g / old_quantity_g`.
    - If `old_quantity_g <= 0` (informative weight added for the first time), never zero out
      existing calories/macros.
    """
    resolved_qty = (
        float(new_quantity_g)
        if (new_quantity_g is not None and new_quantity_g > 0.0)
        else float(old_quantity_g)
    )

    has_explicit_macros = any(
        val is not None
        for val in (new_kcal, new_protein_g, new_fat_g, new_carbs_g)
    )

    if has_explicit_macros:
        return ScaledFreeLogMacros(
            quantity_g=resolved_qty,
            kcal=round(float(new_kcal), 2) if new_kcal is not None else float(old_kcal),
            protein_g=(
                round(float(new_protein_g), 2)
                if new_protein_g is not None
                else float(old_protein_g)
            ),
            fat_g=(
                round(float(new_fat_g), 2)
                if new_fat_g is not None
                else float(old_fat_g)
            ),
            carbs_g=(
                round(float(new_carbs_g), 2)
                if new_carbs_g is not None
                else float(old_carbs_g)
            ),
        )

    if new_quantity_g is not None and new_quantity_g > 0.0 and old_quantity_g > 0.0:
        ratio = float(new_quantity_g) / float(old_quantity_g)
        return ScaledFreeLogMacros(
            quantity_g=resolved_qty,
            kcal=round(float(old_kcal) * ratio, 2),
            protein_g=round(float(old_protein_g) * ratio, 2),
            fat_g=round(float(old_fat_g) * ratio, 2),
            carbs_g=round(float(old_carbs_g) * ratio, 2),
        )

    return ScaledFreeLogMacros(
        quantity_g=resolved_qty,
        kcal=float(old_kcal),
        protein_g=float(old_protein_g),
        fat_g=float(old_fat_g),
        carbs_g=float(old_carbs_g),
    )
