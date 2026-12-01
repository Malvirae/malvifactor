import time as time_mod
from datetime import date, timedelta
from typing import Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Request, status
from sqlalchemy import desc, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_current_user
from app.api.v1.foods import _custom_household_filter, _visibility_filter
from app.api.v1.profile import _get_or_create_profile
from app.api.v1.recipes import _get_accessible_recipe
from app.core.config import settings
from app.core.database import get_db
from app.core.timezone import local_day_end, local_day_start, local_today, to_local_date
from app.models.ai_usage import AiDiagnostic
from app.models.food import Food, FoodSource
from app.models.tracking import FoodLog, WeightLog
from app.models.user import User
from app.schemas.ai import (
    Diagnostic30dResponse,
    DiagnosticLatestResponse,
    DiagnosticPatternItem,
    ImportedRecipeIngredient,
    MenuRecommendationItem,
    MenuScanResponse,
    RecipeImportResponse,
    RecipeOptimizeRequest,
    RecipeOptimizeResponse,
    RecipeOptimizeSwap,
    RecipePerServingMacros,
    RemainingMacroBudget,
)
from app.schemas.food import FoodResponse
from app.services.ai_tools_service import (
    AiToolNotConfiguredError,
    AiToolUpstreamError,
    LocalFoodCandidate,
    aggregate_30d_metrics,
    can_refresh_diagnostic,
    generate_diagnostic_30d_with_gemini,
    hours_until_diagnostic_refresh,
    import_recipe_with_gemini,
    match_ingredient_candidate,
    optimize_recipe_with_gemini,
    scan_menu_with_gemini,
    tokenize_match_query,
)
from app.services.ai_usage_service import (
    AI_FEATURE_DIAGNOSTIC_30D,
    AI_FEATURE_MENU_SCAN,
    AI_FEATURE_RECIPE_IMPORT,
    AI_FEATURE_RECIPE_OPTIMIZE,
    AI_STATUS_ERROR,
    AI_STATUS_OK,
    check_ai_quota,
    record_ai_usage,
)
from app.services.label_vision_service import (
    MAX_LABEL_IMAGE_BYTES,
    decode_base64_image,
    detect_image_mime_type,
)
from app.services.tdee_engine import (
    compute_daily_tdee_series,
    get_target_history_rows,
    get_targets_for_date,
)

router = APIRouter(prefix="/ai", tags=["ai"])


async def _parse_text_and_image_request(
    request: Request,
    *,
    text_field: str = "text",
) -> tuple[str | None, bytes | None, str | None]:
    """Parse multipart/form-data OR JSON payload with optional text/note + image."""
    content_type = (request.headers.get("content-type") or "").lower()
    text_value: str | None = None
    image_bytes: bytes | None = None
    declared_mime: str | None = None

    if "multipart/form-data" in content_type:
        form = await request.form()
        raw_text = form.get(text_field) or form.get("note") or form.get("text")
        if raw_text is not None and isinstance(raw_text, str):
            text_value = raw_text.strip() or None
        upload = form.get("image") or form.get("file")
        if upload is not None and hasattr(upload, "read"):
            raw_bytes = await upload.read()
            if raw_bytes:
                image_bytes = raw_bytes
                declared_mime = getattr(upload, "content_type", None)
    else:
        try:
            body = await request.json()
        except Exception as exc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Requête invalide : envoyez un formulaire multipart ou un JSON valide.",
            ) from exc
        if not isinstance(body, dict):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Corps JSON invalide.",
            )
        raw_text = body.get(text_field) or body.get("note") or body.get("text")
        if raw_text is not None:
            text_value = str(raw_text).strip() or None
        raw_b64 = body.get("image_base64")
        if raw_b64:
            try:
                image_bytes, uri_mime = decode_base64_image(str(raw_b64))
            except ValueError as exc:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail=str(exc),
                ) from exc
            declared_mime = body.get("mime_type") or uri_mime

    resolved_mime: str | None = None
    if image_bytes is not None:
        if len(image_bytes) > MAX_LABEL_IMAGE_BYTES:
            raise HTTPException(
                status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                detail="Image trop volumineuse (maximum 8 Mo).",
            )
        try:
            resolved_mime = detect_image_mime_type(image_bytes, declared_mime)
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=str(exc),
            ) from exc

    return text_value, image_bytes, resolved_mime


