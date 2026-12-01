"""Gemini 3.5 Flash-Lite Vision service for nutrition label extraction.

Core request-building, JSON parsing, physical validation, and kJ/macro fallbacks
use only the Python standard library so unit tests run locally without third-party
dependencies. `httpx` is imported lazily inside the async HTTP call.
"""

from __future__ import annotations

import base64
import json
import math
import re
from typing import Any

from app.services.serving_parser import normalize_serving_input, parse_off_serving

GEMINI_API_BASE_URL = "https://generativelanguage.googleapis.com/v1beta/models"
DEFAULT_GEMINI_VISION_MODEL = "gemini-3.5-flash-lite"
GEMINI_TIMEOUT_SECONDS = 25.0
MAX_LABEL_IMAGE_BYTES = 8 * 1024 * 1024  # 8 MB

ALLOWED_IMAGE_MIME_TYPES = {
    "image/jpeg",
    "image/png",
    "image/webp",
}

LABEL_VISION_SYSTEM_PROMPT = """Tu es un expert en lecture d'étiquettes nutritionnelles (françaises, européennes et anglaises) pour une application de suivi calorique de haute précision.

Ta mission : extraire les valeurs nutritionnelles exactes depuis la photo fournie, même si l'étiquette est un tableau multi-colonnes, du texte écrit en ligne à la suite, un emballage brillant, plié, incliné ou coloré.

RÈGLES STRICTES :
1. PRIORITÉ ABSOLUE AUX VALEURS POUR 100 g (ou 100 ml) :
   - Si deux colonnes existent (ex. "Pour 100 g" et "Pour 1 portion"), extrais TOUJOURS la colonne "Pour 100 g" / "Pour 100 ml".
   - Si seule une colonne "par portion" existe ET que le poids de la portion en grammes (ou ml) est indiqué, convertis mathématiquement toutes les valeurs aux 100 g : valeur_100g = valeur_portion * (100 / poids_portion_g).
2. ÉNERGIE (kcal_per_100g) :
   - Extrais UNIQUEMENT les kcal (jamais les kJ dans kcal_per_100g).
   - Si l'étiquette affiche "1890 kJ / 450 kcal", kcal_per_100g = 450 et kj_per_100g = 1890.
   - Si seuls les kJ sont lisibles, renseigne kj_per_100g et calcule kcal_per_100g = kJ / 4.184.
3. LIPIDES (fat_per_100g) :
   - Extrais le TOTAL "Matières grasses" / "Lipides" / "Fat".
   - N'extrais JAMAIS la sous-ligne "dont acides gras saturés" / "of which saturates".
4. GLUCIDES (carbs_per_100g) :
   - Extrais le TOTAL "Glucides" / "Carbohydrates".
   - N'extrais JAMAIS la sous-ligne "dont sucres" / "of which sugars".
5. PROTÉINES (protein_per_100g) :
   - Extrais "Protéines" / "Protein".
6. FIBRES (fiber_per_100g) :
   - Extrais "Fibres alimentaires" / "Fibre" / "Fiber" si clairement visible, sinon null.
7. PORTION (serving_size_g et serving_label) :
   - Si une portion est mentionnée (ex. "Pour 1 galette (10 g)", "Portion : 30 g", "Par 2 tranches (45 g)", "1 pot de 125g"), extrais serving_size_g (poids numérique en g/ml) et serving_label (nom propre court : "galette", "tranche", "biscuit", "pot", "2 tranches", ou "portion"). Sinon null.
8. NOM & MARQUE (name, brand) :
   - Extrais name et brand UNIQUEMENT s'ils sont clairement lisibles sur la photo, sinon null.
9. ZÉRO HALLUCINATION :
   - Si une valeur est illisible, floue ou absente, renvoie null. Ne devine jamais.

Réponds UNIQUEMENT avec un objet JSON strict ayant exactement ces clés :
{
  "kcal_per_100g": number | null,
  "kj_per_100g": number | null,
  "protein_per_100g": number | null,
  "fat_per_100g": number | null,
  "carbs_per_100g": number | null,
  "fiber_per_100g": number | null,
  "serving_size_g": number | null,
  "serving_label": string | null,
  "name": string | null,
  "brand": string | null
}"""

