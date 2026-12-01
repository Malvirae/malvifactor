from datetime import date, datetime
from uuid import UUID

from pydantic import BaseModel, Field


class AdminSystemHealth(BaseModel):
    """Live server, database, and Gemini configuration telemetry."""

    db_status: str = "ok"
    db_latency_ms: float = 0.0
    db_size_bytes: int = 0
    uptime_seconds: int = 0
    python_version: str = ""
    fastapi_version: str = ""
    gemini_configured: bool = False
    gemini_model: str = ""


class AdminVolumetryCounts(BaseModel):
    """Database row counters across core domain tables."""

    users_total: int = 0
    users_active: int = 0
    households_total: int = 0
    foods_ciqual: int = 0
    foods_off: int = 0
    foods_custom: int = 0
    recipes_total: int = 0
    food_logs_total: int = 0
    weigh_ins_total: int = 0


class AdminAiFeatureStat(BaseModel):
    """Per-feature AI call breakdown."""

    feature: str
    calls_today: int = 0
    calls_7d: int = 0
    calls_30d: int = 0
    errors_7d: int = 0
    avg_latency_ms: int = 0


class AdminAiTelemetry(BaseModel):
    """Aggregated AI usage metrics and daily global quota status."""

    ai_enabled: bool = True
    calls_today: int = 0
    calls_7d: int = 0
    calls_30d: int = 0
    errors_7d: int = 0
    quota_blocked_7d: int = 0
    error_rate_7d: float = 0.0
    tokens_7d: int = 0
    prompt_tokens_7d: int = 0
    response_tokens_7d: int = 0
    global_daily_limit: int = 150
    global_remaining_today: int | None = None
    by_feature: list[AdminAiFeatureStat] = Field(default_factory=list)


class AdminAiLogItem(BaseModel):
    """Single row from `ai_usage_logs` joined with optional user identity."""

    id: UUID
    user_id: UUID | None = None
    username: str | None = None
    display_name: str | None = None
    feature: str
    model: str
    prompt_tokens: int | None = None
    response_tokens: int | None = None
    latency_ms: int = 0
    status: str
    error_message: str | None = None
    created_at: datetime


class AdminAiLogsResponse(BaseModel):
    """Paginated/filtered AI invocation journal."""

    total: int = 0
    items: list[AdminAiLogItem] = Field(default_factory=list)


class AdminPurgeAiLogsResponse(BaseModel):
    """Result of purging aged AI telemetry logs."""

    deleted_count: int
    older_than_days: int
    message: str


class AdminHouseholdItem(BaseModel):
    """Household summary with live membership and library counters."""

    id: int
    name: str
    created_at: datetime
    members_count: int = 0
    member_count: int = 0
    recipes_count: int = 0
    custom_foods_count: int = 0


class AdminUserItem(BaseModel):
    """Rich user account summary exposed in the Sysadmin Console."""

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
    last_active_at: datetime | None = None
    ai_calls_today: int = 0
    ai_calls_7d: int = 0
    ai_daily_limit_override: int | None = None
    food_logs_count: int = 0
    token_version: int = 1


class AdminSettingsResponse(BaseModel):
    """Serialized global admin & AI settings."""

    allow_public_registration: bool = False
    ai_enabled: bool = True
    ai_daily_limit_default: int = 15
    ai_global_daily_limit: int = 150
    maintenance_banner: str = ""


class AdminSettingsUpdateRequest(BaseModel):
    """Partial update payload for global admin & AI settings."""

    allow_public_registration: bool | None = None
    ai_enabled: bool | None = None
    ai_daily_limit_default: int | None = Field(default=None, ge=0, le=10000)
    ai_global_daily_limit: int | None = Field(default=None, ge=0, le=100000)
    maintenance_banner: str | None = Field(default=None, max_length=500)


class AdminOverviewResponse(BaseModel):
    """Complete Sysadmin Cockpit payload."""

    system: AdminSystemHealth
    counts: AdminVolumetryCounts
    ai_telemetry: AdminAiTelemetry
    settings: AdminSettingsResponse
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
    ai_daily_limit_override: int | None = Field(default=None, ge=0, le=10000)


class AdminUpdateUserRequest(BaseModel):
    """Payload to update a user's identity, household, quota override, active or admin status."""

    display_name: str | None = Field(default=None, min_length=1, max_length=120)
    username: str | None = Field(default=None, min_length=2, max_length=64)
    email: str | None = Field(default=None, max_length=255)
    household_id: int | None = None
    is_active: bool | None = None
    is_admin: bool | None = None
    ai_daily_limit_override: int | None = Field(default=None, ge=0, le=10000)


class AdminResetPasswordRequest(BaseModel):
    """Payload to reset a user's password and revoke existing sessions."""

    new_password: str = Field(..., min_length=6, max_length=128)


class AdminHouseholdCreateRequest(BaseModel):
    """Payload to create a new household."""

    name: str = Field(..., min_length=1, max_length=120)


class AdminHouseholdUpdateRequest(BaseModel):
    """Payload to rename an existing household."""

    name: str = Field(..., min_length=1, max_length=120)


class AppConfigResponse(BaseModel):
    """Lightweight public/authenticated runtime configuration for the client shell."""

    allow_public_registration: bool = False
    ai_enabled: bool = True
    maintenance_banner: str = ""