async def _match_local_food(
    db: AsyncSession,
    *,
    user: User,
    search_query: str,
    raw_name: str,
    household_custom_foods: list[Food],
) -> tuple[Food | None, Literal["custom", "ciqual", "off"] | None]:
    """Match an ingredient name against household custom foods, Ciqual, and OFF."""
    tokens = tokenize_match_query(search_query) or tokenize_match_query(raw_name)
    if not tokens:
        return None, None

    # Fetch candidate foods from Ciqual / OFF matching the top informative tokens
    visibility = _visibility_filter(user)
    primary_tokens = sorted(tokens, key=len, reverse=True)[:3]
    token_clauses = [
        func.unaccent(Food.name).ilike(f"%{tok}%") for tok in primary_tokens
    ]
    res = await db.execute(
        select(Food)
        .where(
            visibility,
            Food.source != FoodSource.CUSTOM,
            or_(*token_clauses),
        )
        .limit(90)
    )
    catalog_foods = list(res.scalars().all())

    all_foods_by_id: dict[UUID, Food] = {}
    candidates: list[LocalFoodCandidate] = []
    for f in [*household_custom_foods, *catalog_foods]:
        if f.id in all_foods_by_id:
            continue
        all_foods_by_id[f.id] = f
        candidates.append(
            LocalFoodCandidate(
                id=f.id,
                name=f.name,
                brand=f.brand,
                source=f.source.value,
                household_id=f.household_id,
            )
        )

    matched = match_ingredient_candidate(
        search_query=search_query,
        raw_name=raw_name,
        candidates=candidates,
    )
    if matched is None:
        return None, None

    matched_food = all_foods_by_id.get(matched.id)
    if matched_food is None:
        return None, None
    source_str: Literal["custom", "ciqual", "off"] = (
        "custom"
        if matched_food.source == FoodSource.CUSTOM
        else ("ciqual" if matched_food.source == FoodSource.CIQUAL else "off")
    )
    return matched_food, source_str


def _serialize_diagnostic(diag: AiDiagnostic) -> Diagnostic30dResponse:
    result = diag.result_json if isinstance(diag.result_json, dict) else {}
    raw_patterns = result.get("patterns") if isinstance(result.get("patterns"), list) else []
    patterns = [
        DiagnosticPatternItem(
            emoji=str(p.get("emoji") or "📊"),
            title=str(p.get("title") or "Constat"),
            detail=str(p.get("detail") or ""),
        )
        for p in raw_patterns
        if isinstance(p, dict) and p.get("detail")
    ]
    raw_actions = (
        result.get("action_plan") if isinstance(result.get("action_plan"), list) else []
    )
    actions = [str(a) for a in raw_actions if str(a).strip()]

    return Diagnostic30dResponse(
        id=diag.id,
        period_start=diag.period_start,
        period_end=diag.period_end,
        created_at=diag.created_at,
        can_refresh=can_refresh_diagnostic(diag.created_at),
        hours_until_refresh=hours_until_diagnostic_refresh(diag.created_at),
        metrics=diag.metrics_json if isinstance(diag.metrics_json, dict) else {},
        headline=str(result.get("headline") or "Bilan des 30 derniers jours"),
        overview=str(result.get("overview") or ""),
        patterns=patterns,
        action_plan=actions,
    )


