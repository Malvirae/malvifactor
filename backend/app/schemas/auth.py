from datetime import datetime
from uuid import UUID

from pydantic import BaseModel, ConfigDict, EmailStr, Field, model_validator


class LoginRequest(BaseModel):
    """Login credentials accepting either email or username."""

    email: EmailStr | None = None
    username: str | None = None
    password: str

    @model_validator(mode="after")
    def validate_identifier(self) -> "LoginRequest":
        if not self.email and not self.username:
            raise ValueError("Either 'email' or 'username' must be provided")
        return self


class RefreshRequest(BaseModel):
    """Refresh token payload."""

    refresh_token: str


class ChangePasswordRequest(BaseModel):
    """Password change payload for an authenticated user."""

    current_password: str
    new_password: str = Field(..., min_length=8)


class TokenResponse(BaseModel):
    """JWT access and refresh token pair."""

    access_token: str
    refresh_token: str
    token_type: str = "bearer"
    expires_in: int


class RegisterRequest(BaseModel):
    """Public self-registration payload (active only when allow_public_registration=True)."""

    username: str = Field(..., min_length=2, max_length=64)
    email: EmailStr | None = None
    display_name: str | None = Field(default=None, min_length=1, max_length=120)
    password: str = Field(..., min_length=6, max_length=128)


class RegistrationStatusResponse(BaseModel):
    """Public registration toggle state."""

    allow_public_registration: bool


class HouseholdMemberBriefResponse(BaseModel):
    """Public summary of another active member in the same household."""

    model_config = ConfigDict(from_attributes=True)

    id: UUID
    display_name: str
    username: str


class UserResponse(BaseModel):
    """Authenticated user public representation."""

    model_config = ConfigDict(from_attributes=True)

    id: UUID
    email: EmailStr
    username: str
    display_name: str
    is_admin: bool = False
    is_active: bool
    household_id: int | None = None
    household_name: str | None = None
    household_members_count: int = 1
    other_household_members: list[HouseholdMemberBriefResponse] = Field(
        default_factory=list
    )
    created_at: datetime