LABEL_VISION_USER_PROMPT = (
    "Analyse cette photo d'étiquette nutritionnelle et retourne l'objet JSON "
    "avec les valeurs pour 100 g / 100 ml ainsi que la portion si indiquée."
)


class LabelVisionNotConfiguredError(RuntimeError):
    """Raised when GEMINI_API_KEY is missing or empty."""


class LabelVisionUpstreamError(RuntimeError):
    """Raised when the Gemini API call fails or returns an invalid response."""


def detect_image_mime_type(
    image_bytes: bytes,
    declared_mime: str | None = None,
) -> str:
    """Detect and validate image MIME type from magic bytes or declared header."""
    if len(image_bytes) >= 3 and image_bytes[:3] == b"\xff\xd8\xff":
        return "image/jpeg"
    if len(image_bytes) >= 8 and image_bytes[:8] == b"\x89PNG\r\n\x1a\n":
        return "image/png"
    if (
        len(image_bytes) >= 12
        and image_bytes[:4] == b"RIFF"
        and image_bytes[8:12] == b"WEBP"
    ):
        return "image/webp"

    cleaned = (declared_mime or "").split(";")[0].strip().lower()
    if cleaned == "image/jpg":
        cleaned = "image/jpeg"
    if cleaned in ALLOWED_IMAGE_MIME_TYPES:
        return cleaned

    raise ValueError(
        "Format d'image non supporté. Utilisez JPEG, PNG ou WebP."
    )


def decode_base64_image(raw_base64: str) -> tuple[bytes, str | None]:
    """Decode a base64 image string (with optional data URI prefix)."""
    cleaned = raw_base64.strip()
    declared_mime: str | None = None
    if cleaned.startswith("data:"):
        header, _, b64_part = cleaned.partition(",")
        if not b64_part:
            raise ValueError("Image base64 invalide.")
        mime_match = re.match(r"data:([^;]+);base64", header, re.IGNORECASE)
        if mime_match:
            declared_mime = mime_match.group(1).strip().lower()
        cleaned = b64_part.strip()

    try:
        image_bytes = base64.b64decode(cleaned, validate=True)
    except Exception as exc:
        raise ValueError("Encodage base64 de l'image invalide.") from exc

    if not image_bytes:
        raise ValueError("Image vide.")
    return image_bytes, declared_mime