@router.post("/menu-scan", response_model=MenuScanResponse)
async def scan_restaurant_menu(
    request: Request,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> MenuScanResponse:
    """Analyze a restaurant menu photo against today's remaining calorie & macro budget."""
    note, image_bytes, resolved_mime = await _parse_text_and_image_request(
        request, text_field="note"
    )
    if not image_bytes:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Prends ou choisis une photo de la carte du restaurant.",
        )

    model_name = settings.GEMINI_VISION_MODEL
    await check_ai_quota(db, current_user, AI_FEATURE_MENU_SCAN, model=model_name)

    if not settings.GEMINI_API_KEY or not settings.GEMINI_API_KEY.strip():
        msg = "Service IA non configuré (GEMINI_API_KEY absente)."
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_MENU_SCAN,
            model=model_name,
            latency_ms=0,
            status=AI_STATUS_ERROR,
            error_message=msg,
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={"code": "ai_not_configured", "message": msg},
        )

    today = local_today()
    profile = await _get_or_create_profile(db, current_user)
    day_targets = await get_targets_for_date(db, current_user.id, today, profile)

    consumed_row = (
        await db.execute(
            select(
                func.coalesce(func.sum(FoodLog.kcal), 0.0),
                func.coalesce(func.sum(FoodLog.protein_g), 0.0),
                func.coalesce(func.sum(FoodLog.fat_g), 0.0),
                func.coalesce(func.sum(FoodLog.carbs_g), 0.0),
            ).where(
                FoodLog.user_id == current_user.id,
                FoodLog.logged_date == today,
            )
        )
    ).one()

    consumed_kcal = round(float(consumed_row[0] or 0.0), 1)
    consumed_p = round(float(consumed_row[1] or 0.0), 1)
    consumed_f = round(float(consumed_row[2] or 0.0), 1)
    consumed_c = round(float(consumed_row[3] or 0.0), 1)

    rem_kcal = round(day_targets.calorie_target - consumed_kcal, 1)
    rem_p = round(day_targets.protein_g - consumed_p, 1)
    rem_f = round(day_targets.fat_g - consumed_f, 1)
    rem_c = round(day_targets.carbs_g - consumed_c, 1)

    usage_meta: dict[str, int | None] = {}
    t0 = time_mod.perf_counter()
    try:
        parsed = await scan_menu_with_gemini(
            image_bytes=image_bytes,
            mime_type=resolved_mime,
            remaining_kcal=max(0.0, rem_kcal),
            remaining_protein_g=max(0.0, rem_p),
            remaining_fat_g=max(0.0, rem_f),
            remaining_carbs_g=max(0.0, rem_c),
            goal_type=profile.goal_type.value,
            note=note,
            api_key=settings.GEMINI_API_KEY,
            model=model_name,
            usage_out=usage_meta,
        )
    except AiToolNotConfiguredError as exc:
        latency_ms = int((time_mod.perf_counter() - t0) * 1000)
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_MENU_SCAN,
            model=model_name,
            latency_ms=latency_ms,
            status=AI_STATUS_ERROR,
            error_message=str(exc),
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={"code": "ai_not_configured", "message": str(exc)},
        ) from exc
    except AiToolUpstreamError as exc:
        latency_ms = int((time_mod.perf_counter() - t0) * 1000)
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_MENU_SCAN,
            model=model_name,
            latency_ms=latency_ms,
            status=AI_STATUS_ERROR,
            prompt_tokens=usage_meta.get("prompt_tokens"),
            response_tokens=usage_meta.get("response_tokens"),
            error_message=str(exc),
        )
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=str(exc),
        ) from exc
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(exc),
        ) from exc

    latency_ms = int((time_mod.perf_counter() - t0) * 1000)
    await record_ai_usage(
        db,
        user_id=current_user.id,
        feature=AI_FEATURE_MENU_SCAN,
        model=model_name,
        latency_ms=latency_ms,
        status=AI_STATUS_OK,
        prompt_tokens=usage_meta.get("prompt_tokens"),
        response_tokens=usage_meta.get("response_tokens"),
    )

    return MenuScanResponse(
        summary=parsed["summary"],
        remaining_budget=RemainingMacroBudget(
            target_kcal=round(day_targets.calorie_target, 1),
            consumed_kcal=consumed_kcal,
            remaining_kcal=rem_kcal,
            remaining_protein_g=rem_p,
            remaining_fat_g=rem_f,
            remaining_carbs_g=rem_c,
        ),
        recommendations=[
            MenuRecommendationItem(**rec) for rec in parsed["recommendations"]
        ],
    )


