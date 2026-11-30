from datetime import date, datetime
from uuid import UUID

from pydantic import BaseModel, Field


class AdminHouseholdItem(BaseModel):
    """Household summary with live membership and library counters."""

    id: int
    name: str
    created_at: datetime
    member_count: int = 0
    recipes_count: int = 0
    custom_foods_count: int = 0


class AdminUserItem(BaseModel):
    """User account summary exposed in the Admin Console."""

    id: UUID
    username: str
    email: str
    display_name: str
    is_admin: bool
    is_active: bool
    household_id: int | None = None
    household_name: str | None = None
    created_at: datetime
    onboarding_completed: bool = False
    last_activity_date: date | None = None


class AdminOverviewResponse(BaseModel):
    """Complete admin dashboard payload."""

    allow_public_registration: bool
    households: list[AdminHouseholdItem]
    users: list[AdminUserItem]


class AdminCreateUserRequest(BaseModel):
    """Payload to provision a new user account and optionally a new isolated household."""

    username: str = Field(..., min_length=2, max_length=64)
    email: str | None = Field(default=None, max_length=255)
    display_name: str | None = Field(default=None, max_length=120)
    password: str = Field(..., min_length=6, max_length=128)
    household_id: int | None = None
    new_household_name: str | None = Field(default=None, max_length=120)
    is_admin: bool = False


class AdminUpdateUserRequest(BaseModel):
    """Payload to update a user's household, active flag, or admin flag."""

    household_id: int | None = None
    is_active: bool | None = None
    is_admin: bool | None = None


class AdminResetPasswordRequest(BaseModel):
    """Payload to reset a user's password."""

    new_password: str = Field(..., min_length=6, max_length=128)


class AdminHouseholdCreateRequest(BaseModel):
    """Payload to create a new household."""

    name: str = Field(..., min_length=1, max_length=120)


class AdminHouseholdUpdateRequest(BaseModel):
    """Payload to rename an existing household."""

    name: str = Field(..., min_length=1, max_length=120)


class AdminSettingsUpdateRequest(BaseModel):
    """Payload to update global admin security settings."""

    allow_public_registration: bool


class AdminSettingsResponse(BaseModel):
    """Serialized global admin security settings."""

    allow_public_registration: bool
