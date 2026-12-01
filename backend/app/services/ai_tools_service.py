"""On-demand low-consumption Gemini AI tools for MalviFactor v2.0.0.

Covers 4 features:
1. `menu_scan`: Restaurant menu photo scanner ranked against today's remaining macros.
2. `diagnostic_30d`: Pure-Python 30-day pre-aggregator + cached AI coach diagnostic.
3. `recipe_import`: Magic recipe parser (text and/or photo) + local DB matcher.
4. `recipe_optimize`: Targeted recipe optimizer (`more_protein` | `fewer_calories`).

All prompt builders, validators, 30-day aggregation math, and local food matching
rely strictly on the Python standard library so unit tests run locally without
third-party dependencies. `httpx` is imported lazily inside the HTTP helper.
"""

from __future__ import annotations

import base64
import difflib
import json
import re
import unicodedata
from dataclasses import dataclass
from datetime import UTC, date, datetime, timedelta
from typing import Any, Sequence

from app.services.ai_usage_service import extract_gemini_usage_tokens
from app.services.label_vision_service import (
    DEFAULT_GEMINI_VISION_MODEL,
    GEMINI_API_BASE_URL,
    MAX_LABEL_IMAGE_BYTES,
    LabelVisionUpstreamError,
    _clean_optional_text,
    _extract_json_dict,
    _parse_numeric,
    detect_image_mime_type,
    extract_text_from_gemini_envelope,
)

AI_TOOLS_TIMEOUT_SECONDS = 35.0
DIAGNOSTIC_MIN_LOGGED_DAYS = 7
DIAGNOSTIC_REFRESH_COOLDOWN_HOURS = 24
MAX_TEXT_INPUT_CHARS = 4500
MAX_NOTE_CHARS = 350

_FRENCH_STOPWORDS = frozenset(
    {
        "de",
        "du",
        "des",
        "d",
        "la",
        "le",
        "les",
        "l",
        "un",
        "une",
        "au",
        "aux",
        "en",
        "a",
        "et",
        "ou",
        "pour",
        "avec",
        "sans",
        "sur",
        "par",
        "env",
        "environ",
        "frais",
        "fraiche",
        "bio",
    }
)


class AiToolNotConfiguredError(RuntimeError):
    """Raised when GEMINI_API_KEY is missing or empty."""


class AiToolUpstreamError(RuntimeError):
    """Raised when Gemini returns an error or an unparseable response."""


def _clamp_round(value: float, low: float, high: float, decimals: int = 1) -> float:
    return round(max(low, min(high, value)), decimals)


async def call_gemini_json(
    *,
    payload: dict[str, Any],
    api_key: str | None,
    model: str = DEFAULT_GEMINI_VISION_MODEL,
    timeout_seconds: float = AI_TOOLS_TIMEOUT_SECONDS,
    usage_out: dict[str, int | None] | None = None,
) -> str:
    """Execute a compact JSON-mode Gemini REST call and capture usage metadata."""
    clean_key = (api_key or "").strip()
    if not clean_key:
        raise AiToolNotConfiguredError(
            "Service IA non configuré (GEMINI_API_KEY absente)."
        )

    clean_model = (model or DEFAULT_GEMINI_VISION_MODEL).strip()
    url = f"{GEMINI_API_BASE_URL}/{clean_model}:generateContent"
    headers = {
        "x-goog-api-key": clean_key,
        "Content-Type": "application/json",
    }

    import httpx

    try:
        async with httpx.AsyncClient(timeout=timeout_seconds) as client:
            response = await client.post(url, headers=headers, json=payload)
    except httpx.TimeoutException as exc:
        raise AiToolUpstreamError(
            "Délai dépassé lors de la réponse de l'assistant IA."
        ) from exc
    except httpx.HTTPError as exc:
        raise AiToolUpstreamError(
            "Erreur réseau lors de la communication avec l'assistant IA."
        ) from exc

    if response.status_code >= 400:
        raise AiToolUpstreamError(
            f"Erreur de l'assistant IA (HTTP {response.status_code})."
        )

    try:
        envelope = response.json()
    except Exception as exc:
        raise AiToolUpstreamError(
            "Réponse JSON invalide reçue de l'assistant IA."
        ) from exc

    if usage_out is not None:
        prompt_tokens, response_tokens = extract_gemini_usage_tokens(envelope)
        usage_out["prompt_tokens"] = prompt_tokens
        usage_out["response_tokens"] = response_tokens

    try:
        return extract_text_from_gemini_envelope(envelope)
    except LabelVisionUpstreamError as exc:
        raise AiToolUpstreamError(str(exc)) from exc


# ====================================================================
# FEATURE 1 — MENU SCANNER (menu_scan)
# ====================================================================

MENU_SCAN_SYSTEM_PROMPT = """Tu es un coach nutrition français amical et direct (tu tutoies l'utilisateur).
Tu analyses la photo d'une carte de restaurant par rapport au budget calorique et macros RESTANT de sa journée.

RÈGLES :
- Identifie les vrais plats visibles sur la carte (ne les invente pas).
- Sélectionne un Top 3 classé du meilleur fit (#1) au 3e (#3).
- `fit_badge` doit valoir exactement `"Idéal"`, `"Très bon choix"` ou `"Option plaisir"`.
- Estime des macros réalistes de restauration française (`kcal ≈ 4*P + 9*L + 4*G`).
- `summary` : 1 phrase courte, naturelle et directe sur le meilleur cap pour ce repas.
- `reason` : 1 phrase courte expliquant pourquoi ce plat colle au budget restant.
- `tip` : 1 astuce courte et concrète (ex. « Demande la sauce à part » ou « Remplace les frites par des légumes »).

Réponds UNIQUEMENT en JSON strict :
{
  "summary": "Phrase courte et amicale",
  "recommendations": [
    {
      "dish_name": "Nom du plat",
      "rank": 1,
      "fit_badge": "Idéal",
      "estimated_kcal": 540,
      "protein_g": 42,
      "fat_g": 18,
      "carbs_g": 52,
      "reason": "Pourquoi ce plat est top pour ton budget",
      "tip": "Astuce pratique"
    }
  ]
}"""