@router.get("/diagnostic-30d/latest", response_model=DiagnosticLatestResponse)
async def get_latest_diagnostic_30d(
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> DiagnosticLatestResponse:
    """Return the latest cached 30-day AI diagnostic without calling Gemini (0 quota)."""
    res = await db.execute(
        select(AiDiagnostic)
        .where(AiDiagnostic.user_id == current_user.id)
        .order_by(desc(AiDiagnostic.created_at))
        .limit(1)
    )
    latest = res.scalar_one_or_none()
    if latest is None:
        return DiagnosticLatestResponse(
            has_diagnostic=False,
            can_refresh=True,
            hours_until_refresh=0,
            diagnostic=None,
        )

    serialized = _serialize_diagnostic(latest)
    return DiagnosticLatestResponse(
        has_diagnostic=True,
        can_refresh=serialized.can_refresh,
        hours_until_refresh=serialized.hours_until_refresh,
        diagnostic=serialized,
    )


@router.post("/diagnostic-30d", response_model=Diagnostic30dResponse)
async def create_diagnostic_30d(
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> Diagnostic30dResponse:
    """Pre-aggregate the last 30 days in Python, call Gemini once, and cache in `ai_diagnostics`."""
    today = local_today()
    period_start = today - timedelta(days=29)
    period_end = today

    profile = await _get_or_create_profile(db, current_user)

    # 1. Daily nutrition totals over the last 30 calendar days
    logs_rows = (
        await db.execute(
            select(
                FoodLog.logged_date,
                func.coalesce(func.sum(FoodLog.kcal), 0.0),
                func.coalesce(func.sum(FoodLog.protein_g), 0.0),
                func.coalesce(func.sum(FoodLog.fat_g), 0.0),
                func.coalesce(func.sum(FoodLog.carbs_g), 0.0),
            )
            .where(
                FoodLog.user_id == current_user.id,
                FoodLog.logged_date >= period_start,
                FoodLog.logged_date <= period_end,
            )
            .group_by(FoodLog.logged_date)
        )
    ).all()
    daily_intake: dict[date, tuple[float, float, float, float]] = {
        row[0]: (
            float(row[1] or 0.0),
            float(row[2] or 0.0),
            float(row[3] or 0.0),
            float(row[4] or 0.0),
        )
        for row in logs_rows
    }

    # 2. Versioned daily targets over [period_start, period_end]
    history_rows = await get_target_history_rows(db, current_user.id, period_end)
    fallback_target = (
        float(profile.current_calorie_target),
        float(profile.current_protein_g),
        float(profile.current_fat_g),
        float(profile.current_carbs_g),
    )
    earliest_target = (
        (
            float(history_rows[0].target_kcal),
            float(history_rows[0].target_protein_g),
            float(history_rows[0].target_fat_g),
            float(history_rows[0].target_carbs_g),
        )
        if history_rows
        else fallback_target
    )
    daily_targets: dict[date, tuple[float, float, float, float]] = {}
    hist_idx = 0
    active_target: tuple[float, float, float, float] | None = None
    cursor = period_start
    while cursor <= period_end:
        while (
            hist_idx < len(history_rows)
            and history_rows[hist_idx].effective_from <= cursor
        ):
            r = history_rows[hist_idx]
            active_target = (
                float(r.target_kcal),
                float(r.target_protein_g),
                float(r.target_fat_g),
                float(r.target_carbs_g),
            )
            hist_idx += 1
        daily_targets[cursor] = active_target or earliest_target
        cursor += timedelta(days=1)

    # 3. Weight points in the 30-day window
    weight_rows = (
        await db.execute(
            select(WeightLog)
            .where(
                WeightLog.user_id == current_user.id,
                WeightLog.measured_at >= local_day_start(period_start),
                WeightLog.measured_at <= local_day_end(period_end),
            )
            .order_by(WeightLog.measured_at.asc())
        )
    ).scalars().all()
    weight_points = [
        (to_local_date(w.measured_at), float(w.weight_kg), w.trend_weight_kg)
        for w in weight_rows
    ]

    # 4. Adaptive TDEE start vs end across the 30-day window
    tdee_series = await compute_daily_tdee_series(
        db,
        profile,
        start_date=period_start,
        end_date=period_end,
    )
    window_tdees = [
        val
        for day, val in sorted(tdee_series.daily_tdee.items())
        if period_start <= day <= period_end and val > 0
    ]
    tdee_start = window_tdees[0] if window_tdees else profile.initial_tdee_kcal
    tdee_end = (
        window_tdees[-1]
        if window_tdees
        else (tdee_series.latest_tdee_kcal or profile.current_tdee_kcal)
    )

    # 5. Pre-aggregate (raises ValueError -> 400 if < 7 logged days, BEFORE spending quota!)
    try:
        metrics = aggregate_30d_metrics(
            period_start=period_start,
            period_end=period_end,
            daily_intake=daily_intake,
            daily_targets=daily_targets,
            weight_points=weight_points,
            tdee_start_kcal=tdee_start,
            tdee_end_kcal=tdee_end,
            goal_type=profile.goal_type.value,
            target_rate_kg_per_week=profile.target_rate_kg_per_week,
        )
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(exc),
        ) from exc

    model_name = settings.GEMINI_VISION_MODEL
    await check_ai_quota(
        db, current_user, AI_FEATURE_DIAGNOSTIC_30D, model=model_name
    )

    if not settings.GEMINI_API_KEY or not settings.GEMINI_API_KEY.strip():
        msg = "Service IA non configuré (GEMINI_API_KEY absente)."
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_DIAGNOSTIC_30D,
            model=model_name,
            latency_ms=0,
            status=AI_STATUS_ERROR,
            error_message=msg,
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={"code": "ai_not_configured", "message": msg},
        )

    usage_meta: dict[str, int | None] = {}
    t0 = time_mod.perf_counter()
    try:
        result_json = await generate_diagnostic_30d_with_gemini(
            metrics=metrics,
            api_key=settings.GEMINI_API_KEY,
            model=model_name,
            usage_out=usage_meta,
        )
    except AiToolNotConfiguredError as exc:
        latency_ms = int((time_mod.perf_counter() - t0) * 1000)
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_DIAGNOSTIC_30D,
            model=model_name,
            latency_ms=latency_ms,
            status=AI_STATUS_ERROR,
            error_message=str(exc),
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={"code": "ai_not_configured", "message": str(exc)},
        ) from exc
    except AiToolUpstreamError as exc:
        latency_ms = int((time_mod.perf_counter() - t0) * 1000)
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_DIAGNOSTIC_30D,
            model=model_name,
            latency_ms=latency_ms,
            status=AI_STATUS_ERROR,
            prompt_tokens=usage_meta.get("prompt_tokens"),
            response_tokens=usage_meta.get("response_tokens"),
            error_message=str(exc),
        )
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=str(exc),
        ) from exc

    latency_ms = int((time_mod.perf_counter() - t0) * 1000)
    await record_ai_usage(
        db,
        user_id=current_user.id,
        feature=AI_FEATURE_DIAGNOSTIC_30D,
        model=model_name,
        latency_ms=latency_ms,
        status=AI_STATUS_OK,
        prompt_tokens=usage_meta.get("prompt_tokens"),
        response_tokens=usage_meta.get("response_tokens"),
    )

    diag = AiDiagnostic(
        user_id=current_user.id,
        period_start=period_start,
        period_end=period_end,
        metrics_json=metrics,
        result_json=result_json,
    )
    db.add(diag)
    await db.commit()
    await db.refresh(diag)
    return _serialize_diagnostic(diag)


