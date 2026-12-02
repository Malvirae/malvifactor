"""Pure household food-log sharing helpers.

Kept strictly independent of SQLAlchemy/FastAPI so every isolation, ownership,
duplication, and time-slot rule can be unit-tested directly with Python's stdlib.
"""

from dataclasses import dataclass
from datetime import date, datetime, time, timedelta
from typing import Any, Iterable, Protocol
from uuid import UUID


class _UserLike(Protocol):
    id: UUID
    display_name: str
    username: str
    is_active: bool
    household_id: int | None


class _FoodLogLike(Protocol):
    id: UUID
    user_id: UUID
    logged_date: date
    logged_time: time
    food_id: UUID | None
    recipe_id: UUID | None
    custom_name: str | None
    quantity_g: float
    kcal: float
    protein_g: float
    fat_g: float
    carbs_g: float


@dataclass(frozen=True)
class HouseholdMemberBrief:
    """Compact public summary of an active household member."""

    id: UUID
    display_name: str
    username: str


@dataclass(frozen=True)
class HouseholdLogCopySpec:
    """Independent FoodLog copy specification for a household recipient."""

    user_id: UUID
    added_by_user_id: UUID
    logged_date: date
    logged_time: time
    food_id: UUID | None
    recipe_id: UUID | None
    custom_name: str | None
    quantity_g: float
    kcal: float
    protein_g: float
    fat_g: float
    carbs_g: float


def filter_active_household_recipients(
    users: Iterable[_UserLike],
    *,
    actor_user_id: UUID,
    actor_household_id: int | None,
) -> list[HouseholdMemberBrief]:
    """Return ONLY other active users sharing the exact same household_id."""
    if actor_household_id is None:
        return []

    recipients = [
        HouseholdMemberBrief(
            id=u.id,
            display_name=(u.display_name or u.username or "").strip(),
            username=(u.username or "").strip(),
        )
        for u in users
        if (
            u.household_id is not None
            and u.household_id == actor_household_id
            and bool(u.is_active) is True
            and str(u.id) != str(actor_user_id)
        )
    ]
    recipients.sort(key=lambda m: (m.display_name.lower(), m.username.lower()))
    return recipients


def compute_household_membership_info(
    users: Iterable[_UserLike],
    *,
    current_user_id: UUID,
    current_household_id: int | None,
) -> tuple[int, list[HouseholdMemberBrief]]:
    """Return `(household_members_count, other_household_members)` for active peers."""
    if current_household_id is None:
        return 1, []

    active_in_household = [
        u
        for u in users
        if (
            u.household_id is not None
            and u.household_id == current_household_id
            and bool(u.is_active) is True
        )
    ]
    others = filter_active_household_recipients(
        active_in_household,
        actor_user_id=current_user_id,
        actor_household_id=current_household_id,
    )
    members_count = len(active_in_household)
    if members_count == 0:
        members_count = 1
    return members_count, others


def build_household_copy_specs(
    source_logs: Iterable[_FoodLogLike],
    *,
    actor_user_id: UUID,
    recipients: Iterable[HouseholdMemberBrief],
) -> list[HouseholdLogCopySpec]:
    """Build independent FoodLog copy specs preserving exact date, time, and macros."""
    logs_list = list(source_logs)
    recipients_list = list(recipients)
    specs: list[HouseholdLogCopySpec] = []

    for recipient in recipients_list:
        if str(recipient.id) == str(actor_user_id):
            continue
        for src in logs_list:
            specs.append(
                HouseholdLogCopySpec(
                    user_id=recipient.id,
                    added_by_user_id=actor_user_id,
                    logged_date=src.logged_date,
                    logged_time=src.logged_time,
                    food_id=src.food_id,
                    recipe_id=src.recipe_id,
                    custom_name=src.custom_name,
                    quantity_g=float(src.quantity_g),
                    kcal=float(src.kcal),
                    protein_g=float(src.protein_g),
                    fat_g=float(src.fat_g),
                    carbs_g=float(src.carbs_g),
                )
            )
    return specs


def resolve_added_by_name(
    *,
    added_by_user_id: UUID | None,
    owner_user_id: UUID,
    added_by_display_name: str | None,
) -> str | None:
    """Return author's display_name ONLY when the log was copied by another member."""
    if added_by_user_id is None:
        return None
    if str(added_by_user_id) == str(owner_user_id):
        return None
    clean = (added_by_display_name or "").strip()
    return clean or None


def resolve_slot_bounds(
    *,
    logged_at: datetime | None = None,
    window_minutes: int = 15,
    logged_date: date | None = None,
    slot_hour: int | None = None,
    local_dt_converter: Any | None = None,
) -> tuple[date, time, time]:
    """Resolve `(target_date, start_time, end_time)` for sharing a Journal meal slot.

    - If `slot_hour` is provided (matching the Journal's hourly grouping `HH:00..HH:59`),
      returns the full hour `[HH:00:00, HH:59:59.999999]` on `target_date`.
    - Otherwise uses `logged_at` +/- `window_minutes`, clamped within the same calendar day.
    """
    local_dt: datetime | None = None
    if logged_at is not None:
        if logged_at.tzinfo is not None and local_dt_converter is not None:
            local_dt = local_dt_converter(logged_at)
        else:
            local_dt = logged_at

    if slot_hour is not None:
        target_date = logged_date or (local_dt.date() if local_dt is not None else None)
        if target_date is None:
            raise ValueError("Provide logged_date or logged_at alongside slot_hour")
        safe_hour = max(0, min(23, int(slot_hour)))
        return target_date, time(safe_hour, 0, 0), time(safe_hour, 59, 59, 999999)

    if local_dt is None:
        raise ValueError("Provide either logged_at or (logged_date + slot_hour)")

    target_date = logged_date or local_dt.date()
    center_naive = datetime.combine(target_date, local_dt.time().replace(tzinfo=None))
    safe_window = max(0, min(180, int(window_minutes)))
    day_start = datetime.combine(target_date, time(0, 0, 0))
    day_end = datetime.combine(target_date, time(23, 59, 59, 999999))

    start_dt = max(day_start, center_naive - timedelta(minutes=safe_window))
    end_dt = min(day_end, center_naive + timedelta(minutes=safe_window))
    return target_date, start_dt.time(), end_dt.time()