def build_menu_scan_payload(
    *,
    image_bytes: bytes,
    mime_type: str | None,
    remaining_kcal: float,
    remaining_protein_g: float,
    remaining_fat_g: float,
    remaining_carbs_g: float,
    goal_type: str = "maintain",
    note: str | None = None,
) -> dict[str, Any]:
    """Build compact multimodal Gemini request payload for restaurant menu scanning."""
    if not image_bytes:
        raise ValueError("Photo du menu requise.")
    if len(image_bytes) > MAX_LABEL_IMAGE_BYTES:
        raise ValueError("Image trop volumineuse (maximum 8 Mo).")

    normalized_mime = detect_image_mime_type(image_bytes, mime_type)
    clean_note = re.sub(r"\s+", " ", (note or "")).strip()[:MAX_NOTE_CHARS]

    budget_line = (
        f"Budget restant aujourd'hui : {round(remaining_kcal)} kcal | "
        f"Protéines {round(remaining_protein_g)} g | "
        f"Lipides {round(remaining_fat_g)} g | "
        f"Glucides {round(remaining_carbs_g)} g | "
        f"Objectif : {goal_type}."
    )
    user_text = budget_line
    if clean_note:
        user_text += f" Préférence utilisateur : « {clean_note} »."
    user_text += " Analyse cette carte et renvoie uniquement le JSON Top 3."

    b64_image = base64.b64encode(image_bytes).decode("ascii")
    return {
        "systemInstruction": {"parts": [{"text": MENU_SCAN_SYSTEM_PROMPT}]},
        "contents": [
            {
                "role": "user",
                "parts": [
                    {"text": user_text},
                    {
                        "inlineData": {
                            "mimeType": normalized_mime,
                            "data": b64_image,
                        }
                    },
                ],
            }
        ],
        "generationConfig": {
            "responseMimeType": "application/json",
            "thinkingConfig": {"thinkingLevel": "MINIMAL"},
        },
    }


def _normalize_fit_badge(raw: Any, rank: int) -> str:
    text = str(raw or "").strip().lower()
    if "ideal" in text or "idéal" in text:
        return "Idéal"
    if "bon" in text or "solide" in text or "équilibr" in text:
        return "Très bon choix"
    if "plaisir" in text or "gourmand" in text:
        return "Option plaisir"
    if rank == 1:
        return "Idéal"
    if rank == 2:
        return "Très bon choix"
    return "Option plaisir"


def parse_and_validate_menu_scan(raw_text: str) -> dict[str, Any]:
    """Parse and sanitize the Top 3 restaurant menu recommendations JSON."""
    data = _extract_json_dict(raw_text)
    summary = (
        _clean_optional_text(data.get("summary"), max_len=280)
        or "Voici les 3 meilleures options repérées sur la carte pour coller à ta journée."
    )

    raw_recs = data.get("recommendations")
    if not isinstance(raw_recs, list) or not raw_recs:
        raise ValueError("Aucun plat exploitable trouvé sur cette carte.")

    cleaned: list[dict[str, Any]] = []
    for idx, entry in enumerate(raw_recs[:3], start=1):
        if not isinstance(entry, dict):
            continue
        dish_name = _clean_optional_text(entry.get("dish_name"), max_len=160)
        if not dish_name:
            continue
        raw_rank = _parse_numeric(entry.get("rank"))
        rank = int(raw_rank) if raw_rank is not None and 1 <= raw_rank <= 3 else idx

        p = _clamp_round(_parse_numeric(entry.get("protein_g")) or 0.0, 0.0, 300.0, 1)
        f = _clamp_round(_parse_numeric(entry.get("fat_g")) or 0.0, 0.0, 300.0, 1)
        c = _clamp_round(_parse_numeric(entry.get("carbs_g")) or 0.0, 0.0, 500.0, 1)
        raw_kcal = _parse_numeric(entry.get("estimated_kcal") or entry.get("kcal"))
        macro_kcal = round(4.0 * p + 9.0 * f + 4.0 * c, 1)
        if raw_kcal is None or raw_kcal <= 0.0:
            est_kcal = _clamp_round(macro_kcal, 0.0, 3500.0, 1)
        else:
            est_kcal = _clamp_round(raw_kcal, 0.0, 3500.0, 1)

        cleaned.append(
            {
                "dish_name": dish_name,
                "rank": rank,
                "fit_badge": _normalize_fit_badge(entry.get("fit_badge"), rank),
                "estimated_kcal": est_kcal,
                "protein_g": p,
                "fat_g": f,
                "carbs_g": c,
                "reason": _clean_optional_text(entry.get("reason"), max_len=260)
                or "Bon équilibre par rapport à tes macros restantes.",
                "tip": _clean_optional_text(entry.get("tip"), max_len=200)
                or "Demande la sauce à part pour garder la main sur les lipides.",
            }
        )

    if not cleaned:
        raise ValueError("Aucun plat exploitable trouvé sur cette carte.")

    cleaned.sort(key=lambda item: item["rank"])
    for new_rank, item in enumerate(cleaned, start=1):
        item["rank"] = new_rank

    return {
        "summary": summary,
        "recommendations": cleaned,
    }


