"""Gemini 3.5 Flash-Lite AI service for meal nutrition estimation (text, photo, or both).

Core request-building, JSON parsing, physical guardrails, and macro-energy
coherence validation use only the Python standard library so unit tests run
locally without third-party dependencies. `httpx` is imported lazily inside the
async HTTP call.
"""

from __future__ import annotations

import base64
import re
from typing import Any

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

MEAL_AI_TIMEOUT_SECONDS = 30.0
MAX_MEAL_DESCRIPTION_CHARS = 1500
MAX_MEAL_KCAL = 5000.0
MAX_MEAL_WEIGHT_G = 5000.0
MAX_MEAL_MACRO_G = 1000.0
MAX_BREAKDOWN_ITEMS = 15
MACRO_ENERGY_DEVIATION_THRESHOLD = 0.35

MEAL_AI_SYSTEM_PROMPT = """Tu es un nutritionniste expert spécialisé en diététique française, s'appuyant sur la table ANSES Ciqual et les standards culinaires français (boulangerie, restauration, plats maison, produits courants).

Ta mission : estimer de façon réaliste, cohérente et exploitable les valeurs nutritionnelles TOTALES d'un repas ou aliment à partir d'une description textuelle, d'une photo, ou des deux combinés.

RÈGLES STRICTES SELON LES ENTRÉES :
1. TEXTE SEUL :
   - Estime précisément les valeurs nutritionnelles TOTALES correspondant exactement aux quantités mentionnées par l'utilisateur.
   - Si aucun poids n'est indiqué, utilise une portion française standard réaliste (ex. 1 tranche de brioche ≈ 35 g, 1 croissant ≈ 55 g, 1 assiette de pâtes cuites ≈ 220 g) et précise clairement le poids unitaire supposé dans `notes`.
2. PHOTO SEULE :
   - Identifie l'ensemble du plat ou des aliments visibles sur la photo.
   - Estime de manière réaliste le poids de chaque élément visible, en tenant compte des matières grasses de cuisson (huile, beurre), sauces, fromages ou garnitures visibles.
   - Calcule les valeurs nutritionnelles TOTALES pour le plat entier tel que photographié.
3. PHOTO + TEXTE :
   - Combine les deux sources en donnant PRIORITÉ ABSOLUE aux précisions écrites par l'utilisateur (poids exacts, type de viande ou produit allégé, sauce cachée, nombre de parts mangées, mode de cuisson) et utilise la photo pour estimer le reste.

COHÉRENCE NUTRITIONNELLE :
- Respecte la cohérence calorique `kcal ≈ 4 * protein_g + 9 * fat_g + 4 * carbs_g` (à ±10 % près, fibres incluses).
- Toutes les valeurs (`estimated_weight_g`, `kcal`, `protein_g`, `fat_g`, `carbs_g`, `fiber_g`) doivent être des nombres positifs ou nuls pour le TOTAL consommé (pas pour 100 g).
- `confidence` :
  - `"high"` si les aliments et quantités sont explicites ou très clairement identifiables.
  - `"medium"` si les portions ou sauces nécessitent une estimation visuelle/standard.
  - `"low"` si la description est très vague ou la photo peu lisible.
- `notes` : 1 à 2 phrases courtes en français expliquant les hypothèses retenues (ex. « ~35 g par tranche de brioche, cuisson à l'huile incluse »).
- `breakdown` : liste détaillée des principaux éléments composant le plat (1 à 10 éléments max), chacun avec `item`, `weight_g` et `kcal`.

Réponds UNIQUEMENT avec un objet JSON strict ayant exactement cette structure :
{
  "name": "Nom court et propre du plat ou aliment en français",
  "estimated_weight_g": 120.0,
  "kcal": 340.0,
  "protein_g": 12.5,
  "fat_g": 11.0,
  "carbs_g": 47.0,
  "fiber_g": 2.5,
  "confidence": "high",
  "notes": "Courte explication des hypothèses retenues",
  "breakdown": [
    { "item": "Brioche tranchée", "weight_g": 70.0, "kcal": 245.0 }
  ]
}"""


class MealAiNotConfiguredError(RuntimeError):
    """Raised when GEMINI_API_KEY is missing or empty."""


class MealAiUpstreamError(RuntimeError):
    """Raised when the Gemini API call fails or returns an unusable response."""


def _clean_description(description: str | None) -> str | None:
    if description is None:
        return None
    cleaned = re.sub(r"\s+", " ", description).strip()
    if not cleaned:
        return None
    return cleaned[:MAX_MEAL_DESCRIPTION_CHARS]


def _clamp_round(value: float, low: float, high: float, decimals: int = 1) -> float:
    clamped = max(low, min(high, value))
    return round(clamped, decimals)