@router.post("/recipe-import", response_model=RecipeImportResponse)
async def import_recipe_ai(
    request: Request,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> RecipeImportResponse:
    """Parse pasted recipe text and/or photo with Gemini and match ingredients locally."""
    text_input, image_bytes, resolved_mime = await _parse_text_and_image_request(
        request, text_field="text"
    )
    if not text_input and not image_bytes:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Collez le texte d'une recette, ajoutez une photo/capture, ou combinez les deux.",
        )

    model_name = settings.GEMINI_VISION_MODEL
    await check_ai_quota(
        db, current_user, AI_FEATURE_RECIPE_IMPORT, model=model_name
    )

    if not settings.GEMINI_API_KEY or not settings.GEMINI_API_KEY.strip():
        msg = "Service IA non configuré (GEMINI_API_KEY absente)."
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_RECIPE_IMPORT,
            model=model_name,
            latency_ms=0,
            status=AI_STATUS_ERROR,
            error_message=msg,
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={"code": "ai_not_configured", "message": msg},
        )

    usage_meta: dict[str, int | None] = {}
    t0 = time_mod.perf_counter()
    try:
        extracted = await import_recipe_with_gemini(
            text=text_input,
            image_bytes=image_bytes,
            mime_type=resolved_mime,
            api_key=settings.GEMINI_API_KEY,
            model=model_name,
            usage_out=usage_meta,
        )
    except AiToolNotConfiguredError as exc:
        latency_ms = int((time_mod.perf_counter() - t0) * 1000)
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_RECIPE_IMPORT,
            model=model_name,
            latency_ms=latency_ms,
            status=AI_STATUS_ERROR,
            error_message=str(exc),
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={"code": "ai_not_configured", "message": str(exc)},
        ) from exc
    except AiToolUpstreamError as exc:
        latency_ms = int((time_mod.perf_counter() - t0) * 1000)
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_RECIPE_IMPORT,
            model=model_name,
            latency_ms=latency_ms,
            status=AI_STATUS_ERROR,
            prompt_tokens=usage_meta.get("prompt_tokens"),
            response_tokens=usage_meta.get("response_tokens"),
            error_message=str(exc),
        )
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=str(exc),
        ) from exc
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(exc),
        ) from exc

    latency_ms = int((time_mod.perf_counter() - t0) * 1000)
    await record_ai_usage(
        db,
        user_id=current_user.id,
        feature=AI_FEATURE_RECIPE_IMPORT,
        model=model_name,
        latency_ms=latency_ms,
        status=AI_STATUS_OK,
        prompt_tokens=usage_meta.get("prompt_tokens"),
        response_tokens=usage_meta.get("response_tokens"),
    )

    # Pre-load all custom foods of the user's household once (priority #1)
    custom_res = await db.execute(
        select(Food).where(_custom_household_filter(current_user))
    )
    household_custom_foods = list(custom_res.scalars().all())

    resolved_ingredients: list[ImportedRecipeIngredient] = []
    matched_count = 0
    unmatched_count = 0

    for ing in extracted["ingredients"]:
        matched_food, match_source = await _match_local_food(
            db,
            user=current_user,
            search_query=ing["search_query"],
            raw_name=ing["raw_name"],
            household_custom_foods=household_custom_foods,
        )
        if matched_food is not None:
            matched_count += 1
            resolved_ingredients.append(
                ImportedRecipeIngredient(
                    raw_name=ing["raw_name"],
                    search_query=ing["search_query"],
                    quantity_g=ing["quantity_g"],
                    unmatched=False,
                    match_source=match_source,
                    matched_food=FoodResponse.model_validate(matched_food),
                    fallback_kcal_100g=ing["fallback_kcal_100g"],
                    fallback_protein_100g=ing["fallback_protein_100g"],
                    fallback_fat_100g=ing["fallback_fat_100g"],
                    fallback_carbs_100g=ing["fallback_carbs_100g"],
                )
            )
        else:
            unmatched_count += 1
            resolved_ingredients.append(
                ImportedRecipeIngredient(
                    raw_name=ing["raw_name"],
                    search_query=ing["search_query"],
                    quantity_g=ing["quantity_g"],
                    unmatched=True,
                    match_source=None,
                    matched_food=None,
                    fallback_kcal_100g=ing["fallback_kcal_100g"],
                    fallback_protein_100g=ing["fallback_protein_100g"],
                    fallback_fat_100g=ing["fallback_fat_100g"],
                    fallback_carbs_100g=ing["fallback_carbs_100g"],
                )
            )

    return RecipeImportResponse(
        name=extracted["name"],
        servings=extracted["servings"],
        matched_count=matched_count,
        unmatched_count=unmatched_count,
        ingredients=resolved_ingredients,
    )