async def scan_menu_with_gemini(
    *,
    image_bytes: bytes,
    mime_type: str | None,
    remaining_kcal: float,
    remaining_protein_g: float,
    remaining_fat_g: float,
    remaining_carbs_g: float,
    goal_type: str = "maintain",
    note: str | None = None,
    api_key: str | None = None,
    model: str = DEFAULT_GEMINI_VISION_MODEL,
    usage_out: dict[str, int | None] | None = None,
) -> dict[str, Any]:
    """Call Gemini Vision to rank the top 3 dishes on a restaurant menu."""
    payload = build_menu_scan_payload(
        image_bytes=image_bytes,
        mime_type=mime_type,
        remaining_kcal=remaining_kcal,
        remaining_protein_g=remaining_protein_g,
        remaining_fat_g=remaining_fat_g,
        remaining_carbs_g=remaining_carbs_g,
        goal_type=goal_type,
        note=note,
    )
    raw_text = await call_gemini_json(
        payload=payload,
        api_key=api_key,
        model=model,
        usage_out=usage_out,
    )
    try:
        return parse_and_validate_menu_scan(raw_text)
    except Exception as exc:
        raise AiToolUpstreamError(
            f"Impossible d'interpréter l'analyse de la carte : {exc}"
        ) from exc


# ====================================================================
# FEATURE 2 — 30-DAY CACHED DIAGNOSTIC (diagnostic_30d)
# ====================================================================

DIAGNOSTIC_30D_SYSTEM_PROMPT = """Tu es le coach nutrition personnel de l'utilisateur dans MalviFactor.
Ton ton est naturel, direct, bienveillant et amical (tu le tutoies, jamais robotique ni culpabilisant).
Tu reçois un résumé pré-agrégé chiffré de ses 30 derniers jours.

RÈGLES :
- Base-toi STRICTEMENT sur les chiffres fournis (ne les invente jamais).
- Mets en lumière les vrais schémas utiles (ex. écart semaine vs week-end, protéines, pics d'eau vs tendance, évolution TDEE).
- `headline` : 1 accroche courte et humaine (<= 90 caractères).
- `overview` : synthèse fluide en 2 à 3 phrases.
- `patterns` : 2 à 3 constats concrets chiffrés (`emoji`, `title`, `detail`).
- `action_plan` : 2 à 3 actions concrètes et simples à appliquer dès cette semaine.

Réponds UNIQUEMENT en JSON strict :
{
  "headline": "Accroche courte",
  "overview": "Synthèse fluide en 2-3 phrases.",
  "patterns": [
    { "emoji": "🔥", "title": "Titre court", "detail": "Constat chiffré concret." }
  ],
  "action_plan": [
    "Action concrète 1",
    "Action concrète 2"
  ]
}"""


def aggregate_30d_metrics(
    *,
    period_start: date,
    period_end: date,
    daily_intake: dict[date, tuple[float, float, float, float]],
    daily_targets: dict[date, tuple[float, float, float, float]],
    weight_points: Sequence[tuple[date, float, float | None]],
    tdee_start_kcal: float | None,
    tdee_end_kcal: float | None,
    goal_type: str,
    target_rate_kg_per_week: float = 0.0,
) -> dict[str, Any]:
    """Pre-aggregate 30 days of nutrition, weight, and TDEE into a compact ~200-token payload."""
    total_days = max(1, (period_end - period_start).days + 1)

    weekday_rows: list[tuple[float, float, float, float]] = []
    weekend_rows: list[tuple[float, float, float, float]] = []
    all_rows: list[tuple[float, float, float, float]] = []
    kcal_adherent_days = 0
    kcal_target_days = 0
    protein_adherent_days = 0
    protein_target_days = 0
    target_kcals: list[float] = []
    target_proteins: list[float] = []

    cursor = period_start
    while cursor <= period_end:
        intake = daily_intake.get(cursor)
        if intake is not None and intake[0] > 0.0:
            kcal, prot, fat, carbs = intake
            all_rows.append((kcal, prot, fat, carbs))
            if cursor.weekday() < 5:
                weekday_rows.append((kcal, prot, fat, carbs))
            else:
                weekend_rows.append((kcal, prot, fat, carbs))

            tgt = daily_targets.get(cursor)
            if tgt is not None:
                t_kcal, t_prot, _, _ = tgt
                if t_kcal > 0.0:
                    kcal_target_days += 1
                    target_kcals.append(t_kcal)
                    if abs(kcal - t_kcal) <= max(100.0, t_kcal * 0.10):
                        kcal_adherent_days += 1
                if t_prot > 0.0:
                    protein_target_days += 1
                    target_proteins.append(t_prot)
                    if prot >= t_prot * 0.90:
                        protein_adherent_days += 1
        cursor += timedelta(days=1)

    days_logged = len(all_rows)
    if days_logged < DIAGNOSTIC_MIN_LOGGED_DAYS:
        raise ValueError(
            f"Il faut au moins {DIAGNOSTIC_MIN_LOGGED_DAYS} jours de suivi alimentaire "
            f"sur les 30 derniers jours pour lancer le diagnostic IA "
            f"(actuellement {days_logged}/{DIAGNOSTIC_MIN_LOGGED_DAYS})."
        )

    def _avg_block(rows: list[tuple[float, float, float, float]]) -> dict[str, Any]:
        if not rows:
            return {"days": 0, "kcal": None, "protein_g": None, "carbs_g": None}
        n = len(rows)
        return {
            "days": n,
            "kcal": round(sum(r[0] for r in rows) / n),
            "protein_g": round(sum(r[1] for r in rows) / n, 1),
            "carbs_g": round(sum(r[3] for r in rows) / n, 1),
        }

    in_window_weights = sorted(
        [pt for pt in weight_points if period_start <= pt[0] <= period_end],
        key=lambda item: item[0],
    )
    trend_start: float | None = None
    trend_end: float | None = None
    trend_delta: float | None = None
    max_spike: float | None = None
    if in_window_weights:
        first_w = in_window_weights[0]
        last_w = in_window_weights[-1]
        trend_start = round(
            first_w[2] if first_w[2] is not None else first_w[1], 2
        )
        trend_end = round(
            last_w[2] if last_w[2] is not None else last_w[1], 2
        )
        trend_delta = round(trend_end - trend_start, 2)

        spikes = [
            abs(raw_kg - trend_kg)
            for _, raw_kg, trend_kg in in_window_weights
            if trend_kg is not None
        ]
        if spikes:
            max_spike = round(max(spikes), 2)

    tdee_s = round(tdee_start_kcal) if tdee_start_kcal and tdee_start_kcal > 0 else None
    tdee_e = round(tdee_end_kcal) if tdee_end_kcal and tdee_end_kcal > 0 else None
    tdee_delta = (tdee_e - tdee_s) if (tdee_s is not None and tdee_e is not None) else None

    return {
        "period_start": period_start.isoformat(),
        "period_end": period_end.isoformat(),
        "total_days": total_days,
        "days_logged": days_logged,
        "avg_kcal": round(sum(r[0] for r in all_rows) / days_logged),
        "avg_protein_g": round(sum(r[1] for r in all_rows) / days_logged, 1),
        "avg_target_kcal": (
            round(sum(target_kcals) / len(target_kcals)) if target_kcals else None
        ),
        "avg_target_protein_g": (
            round(sum(target_proteins) / len(target_proteins), 1)
            if target_proteins
            else None
        ),
        "weekday_avg": _avg_block(weekday_rows),
        "weekend_avg": _avg_block(weekend_rows),
        "kcal_adherence_pct": (
            round((kcal_adherent_days / kcal_target_days) * 100.0, 1)
            if kcal_target_days > 0
            else None
        ),
        "protein_adherence_pct": (
            round((protein_adherent_days / protein_target_days) * 100.0, 1)
            if protein_target_days > 0
            else None
        ),
        "weigh_ins_count": len(in_window_weights),
        "trend_weight_start_kg": trend_start,
        "trend_weight_end_kg": trend_end,
        "trend_weight_delta_kg": trend_delta,
        "max_raw_weight_spike_kg": max_spike,
        "tdee_start_kcal": tdee_s,
        "tdee_end_kcal": tdee_e,
        "tdee_delta_kcal": tdee_delta,
        "goal_type": goal_type,
        "target_rate_kg_per_week": round(float(target_rate_kg_per_week), 2),
    }