def build_meal_estimate_payload(
    *,
    description: str | None = None,
    image_bytes: bytes | None = None,
    mime_type: str | None = None,
) -> dict[str, Any]:
    """Build the Gemini 3.5 Flash-Lite generateContent REST payload for meal estimation.

    Uses `thinkingConfig.thinkingLevel = "MINIMAL"` and strictly omits
    `thinkingBudget`, `frequencyPenalty`, and `presencePenalty`.
    """
    clean_desc = _clean_description(description)
    has_image = bool(image_bytes)

    if not clean_desc and not has_image:
        raise ValueError(
            "Veuillez fournir une description textuelle, une photo, ou les deux."
        )

    parts: list[dict[str, Any]] = []
    if clean_desc and has_image:
        user_prompt = (
            "Analyse cette photo de repas en tenant prioritairement compte des "
            f"précisions de l'utilisateur suivantes : « {clean_desc} ». "
            "Retourne uniquement l'objet JSON d'estimation nutritionnelle totale."
        )
        parts.append({"text": user_prompt})
    elif has_image:
        parts.append(
            {
                "text": (
                    "Identifie le plat entier visible sur cette photo, estime les "
                    "poids réalistes de chaque composant (y compris cuisson/sauces) "
                    "et retourne uniquement l'objet JSON d'estimation nutritionnelle totale."
                )
            }
        )
    else:
        parts.append(
            {
                "text": (
                    f"Estime les valeurs nutritionnelles totales pour : « {clean_desc} ». "
                    "Retourne uniquement l'objet JSON d'estimation nutritionnelle totale."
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
        "systemInstruction": {
            "parts": [{"text": MEAL_AI_SYSTEM_PROMPT}],
        },
        "contents": [
            {
                "role": "user",
                "parts": parts,
            }
        ],
        "generationConfig": {
            "responseMimeType": "application/json",
            "thinkingConfig": {
                "thinkingLevel": "MINIMAL",
            },
        },
    }


def _parse_breakdown(raw_breakdown: Any) -> list[dict[str, Any]]:
    if not isinstance(raw_breakdown, list):
        return []
    cleaned_items: list[dict[str, Any]] = []
    for entry in raw_breakdown:
        if len(cleaned_items) >= MAX_BREAKDOWN_ITEMS:
            break
        if not isinstance(entry, dict):
            continue
        item_name = _clean_optional_text(entry.get("item"), max_len=140)
        if not item_name:
            continue
        raw_w = _parse_numeric(entry.get("weight_g"))
        raw_k = _parse_numeric(entry.get("kcal"))
        weight_g = (
            _clamp_round(raw_w, 0.0, MAX_MEAL_WEIGHT_G, 1)
            if raw_w is not None and raw_w >= 0.0
            else 0.0
        )
        kcal = (
            _clamp_round(raw_k, 0.0, MAX_MEAL_KCAL, 1)
            if raw_k is not None and raw_k >= 0.0
            else 0.0
        )
        cleaned_items.append(
            {
                "item": item_name,
                "weight_g": weight_g,
                "kcal": kcal,
            }
        )
    return cleaned_items


def parse_and_validate_meal_estimate(raw_text: str) -> dict[str, Any]:
    """Parse raw JSON text from Gemini and enforce nutrition coherence guardrails."""
    data = _extract_json_dict(raw_text)
    warnings: list[str] = []

    name = _clean_optional_text(data.get("name"), max_len=180) or "Repas estimé (IA)"

    def _clean_macro(key: str, label: str) -> float:
        val = _parse_numeric(data.get(key))
        if val is None:
            return 0.0
        if val < 0.0:
            warnings.append(f"Valeur négative de {label} ramenée à 0 g.")
            return 0.0
        if val > MAX_MEAL_MACRO_G:
            warnings.append(f"Valeur de {label} plafonnée à {int(MAX_MEAL_MACRO_G)} g.")
            return MAX_MEAL_MACRO_G
        return round(val, 1)

    protein_g = _clean_macro("protein_g", "protéines")
    fat_g = _clean_macro("fat_g", "lipides")
    carbs_g = _clean_macro("carbs_g", "glucides")
    fiber_g = _clean_macro("fiber_g", "fibres")

    breakdown = _parse_breakdown(data.get("breakdown"))

    raw_weight = _parse_numeric(data.get("estimated_weight_g"))
    if raw_weight is not None and raw_weight > 0.0:
        if raw_weight > MAX_MEAL_WEIGHT_G:
            warnings.append(f"Poids estimé plafonné à {int(MAX_MEAL_WEIGHT_G)} g.")
        estimated_weight_g = _clamp_round(raw_weight, 1.0, MAX_MEAL_WEIGHT_G, 1)
    else:
        breakdown_weight = sum(item["weight_g"] for item in breakdown)
        if breakdown_weight > 0.0:
            estimated_weight_g = _clamp_round(
                breakdown_weight, 1.0, MAX_MEAL_WEIGHT_G, 1
            )
        else:
            macro_mass = protein_g + fat_g + carbs_g + fiber_g
            estimated_weight_g = _clamp_round(
                macro_mass if macro_mass >= 1.0 else 100.0,
                1.0,
                MAX_MEAL_WEIGHT_G,
                1,
            )

    raw_kcal = _parse_numeric(data.get("kcal"))
    kcal: float | None = None
    if raw_kcal is not None:
        if raw_kcal < 0.0:
            warnings.append("Valeur calorique négative ignorée.")
        elif raw_kcal > MAX_MEAL_KCAL:
            kcal = MAX_MEAL_KCAL
            warnings.append(f"Calories plafonnées à {int(MAX_MEAL_KCAL)} kcal.")
        else:
            kcal = round(raw_kcal, 1)

    macro_kcal = round(4.0 * protein_g + 9.0 * fat_g + 4.0 * carbs_g, 1)
    macro_kcal_with_fiber = round(macro_kcal + 2.0 * fiber_g, 1)

    if kcal is None:
        kcal = _clamp_round(macro_kcal, 0.0, MAX_MEAL_KCAL, 1)
        warnings.append("Calories calculées automatiquement depuis les macros (4P + 9L + 4G).")
    elif kcal == 0.0 and macro_kcal > 10.0:
        kcal = _clamp_round(macro_kcal, 0.0, MAX_MEAL_KCAL, 1)
        warnings.append("Calories recalculées depuis les macros (4P + 9L + 4G).")
    elif macro_kcal > 20.0:
        rel_diff = abs(kcal - macro_kcal) / macro_kcal
        rel_diff_fiber = (
            abs(kcal - macro_kcal_with_fiber) / macro_kcal_with_fiber
            if macro_kcal_with_fiber > 0
            else rel_diff
        )
        if min(rel_diff, rel_diff_fiber) > MACRO_ENERGY_DEVIATION_THRESHOLD:
            kcal = _clamp_round(macro_kcal, 0.0, MAX_MEAL_KCAL, 1)
            warnings.append(
                "Écart important entre calories et macros (> 35 %) : calories recalées sur 4P + 9L + 4G."
            )
    elif kcal > 30.0 and macro_kcal <= 1.0:
        warnings.append(
            "Macronutriments très faibles par rapport aux calories : vérifiez P/L/G."
        )

    raw_conf = str(data.get("confidence") or "").strip().lower()
    if raw_conf in {"high", "medium", "low"}:
        confidence = raw_conf
    else:
        confidence = "medium"

    notes = _clean_optional_text(data.get("notes"), max_len=400) or ""

    return {
        "name": name,
        "estimated_weight_g": estimated_weight_g,
        "kcal": round(kcal, 1),
        "protein_g": protein_g,
        "fat_g": fat_g,
        "carbs_g": carbs_g,
        "fiber_g": fiber_g,
        "confidence": confidence,
        "notes": notes,
        "breakdown": breakdown,
        "warnings": warnings,
    }


async def estimate_meal_with_gemini(
    *,
    description: str | None = None,
    image_bytes: bytes | None = None,
    mime_type: str | None = None,
    api_key: str | None = None,
    model: str = DEFAULT_GEMINI_VISION_MODEL,
    timeout_seconds: float = MEAL_AI_TIMEOUT_SECONDS,
    usage_out: dict[str, int | None] | None = None,
) -> dict[str, Any]:
    """Call Gemini REST API to estimate total nutrition for a meal (text, photo, or both)."""
    clean_key = (api_key or "").strip()
    if not clean_key:
        raise MealAiNotConfiguredError(
            "Service d'estimation IA non configuré (GEMINI_API_KEY absente)."
        )

    if image_bytes is not None and len(image_bytes) > MAX_LABEL_IMAGE_BYTES:
        raise ValueError("Image trop volumineuse (maximum 8 Mo).")

    payload = build_meal_estimate_payload(
        description=description,
        image_bytes=image_bytes,
        mime_type=mime_type,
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
        raise MealAiUpstreamError(
            "Délai dépassé lors de l'estimation IA (timeout 30 s)."
        ) from exc
    except httpx.HTTPError as exc:
        raise MealAiUpstreamError(
            "Erreur réseau lors de la communication avec l'assistant IA."
        ) from exc

    if response.status_code >= 400:
        raise MealAiUpstreamError(
            f"Erreur de l'assistant IA (HTTP {response.status_code})."
        )

    try:
        envelope = response.json()
    except Exception as exc:
        raise MealAiUpstreamError(
            "Réponse JSON invalide reçue de l'assistant IA."
        ) from exc

    if usage_out is not None:
        from app.services.ai_usage_service import extract_gemini_usage_tokens

        prompt_tokens, response_tokens = extract_gemini_usage_tokens(envelope)
        usage_out["prompt_tokens"] = prompt_tokens
        usage_out["response_tokens"] = response_tokens

    try:
        raw_text = extract_text_from_gemini_envelope(envelope)
    except LabelVisionUpstreamError as exc:
        raise MealAiUpstreamError(str(exc)) from exc

    try:
        return parse_and_validate_meal_estimate(raw_text)
    except Exception as exc:
        raise MealAiUpstreamError(
            f"Impossible d'interpréter l'estimation nutritionnelle : {exc}"
        ) from exc
