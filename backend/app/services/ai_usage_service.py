"""Centralized AI telemetry, Gemini token extraction, and quota enforcement service.

Core quota evaluation, Europe/Paris day-boundary computation, and Gemini
`usageMetadata` parsing use strictly the Python standard library so unit tests
execute locally without FastAPI or SQLAlchemy installed. Database and HTTP
exceptions are imported lazily inside the async helpers.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from typing import TYPE_CHECKING, Any
from uuid import UUID

from app.core.timezone import APP_TZ, local_day_start, local_now
from app.services.access_control import (
    DEFAULT_AI_DAILY_LIMIT_DEFAULT,
    DEFAULT_AI_ENABLED,
    DEFAULT_AI_GLOBAL_DAILY_LIMIT,
    SETTING_AI_DAILY_LIMIT_DEFAULT,
    SETTING_AI_ENABLED,
    SETTING_AI_GLOBAL_DAILY_LIMIT,
    parse_bool_setting,
    parse_non_negative_int_setting,
)

if TYPE_CHECKING:
    from sqlalchemy.ext.asyncio import AsyncSession

    from app.models.user import User

AI_FEATURE_FOOD_ESTIMATE = "food_estimate"
AI_FEATURE_LABEL_SCAN = "label_scan"
AI_FEATURE_MENU_SCAN = "menu_scan"
AI_FEATURE_RECIPE_IMPORT = "recipe_import"
AI_FEATURE_RECIPE_OPTIMIZE = "recipe_optimize"
AI_FEATURE_DIAGNOSTIC_30D = "diagnostic_30d"

KNOWN_AI_FEATURES: tuple[str, ...] = (
    AI_FEATURE_FOOD_ESTIMATE,
    AI_FEATURE_LABEL_SCAN,
    AI_FEATURE_MENU_SCAN,
    AI_FEATURE_RECIPE_IMPORT,
    AI_FEATURE_RECIPE_OPTIMIZE,
    AI_FEATURE_DIAGNOSTIC_30D,
)

AI_STATUS_OK = "ok"
AI_STATUS_ERROR = "error"
AI_STATUS_QUOTA_BLOCKED = "quota_blocked"

ERR_AI_DISABLED = (
    "Les fonctions IA sont temporairement désactivées par l'administrateur."
)


@dataclass(frozen=True, slots=True)
class AiQuotaConfig:
    """Resolved global AI quota settings loaded from `app_settings`."""

    ai_enabled: bool = DEFAULT_AI_ENABLED
    ai_daily_limit_default: int = DEFAULT_AI_DAILY_LIMIT_DEFAULT
    ai_global_daily_limit: int = DEFAULT_AI_GLOBAL_DAILY_LIMIT


@dataclass(frozen=True, slots=True)
class AiQuotaDecision:
    """Deterministic result of checking AI kill switch and daily quotas."""

    allowed: bool
    http_status: int | None
    code: str | None
    message: str | None
    should_log_quota_blocked: bool
    effective_user_limit: int
    effective_global_limit: int
    user_used_today: int
    global_used_today: int
    user_remaining_today: int | None
    global_remaining_today: int | None


def resolve_effective_user_daily_limit(
    user_override: int | None,
    default_limit: int,
) -> int:
    """Resolve effective per-user daily quota (`0` means unlimited)."""
    if user_override is not None:
        return max(0, int(user_override))
    return max(0, int(default_limit))


def paris_day_utc_bounds(
    reference_dt: datetime | None = None,
) -> tuple[datetime, datetime]:
    """Return `[start_utc, end_utc)` covering the current Europe/Paris calendar day."""
    ref = reference_dt if reference_dt is not None else local_now()
    if ref.tzinfo is None:
        ref_paris = ref.replace(tzinfo=APP_TZ)
    else:
        ref_paris = ref.astimezone(APP_TZ)
    today_paris = ref_paris.date()
    start_paris = local_day_start(today_paris)
    next_day_paris = local_day_start(today_paris + timedelta(days=1))
    return start_paris.astimezone(UTC), next_day_paris.astimezone(UTC)


def extract_gemini_usage_tokens(
    envelope: dict[str, Any] | None,
) -> tuple[int | None, int | None]:
    """Extract `(prompt_tokens, response_tokens)` from a Gemini REST response envelope."""
    if not isinstance(envelope, dict):
        return None, None
    meta = envelope.get("usageMetadata") or envelope.get("usage_metadata")
    if not isinstance(meta, dict):
        return None, None

    def _safe_int(val: Any) -> int | None:
        if val is None or isinstance(val, bool):
            return None
        try:
            parsed = int(val)
            return parsed if parsed >= 0 else None
        except (TypeError, ValueError):
            return None

    prompt_tokens = _safe_int(
        meta.get("promptTokenCount", meta.get("prompt_token_count"))
    )
    response_tokens = _safe_int(
        meta.get(
            "candidatesTokenCount",
            meta.get("responseTokenCount", meta.get("candidates_token_count")),
        )
    )
    if response_tokens is None:
        total_tokens = _safe_int(
            meta.get("totalTokenCount", meta.get("total_token_count"))
        )
        if total_tokens is not None and prompt_tokens is not None:
            response_tokens = max(0, total_tokens - prompt_tokens)
    return prompt_tokens, response_tokens


def evaluate_ai_quota(
    *,
    ai_enabled: bool,
    global_daily_limit: int,
    default_user_daily_limit: int,
    user_daily_limit_override: int | None,
    global_used_today: int,
    user_used_today: int,
    feature: str = "",
) -> AiQuotaDecision:
    """Pure quota evaluator enforcing kill switch, global cap, and per-user cap."""
    _ = feature
    eff_global = max(0, int(global_daily_limit))
    eff_user = resolve_effective_user_daily_limit(
        user_daily_limit_override, default_user_daily_limit
    )
    used_global = max(0, int(global_used_today))
    used_user = max(0, int(user_used_today))

    global_rem = None if eff_global == 0 else max(0, eff_global - used_global)
    user_rem = None if eff_user == 0 else max(0, eff_user - used_user)

    if not ai_enabled:
        return AiQuotaDecision(
            allowed=False,
            http_status=503,
            code="ai_disabled",
            message=ERR_AI_DISABLED,
            should_log_quota_blocked=False,
            effective_user_limit=eff_user,
            effective_global_limit=eff_global,
            user_used_today=used_user,
            global_used_today=used_global,
            user_remaining_today=user_rem,
            global_remaining_today=global_rem,
        )

    if eff_global > 0 and used_global >= eff_global:
        return AiQuotaDecision(
            allowed=False,
            http_status=429,
            code="ai_global_quota_exceeded",
            message=(
                f"Le plafond IA global du serveur ({eff_global} appels/jour) "
                "est atteint pour aujourd'hui. Remise à zéro à minuit (00h00, heure de Paris)."
            ),
            should_log_quota_blocked=True,
            effective_user_limit=eff_user,
            effective_global_limit=eff_global,
            user_used_today=used_user,
            global_used_today=used_global,
            user_remaining_today=user_rem,
            global_remaining_today=0,
        )

    if eff_user > 0 and used_user >= eff_user:
        return AiQuotaDecision(
            allowed=False,
            http_status=429,
            code="ai_user_quota_exceeded",
            message=(
                f"Votre quota IA journalier est atteint ({used_user}/{eff_user} appels). "
                "Remise à zéro à minuit (00h00, heure de Paris)."
            ),
            should_log_quota_blocked=True,
            effective_user_limit=eff_user,
            effective_global_limit=eff_global,
            user_used_today=used_user,
            global_used_today=used_global,
            user_remaining_today=0,
            global_remaining_today=global_rem,
        )

    return AiQuotaDecision(
        allowed=True,
        http_status=None,
        code=None,
        message=None,
        should_log_quota_blocked=False,
        effective_user_limit=eff_user,
        effective_global_limit=eff_global,
        user_used_today=used_user,
        global_used_today=used_global,
        user_remaining_today=user_rem,
        global_remaining_today=global_rem,
    )


async def load_ai_settings(db: "AsyncSession") -> AiQuotaConfig:
    """Load global AI enablement and quota caps from `app_settings`."""
    from sqlalchemy import select

    from app.models.user import AppSetting

    keys = (
        SETTING_AI_ENABLED,
        SETTING_AI_DAILY_LIMIT_DEFAULT,
        SETTING_AI_GLOBAL_DAILY_LIMIT,
    )
    res = await db.execute(select(AppSetting).where(AppSetting.key.in_(keys)))
    by_key = {row.key: row.value for row in res.scalars().all()}
    return AiQuotaConfig(
        ai_enabled=parse_bool_setting(
            by_key.get(SETTING_AI_ENABLED), default=DEFAULT_AI_ENABLED
        ),
        ai_daily_limit_default=parse_non_negative_int_setting(
            by_key.get(SETTING_AI_DAILY_LIMIT_DEFAULT),
            default=DEFAULT_AI_DAILY_LIMIT_DEFAULT,
        ),
        ai_global_daily_limit=parse_non_negative_int_setting(
            by_key.get(SETTING_AI_GLOBAL_DAILY_LIMIT),
            default=DEFAULT_AI_GLOBAL_DAILY_LIMIT,
        ),
    )


async def record_ai_usage(
    db: "AsyncSession",
    user_id: UUID | None,
    feature: str,
    model: str,
    latency_ms: int,
    status: str,
    prompt_tokens: int | None = None,
    response_tokens: int | None = None,
    error_message: str | None = None,
) -> None:
    """Persist an `ai_usage_logs` audit entry safely."""
    from app.models.ai_usage import AiUsageLog

    clean_error = (error_message or "").strip()[:1000] or None
    entry = AiUsageLog(
        user_id=user_id,
        feature=(feature or "unknown")[:64],
        model=(model or "unknown")[:120],
        prompt_tokens=prompt_tokens,
        response_tokens=response_tokens,
        latency_ms=max(0, int(latency_ms)),
        status=(status or AI_STATUS_ERROR)[:32],
        error_message=clean_error,
    )
    db.add(entry)
    await db.commit()


async def check_ai_quota(
    db: "AsyncSession",
    user: "User",
    feature: str,
    *,
    model: str | None = None,
) -> AiQuotaDecision:
    """Check global kill switch, server daily cap, and user daily cap before calling Gemini.

    Logs `status='quota_blocked'` and raises HTTP 429 on quota breach, or raises
    HTTP 503 when AI is globally disabled by an administrator.
    """
    from fastapi import HTTPException
    from sqlalchemy import func, select

    from app.core.config import settings
    from app.models.ai_usage import AiUsageLog

    cfg = await load_ai_settings(db)
    day_start_utc, day_end_utc = paris_day_utc_bounds()

    global_used = int(
        (
            await db.execute(
                select(func.count(AiUsageLog.id)).where(
                    AiUsageLog.status == AI_STATUS_OK,
                    AiUsageLog.created_at >= day_start_utc,
                    AiUsageLog.created_at < day_end_utc,
                )
            )
        ).scalar_one()
        or 0
    )

    user_used = int(
        (
            await db.execute(
                select(func.count(AiUsageLog.id)).where(
                    AiUsageLog.user_id == user.id,
                    AiUsageLog.status == AI_STATUS_OK,
                    AiUsageLog.created_at >= day_start_utc,
                    AiUsageLog.created_at < day_end_utc,
                )
            )
        ).scalar_one()
        or 0
    )

    decision = evaluate_ai_quota(
        ai_enabled=cfg.ai_enabled,
        global_daily_limit=cfg.ai_global_daily_limit,
        default_user_daily_limit=cfg.ai_daily_limit_default,
        user_daily_limit_override=user.ai_daily_limit_override,
        global_used_today=global_used,
        user_used_today=user_used,
        feature=feature,
    )

    if not decision.allowed:
        if decision.should_log_quota_blocked:
            await record_ai_usage(
                db,
                user_id=user.id,
                feature=feature,
                model=model or settings.GEMINI_VISION_MODEL,
                latency_ms=0,
                status=AI_STATUS_QUOTA_BLOCKED,
                error_message=decision.message,
            )
        raise HTTPException(
            status_code=decision.http_status or 429,
            detail={
                "code": decision.code or "ai_quota_exceeded",
                "message": decision.message or "Quota IA dépassé.",
            },
        )

    return decision