@router.post("/recipe-optimize", response_model=RecipeOptimizeResponse)
async def optimize_recipe_ai(
    payload: RecipeOptimizeRequest,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> RecipeOptimizeResponse:
    """Suggest targeted ingredient swaps to boost protein or cut calories on an existing recipe."""
    recipe = await _get_accessible_recipe(db, payload.recipe_id, current_user)
    if not recipe.ingredients:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Cette recette ne contient aucun ingrédient à optimiser.",
        )

    model_name = settings.GEMINI_VISION_MODEL
    await check_ai_quota(
        db, current_user, AI_FEATURE_RECIPE_OPTIMIZE, model=model_name
    )

    if not settings.GEMINI_API_KEY or not settings.GEMINI_API_KEY.strip():
        msg = "Service IA non configuré (GEMINI_API_KEY absente)."
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_RECIPE_OPTIMIZE,
            model=model_name,
            latency_ms=0,
            status=AI_STATUS_ERROR,
            error_message=msg,
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={"code": "ai_not_configured", "message": msg},
        )

    servings = float(recipe.servings_count) if recipe.servings_count > 0 else 1.0
    serving_weight_g = float(recipe.total_weight_g) / servings
    factor = serving_weight_g / 100.0
    current_per_serving = {
        "kcal": round(recipe.kcal_per_100g * factor, 1),
        "protein_g": round(recipe.protein_per_100g * factor, 1),
        "fat_g": round(recipe.fat_per_100g * factor, 1),
        "carbs_g": round(recipe.carbs_per_100g * factor, 1),
    }
    ingredients_summary = [
        {"name": ing.food.name, "quantity_g": round(float(ing.quantity_g), 1)}
        for ing in recipe.ingredients
        if ing.food is not None
    ]

    usage_meta: dict[str, int | None] = {}
    t0 = time_mod.perf_counter()
    try:
        optimized = await optimize_recipe_with_gemini(
            recipe_name=recipe.name,
            servings_count=servings,
            per_serving_macros=current_per_serving,
            ingredients_summary=ingredients_summary,
            goal=payload.goal,
            api_key=settings.GEMINI_API_KEY,
            model=model_name,
            usage_out=usage_meta,
        )
    except AiToolNotConfiguredError as exc:
        latency_ms = int((time_mod.perf_counter() - t0) * 1000)
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_RECIPE_OPTIMIZE,
            model=model_name,
            latency_ms=latency_ms,
            status=AI_STATUS_ERROR,
            error_message=str(exc),
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={"code": "ai_not_configured", "message": str(exc)},
        ) from exc
    except AiToolUpstreamError as exc:
        latency_ms = int((time_mod.perf_counter() - t0) * 1000)
        await record_ai_usage(
            db,
            user_id=current_user.id,
            feature=AI_FEATURE_RECIPE_OPTIMIZE,
            model=model_name,
            latency_ms=latency_ms,
            status=AI_STATUS_ERROR,
            prompt_tokens=usage_meta.get("prompt_tokens"),
            response_tokens=usage_meta.get("response_tokens"),
            error_message=str(exc),
        )
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=str(exc),
        ) from exc

    latency_ms = int((time_mod.perf_counter() - t0) * 1000)
    await record_ai_usage(
        db,
        user_id=current_user.id,
        feature=AI_FEATURE_RECIPE_OPTIMIZE,
        model=model_name,
        latency_ms=latency_ms,
        status=AI_STATUS_OK,
        prompt_tokens=usage_meta.get("prompt_tokens"),
        response_tokens=usage_meta.get("response_tokens"),
    )

    custom_res = await db.execute(
        select(Food).where(_custom_household_filter(current_user))
    )
    household_custom_foods = list(custom_res.scalars().all())

    swaps_out: list[RecipeOptimizeSwap] = []
    for swap in optimized["swaps"]:
        matched_food, match_source = await _match_local_food(
            db,
            user=current_user,
            search_query=swap["suggested_ingredient"],
            raw_name=swap["suggested_ingredient"],
            household_custom_foods=household_custom_foods,
        )
        swaps_out.append(
            RecipeOptimizeSwap(
                action=swap["action"],
                original_ingredient=swap["original_ingredient"],
                suggested_ingredient=swap["suggested_ingredient"],
                suggested_quantity_g=swap["suggested_quantity_g"],
                reason=swap["reason"],
                match_source=match_source,
                matched_food=(
                    FoodResponse.model_validate(matched_food)
                    if matched_food is not None
                    else None
                ),
            )
        )

    return RecipeOptimizeResponse(
        recipe_id=recipe.id,
        recipe_name=recipe.name,
        goal=payload.goal,
        summary=optimized["summary"],
        current_per_serving=RecipePerServingMacros(**current_per_serving),
        estimated_new_per_serving=RecipePerServingMacros(
            **optimized["estimated_new_per_serving"]
        ),
        swaps=swaps_out,
    )