def can_refresh_diagnostic(
    created_at: datetime | None,
    *,
    now: datetime | None = None,
    cooldown_hours: int = DIAGNOSTIC_REFRESH_COOLDOWN_HOURS,
) -> bool:
    """Return True when no diagnostic exists yet or the latest is older than `cooldown_hours`."""
    if created_at is None:
        return True
    ref_now = (now or datetime.now(UTC)).astimezone(UTC)
    created_utc = (
        created_at.replace(tzinfo=UTC)
        if created_at.tzinfo is None
        else created_at.astimezone(UTC)
    )
    return (ref_now - created_utc) >= timedelta(hours=cooldown_hours)


def hours_until_diagnostic_refresh(
    created_at: datetime | None,
    *,
    now: datetime | None = None,
    cooldown_hours: int = DIAGNOSTIC_REFRESH_COOLDOWN_HOURS,
) -> int:
    """Return whole remaining hours before the 24h refresh window reopens (0 if ready)."""
    if created_at is None:
        return 0
    ref_now = (now or datetime.now(UTC)).astimezone(UTC)
    created_utc = (
        created_at.replace(tzinfo=UTC)
        if created_at.tzinfo is None
        else created_at.astimezone(UTC)
    )
    remaining = (created_utc + timedelta(hours=cooldown_hours)) - ref_now
    if remaining.total_seconds() <= 0:
        return 0
    return max(1, int((remaining.total_seconds() + 3599) // 3600))


def build_diagnostic_30d_payload(metrics: dict[str, Any]) -> dict[str, Any]:
    """Build ultra-compact JSON-only prompt payload (~250 tokens) for 30-day diagnostic."""
    compact_metrics = json.dumps(metrics, ensure_ascii=False, separators=(",", ":"))
    return {
        "systemInstruction": {"parts": [{"text": DIAGNOSTIC_30D_SYSTEM_PROMPT}]},
        "contents": [
            {
                "role": "user",
                "parts": [
                    {
                        "text": (
                            f"Voici mes métriques agrégées des 30 derniers jours : "
                            f"{compact_metrics}. Génère uniquement l'objet JSON de diagnostic."
                        )
                    }
                ],
            }
        ],
        "generationConfig": {
            "responseMimeType": "application/json",
            "thinkingConfig": {"thinkingLevel": "MINIMAL"},
        },
    }


def parse_and_validate_diagnostic_30d(raw_text: str) -> dict[str, Any]:
    """Parse and validate the structured 30-day diagnostic JSON from Gemini."""
    data = _extract_json_dict(raw_text)
    headline = (
        _clean_optional_text(data.get("headline"), max_len=140)
        or "Ton cap sur les 30 derniers jours"
    )
    overview = (
        _clean_optional_text(data.get("overview"), max_len=700)
        or "Tu tiens une base de suivi solide sur le mois écoulé."
    )

    patterns: list[dict[str, str]] = []
    raw_patterns = data.get("patterns")
    if isinstance(raw_patterns, list):
        for entry in raw_patterns[:4]:
            if not isinstance(entry, dict):
                continue
            title = _clean_optional_text(entry.get("title"), max_len=120)
            detail = _clean_optional_text(entry.get("detail"), max_len=360)
            if not title or not detail:
                continue
            emoji = _clean_optional_text(entry.get("emoji"), max_len=8) or "📊"
            patterns.append({"emoji": emoji, "title": title, "detail": detail})

    action_plan: list[str] = []
    raw_actions = data.get("action_plan")
    if isinstance(raw_actions, list):
        for item in raw_actions[:4]:
            cleaned = _clean_optional_text(item, max_len=280)
            if cleaned:
                action_plan.append(cleaned)

    if not patterns:
        patterns = [
            {
                "emoji": "📈",
                "title": "Régularité du suivi",
                "detail": "Tes données des 30 derniers jours permettent de suivre ton cap sereinement.",
            }
        ]
    if not action_plan:
        action_plan = [
            "Garde ta régularité de suivi pour affiner encore la précision de ton TDEE."
        ]

    return {
        "headline": headline,
        "overview": overview,
        "patterns": patterns,
        "action_plan": action_plan,
    }


async def generate_diagnostic_30d_with_gemini(
    *,
    metrics: dict[str, Any],
    api_key: str | None,
    model: str = DEFAULT_GEMINI_VISION_MODEL,
    usage_out: dict[str, int | None] | None = None,
) -> dict[str, Any]:
    """Generate the 30-day structured coaching diagnostic from pre-aggregated metrics."""
    payload = build_diagnostic_30d_payload(metrics)
    raw_text = await call_gemini_json(
        payload=payload,
        api_key=api_key,
        model=model,
        usage_out=usage_out,
    )
    try:
        return parse_and_validate_diagnostic_30d(raw_text)
    except Exception as exc:
        raise AiToolUpstreamError(
            f"Impossible d'interpréter le diagnostic IA : {exc}"
        ) from exc


# ====================================================================
# FEATURE 3 — MAGIC RECIPE IMPORT & LOCAL MATCHER (recipe_import)
# ====================================================================

RECIPE_IMPORT_SYSTEM_PROMPT = """Tu es un extracteur culinaire français de haute précision.
À partir d'un texte de recette et/ou d'une photo/capture d'écran, extrais le nom, le nombre de parts et la liste complète des ingrédients convertis en GRAMMES.

RÈGLES :
- Convertis TOUTES les unités ménagères en grammes réalistes : 1 c.à.s d'huile = 10 g, 1 c.à.c = 5 g, 1 œuf moyen = 55 g, 1 gousse d'ail = 5 g, 1 oignon moyen = 110 g, 100 ml lait/eau = 100 g.
- Ignore le sel/poivre/eau si quantité négligeable (0 kcal), sauf si significatif.
- Pour chaque ingrédient :
  - `raw_name` : intitulé propre en français (ex. « Escalope de poulet »).
  - `search_query` : 1 à 3 mots-clés simples pour retrouver l'ingrédient dans la table Ciqual française (ex. « poulet blanc cru », « huile olive », « riz basmati cru »).
  - `quantity_g` : poids numérique positif en grammes.
  - `fallback_kcal_100g`, `fallback_protein_100g`, `fallback_fat_100g`, `fallback_carbs_100g` : valeurs réalistes pour 100 g (table Ciqual).

Réponds UNIQUEMENT en JSON strict :
{
  "name": "Nom de la recette",
  "servings": 4,
  "ingredients": [
    {
      "raw_name": "Blanc de poulet",
      "search_query": "poulet blanc",
      "quantity_g": 400,
      "fallback_kcal_100g": 120,
      "fallback_protein_100g": 23,
      "fallback_fat_100g": 2.5,
      "fallback_carbs_100g": 0
    }
  ]
}"""


def build_recipe_import_payload(
    *,
    text: str | None = None,
    image_bytes: bytes | None = None,
    mime_type: str | None = None,
) -> dict[str, Any]:
    """Build compact Gemini payload for recipe extraction from text and/or image."""
    clean_text = (text or "").strip()[:MAX_TEXT_INPUT_CHARS]
    has_image = bool(image_bytes)
    if not clean_text and not has_image:
        raise ValueError(
            "Collez le texte d'une recette, ajoutez une photo/capture, ou combinez les deux."
        )
    if image_bytes is not None and len(image_bytes) > MAX_LABEL_IMAGE_BYTES:
        raise ValueError("Image trop volumineuse (maximum 8 Mo).")

    parts: list[dict[str, Any]] = []
    if clean_text and has_image:
        parts.append(
            {
                "text": (
                    f"Extrais cette recette en combinant l'image et ces notes : « {clean_text} ». "
                    "Renvoie uniquement l'objet JSON."
                )
            }
        )
    elif has_image:
        parts.append(
            {
                "text": (
                    "Lis cette photo ou capture de recette, convertis chaque ingrédient "
                    "en grammes et renvoie uniquement l'objet JSON."
                )
            }
        )
    else:
        parts.append(
            {
                "text": (
                    f"Extrais cette recette et convertis chaque ingrédient en grammes :\n"
                    f"{clean_text}\nRenvoie uniquement l'objet JSON."
                )
            }
        )

    if image_bytes:
        normalized_mime = detect_image_mime_type(image_bytes, mime_type)
        b64_image = base64.b64encode(image_bytes).decode("ascii")
        parts.append(
            {
                "inlineData": {
                    "mimeType": normalized_mime,
                    "data": b64_image,
                }
            }
        )

    return {
        "systemInstruction": {"parts": [{"text": RECIPE_IMPORT_SYSTEM_PROMPT}]},
        "contents": [{"role": "user", "parts": parts}],
        "generationConfig": {
            "responseMimeType": "application/json",
            "thinkingConfig": {"thinkingLevel": "MINIMAL"},
        },
    }


def parse_and_validate_recipe_import(raw_text: str) -> dict[str, Any]:
    """Parse and sanitize extracted recipe name, servings, and ingredient lines."""
    data = _extract_json_dict(raw_text)
    name = _clean_optional_text(data.get("name"), max_len=180) or "Recette importée (IA)"
    raw_servings = _parse_numeric(data.get("servings"))
    servings = max(1, min(50, int(round(raw_servings)))) if raw_servings and raw_servings >= 1 else 2

    raw_ings = data.get("ingredients")
    if not isinstance(raw_ings, list) or not raw_ings:
        raise ValueError("Aucun ingrédient n'a pu être extrait de cette recette.")

    ingredients: list[dict[str, Any]] = []
    for entry in raw_ings[:40]:
        if not isinstance(entry, dict):
            continue
        raw_name = _clean_optional_text(
            entry.get("raw_name") or entry.get("name"), max_len=160
        )
        if not raw_name:
            continue
        search_query = (
            _clean_optional_text(entry.get("search_query"), max_len=120) or raw_name
        )
        qty_raw = _parse_numeric(entry.get("quantity_g"))
        quantity_g = (
            _clamp_round(qty_raw, 1.0, 10000.0, 1)
            if qty_raw is not None and qty_raw > 0
            else 50.0
        )
        p100 = _clamp_round(
            _parse_numeric(entry.get("fallback_protein_100g")) or 0.0, 0.0, 100.0, 1
        )
        f100 = _clamp_round(
            _parse_numeric(entry.get("fallback_fat_100g")) or 0.0, 0.0, 100.0, 1
        )
        c100 = _clamp_round(
            _parse_numeric(entry.get("fallback_carbs_100g")) or 0.0, 0.0, 100.0, 1
        )
        raw_kcal100 = _parse_numeric(entry.get("fallback_kcal_100g"))
        macro_kcal100 = round(4.0 * p100 + 9.0 * f100 + 4.0 * c100, 1)
        kcal100 = (
            _clamp_round(raw_kcal100, 0.0, 950.0, 1)
            if raw_kcal100 is not None and raw_kcal100 >= 0
            else _clamp_round(macro_kcal100, 0.0, 950.0, 1)
        )

        ingredients.append(
            {
                "raw_name": raw_name,
                "search_query": search_query,
                "quantity_g": quantity_g,
                "fallback_kcal_100g": kcal100,
                "fallback_protein_100g": p100,
                "fallback_fat_100g": f100,
                "fallback_carbs_100g": c100,
            }
        )

    if not ingredients:
        raise ValueError("Aucun ingrédient valide trouvé dans cette recette.")

    return {
        "name": name,
        "servings": servings,
        "ingredients": ingredients,
    }


def normalize_match_text(text: str | None) -> str:
    """Lowercase, strip accents and punctuation for robust French food matching."""
    if not text:
        return ""
    decomposed = unicodedata.normalize("NFKD", text)
    ascii_only = "".join(ch for ch in decomposed if not unicodedata.combining(ch))
    cleaned = re.sub(r"[^a-z0-9]+", " ", ascii_only.lower()).strip()
    return re.sub(r"\s+", " ", cleaned)


def tokenize_match_query(text: str | None) -> list[str]:
    """Extract informative French tokens (filtering short articles/prepositions)."""
    norm = normalize_match_text(text)
    if not norm:
        return []
    tokens = [t for t in norm.split(" ") if len(t) >= 2 and t not in _FRENCH_STOPWORDS]
    if not tokens:
        tokens = [t for t in norm.split(" ") if t]
    return tokens


@dataclass(frozen=True, slots=True)
class LocalFoodCandidate:
    """Lightweight food representation for pure local ingredient matching."""

    id: Any
    name: str
    source: str  # 'custom' | 'ciqual' | 'off'
    brand: str | None = None
    household_id: int | None = None


_SOURCE_PRIORITY_BONUS: dict[str, float] = {
    "custom": 28.0,
    "ciqual": 14.0,
    "off": 0.0,
}

_SOURCE_RANK_ORDER: dict[str, int] = {
    "custom": 0,
    "ciqual": 1,
    "off": 2,
}


def _compute_text_relevance(
    query_norm: str,
    query_tokens: list[str],
    cand_name_norm: str,
    cand_brand_norm: str,
) -> tuple[float, bool]:
    """Return `(relevance_score, all_tokens_matched)` independent of source priority."""
    if not query_norm or not cand_name_norm:
        return 0.0, False

    combined = f"{cand_name_norm} {cand_brand_norm}".strip()
    cand_tokens = tokenize_match_query(combined)
    cand_name_tokens = tokenize_match_query(cand_name_norm)

    score = 0.0
    if cand_name_norm == query_norm:
        score += 40.0
    elif cand_name_norm.startswith(query_norm):
        score += 20.0
    elif query_norm in cand_name_norm:
        score += 12.0

    matched_tokens = 0
    matched_in_name = 0
    for qt in query_tokens:
        qt_stem = qt[:-1] if (len(qt) >= 5 and qt.endswith("s")) else qt
        in_name = any(
            ct == qt or ct.startswith(qt_stem) or qt_stem in ct
            for ct in cand_name_tokens
        )
        in_any = in_name or any(
            ct == qt or ct.startswith(qt_stem) or qt_stem in ct
            for ct in cand_tokens
        )
        if in_any:
            matched_tokens += 1
        if in_name:
            matched_in_name += 1

    all_matched = bool(query_tokens) and matched_tokens == len(query_tokens)
    if query_tokens:
        coverage = matched_tokens / len(query_tokens)
        name_coverage = matched_in_name / len(query_tokens)
        score += coverage * 50.0
        score += name_coverage * 20.0
        if all_matched:
            score += 25.0
            # Favor tighter generic names over long compound branded items
            specificity = len(query_tokens) / max(len(cand_name_tokens), 1)
            score += min(18.0, specificity * 18.0)

    seq_ratio = difflib.SequenceMatcher(None, query_norm, cand_name_norm).ratio()
    score += seq_ratio * 20.0

    # Reject candidates sharing zero tokens and weak string similarity
    if matched_tokens == 0 and seq_ratio < 0.65:
        return 0.0, False
    if len(query_tokens) >= 2 and (matched_tokens / len(query_tokens)) < 0.5 and seq_ratio < 0.60:
        return 0.0, False

    return round(score, 2), all_matched


def match_ingredient_candidate(
    *,
    search_query: str,
    raw_name: str,
    candidates: Sequence[LocalFoodCandidate],
    min_relevance: float = 34.0,
) -> LocalFoodCandidate | None:
    """Match an extracted ingredient to the best local food prioritizing custom > ciqual > off."""
    primary_norm = normalize_match_text(search_query)
    fallback_norm = normalize_match_text(raw_name)
    queries = []
    if primary_norm:
        queries.append((primary_norm, tokenize_match_query(search_query)))
    if fallback_norm and fallback_norm != primary_norm:
        queries.append((fallback_norm, tokenize_match_query(raw_name)))
    if not queries or not candidates:
        return None

    strong_by_tier: dict[str, list[tuple[float, int, LocalFoodCandidate]]] = {
        "custom": [],
        "ciqual": [],
        "off": [],
    }
    fallback_pool: list[tuple[float, int, int, LocalFoodCandidate]] = []

    for cand in candidates:
        cand_name_norm = normalize_match_text(cand.name)
        cand_brand_norm = normalize_match_text(cand.brand)
        best_rel = 0.0
        best_all_matched = False
        for q_norm, q_tokens in queries:
            rel, all_m = _compute_text_relevance(
                q_norm, q_tokens, cand_name_norm, cand_brand_norm
            )
            if rel > best_rel or (rel == best_rel and all_m and not best_all_matched):
                best_rel = rel
                best_all_matched = all_m
        if best_rel < min_relevance:
            continue

        src_key = cand.source.lower()
        if best_all_matched or best_rel >= 72.0:
            if src_key in strong_by_tier:
                strong_by_tier[src_key].append((best_rel, -len(cand_name_norm), cand))

        total_score = best_rel + _SOURCE_PRIORITY_BONUS.get(src_key, 0.0)
        rank_order = _SOURCE_RANK_ORDER.get(src_key, 3)
        fallback_pool.append((total_score, -rank_order, -len(cand_name_norm), cand))

    # Strict source priority among strong matches: household custom > Ciqual > OFF
    for tier in ("custom", "ciqual", "off"):
        tier_hits = strong_by_tier[tier]
        if tier_hits:
            tier_hits.sort(key=lambda item: (item[0], item[1]), reverse=True)
            return tier_hits[0][2]

    if not fallback_pool:
        return None
    fallback_pool.sort(key=lambda item: (item[0], item[1], item[2]), reverse=True)
    return fallback_pool[0][3]


async def import_recipe_with_gemini(
    *,
    text: str | None = None,
    image_bytes: bytes | None = None,
    mime_type: str | None = None,
    api_key: str | None = None,
    model: str = DEFAULT_GEMINI_VISION_MODEL,
    usage_out: dict[str, int | None] | None = None,
) -> dict[str, Any]:
    """Call Gemini to extract a structured recipe from text and/or image."""
    payload = build_recipe_import_payload(
        text=text,
        image_bytes=image_bytes,
        mime_type=mime_type,
    )
    raw_text = await call_gemini_json(
        payload=payload,
        api_key=api_key,
        model=model,
        usage_out=usage_out,
    )
    try:
        return parse_and_validate_recipe_import(raw_text)
    except Exception as exc:
        raise AiToolUpstreamError(
            f"Impossible d'interpréter la recette importée : {exc}"
        ) from exc


# ====================================================================
# FEATURE 4 — RECIPE OPTIMIZER (recipe_optimize)
# ====================================================================

RECIPE_OPTIMIZE_SYSTEM_PROMPT = """Tu es un chef nutritionniste français amical et pragmatique (tu tutoies l'utilisateur).
Tu optimises une recette existante selon son objectif (`more_protein` = + de protéines, ou `fewer_calories` = - de calories) tout en gardant le plat super bon et réaliste.

RÈGLES :
- Propose entre 2 et 4 ajustements concrets (`action`: `"replace"` | `"adjust"` | `"add"`).
- `original_ingredient` : nom exact (ou très proche) de l'ingrédient existant concerné (vide/null uniquement si `action == "add"`).
- `suggested_ingredient` : nom court en français (facile à retrouver dans Ciqual, ex. « Fromage blanc 0% », « Skyr nature », « Blanc de poulet », « Courgette »).
- `suggested_quantity_g` : poids numérique en grammes pour la RECETTE ENTIÈRE.
- `estimated_new_per_serving` : estimation réaliste des nouvelles macros PAR PORTION après application des swaps.
- `summary` : 1 à 2 phrases courtes et motivantes expliquant le gain concret.

Réponds UNIQUEMENT en JSON strict :
{
  "summary": "Explication rapide du gain",
  "estimated_new_per_serving": {
    "kcal": 410,
    "protein_g": 38,
    "fat_g": 11,
    "carbs_g": 39
  },
  "swaps": [
    {
      "action": "replace",
      "original_ingredient": "Crème fraîche entière",
      "suggested_ingredient": "Fromage blanc 0%",
      "suggested_quantity_g": 150,
      "reason": "Garde le côté crémeux en coupant les lipides et en ajoutant des protéines."
    }
  ]
}"""


def build_recipe_optimize_payload(
    *,
    recipe_name: str,
    servings_count: float,
    per_serving_macros: dict[str, float],
    ingredients_summary: Sequence[dict[str, Any]],
    goal: str,
) -> dict[str, Any]:
    """Build compact (~250 tokens) Gemini request payload for recipe optimization."""
    if goal not in {"more_protein", "fewer_calories"}:
        raise ValueError("Objectif invalide : utilisez 'more_protein' ou 'fewer_calories'.")

    compact_recipe = {
        "name": recipe_name,
        "servings": round(float(servings_count), 1),
        "per_serving": {
            "kcal": round(float(per_serving_macros.get("kcal", 0.0)), 1),
            "protein_g": round(float(per_serving_macros.get("protein_g", 0.0)), 1),
            "fat_g": round(float(per_serving_macros.get("fat_g", 0.0)), 1),
            "carbs_g": round(float(per_serving_macros.get("carbs_g", 0.0)), 1),
        },
        "ingredients": [
            {
                "name": str(item["name"]),
                "quantity_g": round(float(item["quantity_g"]), 1),
            }
            for item in ingredients_summary[:35]
        ],
        "goal": goal,
    }
    goal_desc = (
        "augmenter les protéines"
        if goal == "more_protein"
        else "réduire les calories"
    )
    user_text = (
        f"Optimise cette recette pour {goal_desc} : "
        f"{json.dumps(compact_recipe, ensure_ascii=False, separators=(',', ':'))}. "
        "Renvoie uniquement l'objet JSON."
    )
    return {
        "systemInstruction": {"parts": [{"text": RECIPE_OPTIMIZE_SYSTEM_PROMPT}]},
        "contents": [{"role": "user", "parts": [{"text": user_text}]}],
        "generationConfig": {
            "responseMimeType": "application/json",
            "thinkingConfig": {"thinkingLevel": "MINIMAL"},
        },
    }


def parse_and_validate_recipe_optimize(
    raw_text: str,
    *,
    fallback_per_serving: dict[str, float] | None = None,
) -> dict[str, Any]:
    """Parse and validate Gemini recipe optimization swaps and macro projections."""
    data = _extract_json_dict(raw_text)
    summary = (
        _clean_optional_text(data.get("summary"), max_len=320)
        or "Voici quelques ajustements simples pour améliorer le profil de ta recette."
    )

    fb = fallback_per_serving or {"kcal": 0.0, "protein_g": 0.0, "fat_g": 0.0, "carbs_g": 0.0}
    raw_est = data.get("estimated_new_per_serving")
    est_dict = raw_est if isinstance(raw_est, dict) else {}

    p = _clamp_round(
        _parse_numeric(est_dict.get("protein_g"))
        if est_dict.get("protein_g") is not None
        else float(fb.get("protein_g", 0.0)),
        0.0,
        300.0,
        1,
    )
    f = _clamp_round(
        _parse_numeric(est_dict.get("fat_g"))
        if est_dict.get("fat_g") is not None
        else float(fb.get("fat_g", 0.0)),
        0.0,
        300.0,
        1,
    )
    c = _clamp_round(
        _parse_numeric(est_dict.get("carbs_g"))
        if est_dict.get("carbs_g") is not None
        else float(fb.get("carbs_g", 0.0)),
        0.0,
        500.0,
        1,
    )
    raw_kcal = _parse_numeric(est_dict.get("kcal"))
    macro_kcal = round(4.0 * p + 9.0 * f + 4.0 * c, 1)
    est_kcal = (
        _clamp_round(raw_kcal, 0.0, 3500.0, 1)
        if raw_kcal is not None and raw_kcal > 0
        else _clamp_round(macro_kcal or float(fb.get("kcal", 0.0)), 0.0, 3500.0, 1)
    )

    raw_swaps = data.get("swaps")
    if not isinstance(raw_swaps, list) or not raw_swaps:
        raise ValueError("Aucune suggestion d'optimisation n'a été générée.")

    swaps: list[dict[str, Any]] = []
    for entry in raw_swaps[:4]:
        if not isinstance(entry, dict):
            continue
        raw_action = str(entry.get("action") or "replace").strip().lower()
        action = raw_action if raw_action in {"replace", "adjust", "add"} else "replace"
        suggested = _clean_optional_text(
            entry.get("suggested_ingredient"), max_len=160
        )
        original = _clean_optional_text(
            entry.get("original_ingredient"), max_len=160
        )
        if not suggested:
            if action == "adjust" and original:
                suggested = original
            else:
                continue
        qty_raw = _parse_numeric(entry.get("suggested_quantity_g"))
        qty_g = (
            _clamp_round(qty_raw, 1.0, 10000.0, 1)
            if qty_raw is not None and qty_raw > 0
            else 100.0
        )
        reason = (
            _clean_optional_text(entry.get("reason"), max_len=280)
            or "Améliore le ratio nutritionnel de la recette."
        )
        swaps.append(
            {
                "action": action,
                "original_ingredient": original,
                "suggested_ingredient": suggested,
                "suggested_quantity_g": qty_g,
                "reason": reason,
            }
        )

    if not swaps:
        raise ValueError("Aucune suggestion d'optimisation valide.")

    return {
        "summary": summary,
        "estimated_new_per_serving": {
            "kcal": est_kcal,
            "protein_g": p,
            "fat_g": f,
            "carbs_g": c,
        },
        "swaps": swaps,
    }


async def optimize_recipe_with_gemini(
    *,
    recipe_name: str,
    servings_count: float,
    per_serving_macros: dict[str, float],
    ingredients_summary: Sequence[dict[str, Any]],
    goal: str,
    api_key: str | None = None,
    model: str = DEFAULT_GEMINI_VISION_MODEL,
    usage_out: dict[str, int | None] | None = None,
) -> dict[str, Any]:
    """Call Gemini to optimize a recipe for more protein or fewer calories."""
    payload = build_recipe_optimize_payload(
        recipe_name=recipe_name,
        servings_count=servings_count,
        per_serving_macros=per_serving_macros,
        ingredients_summary=ingredients_summary,
        goal=goal,
    )
    raw_text = await call_gemini_json(
        payload=payload,
        api_key=api_key,
        model=model,
        usage_out=usage_out,
    )
    try:
        return parse_and_validate_recipe_optimize(
            raw_text, fallback_per_serving=per_serving_macros
        )
    except Exception as exc:
        raise AiToolUpstreamError(
            f"Impossible d'interpréter l'optimisation de la recette : {exc}"
        ) from exc