def build_gemini_request_payload(
    image_bytes: bytes,
    mime_type: str,
) -> dict[str, Any]:
    """Build the Gemini 3.5 Flash-Lite generateContent REST payload.

    Uses `thinkingConfig.thinkingLevel = "MINIMAL"` and strictly omits
    `thinkingBudget`, `frequencyPenalty`, and `presencePenalty`.
    """
    normalized_mime = detect_image_mime_type(image_bytes, mime_type)
    b64_image = base64.b64encode(image_bytes).decode("ascii")
    return {
        "systemInstruction": {
            "parts": [{"text": LABEL_VISION_SYSTEM_PROMPT}],
        },
        "contents": [
            {
                "role": "user",
                "parts": [
                    {"text": LABEL_VISION_USER_PROMPT},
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
            "thinkingConfig": {
                "thinkingLevel": "MINIMAL",
            },
        },
    }


def _parse_numeric(raw: Any) -> float | None:
    """Parse float/int/French numeric string (including '< 0,5' -> 0.25)."""
    if raw is None or isinstance(raw, bool):
        return None
    if isinstance(raw, (int, float)):
        val = float(raw)
        return val if math.isfinite(val) else None

    text = str(raw).strip().replace("\xa0", "").replace(" ", "").replace(",", ".")
    if not text or text.lower() in {"null", "none", "n/a", "-", "traces", "trace"}:
        return None

    less_than = False
    if text.startswith("<"):
        less_than = True
        text = text[1:].strip()

    # Strip trailing units if model ever included them
    text = re.sub(r"(kcal|kj|g|ml)$", "", text, flags=re.IGNORECASE).strip()
    try:
        val = float(text)
    except ValueError:
        return None

    if not math.isfinite(val):
        return None
    if less_than and val > 0:
        return round(val / 2.0, 2)
    return val


def _extract_json_dict(raw_text: str) -> dict[str, Any]:
    """Extract a JSON object from Gemini's response text (handles code fences)."""
    cleaned = raw_text.strip()
    if cleaned.startswith("```"):
        cleaned = re.sub(r"^```(?:json)?\s*", "", cleaned, flags=re.IGNORECASE)
        cleaned = re.sub(r"\s*```$", "", cleaned)
        cleaned = cleaned.strip()

    try:
        parsed = json.loads(cleaned)
    except json.JSONDecodeError:
        start = cleaned.find("{")
        end = cleaned.rfind("}")
        if start == -1 or end <= start:
            raise ValueError("Réponse JSON introuvable dans la sortie du modèle.")
        parsed = json.loads(cleaned[start : end + 1])

    if not isinstance(parsed, dict):
        raise ValueError("La sortie du modèle n'est pas un objet JSON.")
    return parsed


def _clean_optional_text(raw: Any, max_len: int = 255) -> str | None:
    if raw is None:
        return None
    text = re.sub(r"\s+", " ", str(raw)).strip()
    if not text or text.lower() in {"null", "none", "n/a", "inconnu", "unknown"}:
        return None
    return text[:max_len]


def parse_and_validate_vision_response(raw_text: str) -> dict[str, Any]:
    """Parse raw JSON text from Gemini and enforce physical guardrails."""
    data = _extract_json_dict(raw_text)
    warnings: list[str] = []

    raw_kcal = _parse_numeric(data.get("kcal_per_100g"))
    raw_kj = _parse_numeric(data.get("kj_per_100g"))
    raw_protein = _parse_numeric(data.get("protein_per_100g"))
    raw_fat = _parse_numeric(data.get("fat_per_100g"))
    raw_carbs = _parse_numeric(data.get("carbs_per_100g"))
    raw_fiber = _parse_numeric(data.get("fiber_per_100g"))

    def _validate_macro(val: float | None, label: str) -> float | None:
        if val is None:
            return None
        if val < 0.0 or val > 100.0:
            warnings.append(f"Valeur de {label} hors bornes (0–100 g) ignorée.")
            return None
        return round(val, 1)

    protein = _validate_macro(raw_protein, "protéines")
    fat = _validate_macro(raw_fat, "lipides")
    carbs = _validate_macro(raw_carbs, "glucides")
    fiber = _validate_macro(raw_fiber, "fibres")

    kcal: float | None = None
    if raw_kcal is not None:
        if 0.0 <= raw_kcal <= 950.0:
            kcal = round(raw_kcal, 1)
        elif 950.0 < raw_kcal <= 4000.0:
            # Guard against kJ mistakenly placed into kcal_per_100g
            converted = round(raw_kcal / 4.184, 1)
            if 0.0 <= converted <= 950.0:
                kcal = converted
                warnings.append(
                    "Énergie détectée en kJ convertie automatiquement en kcal."
                )
        else:
            warnings.append("Valeur énergétique hors bornes (0–950 kcal) ignorée.")

    if kcal is None and raw_kj is not None:
        if 0.0 <= raw_kj <= 4000.0:
            kcal = round(raw_kj / 4.184, 1)
            warnings.append("Énergie convertie depuis kJ en kcal.")
        else:
            warnings.append("Valeur kJ hors bornes ignorée.")

    # Physical coherence check on macro sum
    macro_sum = (protein or 0.0) + (fat or 0.0) + (carbs or 0.0)
    has_macro_sum_warning = False
    if macro_sum > 105.0:
        has_macro_sum_warning = True
        warnings.append(
            "La somme des macronutriments dépasse 100 g aux 100 g : vérifiez les champs."
        )

    # Fallback kcal calculation when kcal is missing but P/L/G are present
    if kcal is None and (protein is not None and fat is not None and carbs is not None):
        computed_kcal = round(4.0 * protein + 9.0 * fat + 4.0 * carbs, 1)
        if 0.0 <= computed_kcal <= 950.0:
            kcal = computed_kcal
            warnings.append(
                "Calories estimées à partir des macros (4P + 9L + 4G)."
            )

    # Validate & normalize serving size + label
    raw_serving_g = _parse_numeric(data.get("serving_size_g"))
    raw_serving_label = _clean_optional_text(data.get("serving_label"), max_len=100)
    serving_size_g: float | None = None
    serving_label: str | None = None
    if raw_serving_g is not None or raw_serving_label is not None:
        parsed_g, parsed_label = parse_off_serving(raw_serving_g, raw_serving_label)
        if parsed_g is not None:
            try:
                serving_size_g, serving_label = normalize_serving_input(
                    parsed_g, parsed_label
                )
            except ValueError:
                serving_size_g, serving_label = None, None
        elif raw_serving_g is not None:
            warnings.append("Poids de portion hors bornes ignoré.")

    name = _clean_optional_text(data.get("name"), max_len=255)
    brand = _clean_optional_text(data.get("brand"), max_len=255)

    core_found = sum(
        1 for v in (kcal, protein, fat, carbs) if v is not None
    )
    if core_found == 4 and not has_macro_sum_warning:
        confidence = "high"
    elif core_found >= 2:
        confidence = "medium"
    else:
        confidence = "low"

    return {
        "kcal_per_100g": kcal,
        "protein_per_100g": protein,
        "fat_per_100g": fat,
        "carbs_per_100g": carbs,
        "fiber_per_100g": fiber,
        "serving_size_g": serving_size_g,
        "serving_label": serving_label,
        "name": name,
        "brand": brand,
        "engine": "gemini_vision",
        "confidence": confidence,
        "warnings": warnings,
    }


def extract_text_from_gemini_envelope(envelope: dict[str, Any]) -> str:
    """Extract concatenated candidate text from a Gemini generateContent JSON response."""
    candidates = envelope.get("candidates")
    if not isinstance(candidates, list) or not candidates:
        raise LabelVisionUpstreamError(
            "Aucune réponse exploitable retournée par Gemini."
        )
    content = candidates[0].get("content") or {}
    parts = content.get("parts") or []
    texts = [
        str(part["text"])
        for part in parts
        if isinstance(part, dict) and part.get("text")
    ]
    joined = "\n".join(texts).strip()
    if not joined:
        raise LabelVisionUpstreamError(
            "Réponse vide retournée par Gemini."
        )
    return joined


async def parse_nutrition_label_with_gemini(
    *,
    image_bytes: bytes,
    mime_type: str,
    api_key: str | None,
    model: str = DEFAULT_GEMINI_VISION_MODEL,
    timeout_seconds: float = GEMINI_TIMEOUT_SECONDS,
    usage_out: dict[str, int | None] | None = None,
) -> dict[str, Any]:
    """Call Gemini Vision REST API and return validated nutrition label fields."""
    clean_key = (api_key or "").strip()
    if not clean_key:
        raise LabelVisionNotConfiguredError(
            "Service Vision IA non configuré (GEMINI_API_KEY absente)."
        )

    if not image_bytes:
        raise ValueError("Image vide.")
    if len(image_bytes) > MAX_LABEL_IMAGE_BYTES:
        raise ValueError("Image trop volumineuse (maximum 8 Mo).")

    clean_model = (model or DEFAULT_GEMINI_VISION_MODEL).strip()
    payload = build_gemini_request_payload(image_bytes, mime_type)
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
        raise LabelVisionUpstreamError(
            "Délai dépassé lors de l'analyse Vision IA."
        ) from exc
    except httpx.HTTPError as exc:
        raise LabelVisionUpstreamError(
            "Erreur réseau lors de la communication avec Vision IA."
        ) from exc

    if response.status_code >= 400:
        raise LabelVisionUpstreamError(
            f"Erreur Vision IA (HTTP {response.status_code})."
        )

    try:
        envelope = response.json()
    except Exception as exc:
        raise LabelVisionUpstreamError(
            "Réponse JSON invalide reçue de Vision IA."
        ) from exc

    if usage_out is not None:
        from app.services.ai_usage_service import extract_gemini_usage_tokens

        prompt_tokens, response_tokens = extract_gemini_usage_tokens(envelope)
        usage_out["prompt_tokens"] = prompt_tokens
        usage_out["response_tokens"] = response_tokens

    raw_text = extract_text_from_gemini_envelope(envelope)
    try:
        return parse_and_validate_vision_response(raw_text)
    except Exception as exc:
        raise LabelVisionUpstreamError(
            f"Impossible d'interpréter les valeurs de l'étiquette : {exc}"
        ) from exc
