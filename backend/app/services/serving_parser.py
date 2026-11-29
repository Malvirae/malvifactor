"""Pure-Python OpenFoodFacts serving parser and serving input normalizer.

Zero SQLAlchemy/FastAPI imports so this module can be unit-tested directly
with the Python standard library.
"""

from __future__ import annotations

import math
import re
from typing import Any

MAX_SERVING_SIZE_G = 5000.0
DEFAULT_SERVING_LABEL = "portion"

# Matches e.g. "(10 g)", "(env. 45g)", "[250 ml]", "(25 cl)"
_PAREN_WEIGHT_RE = re.compile(
    r"[\(\[]\s*(?:(?:env\.?|environ|approx\.?|ca\.?|~|≈)\s*)?"
    r"\d+(?:[.,]\d+)?\s*(?:g|gr|grammes?|ml|cl)\b[^\)\]]*[\)\]]",
    re.IGNORECASE,
)

# Matches a weight token anywhere in a serving_size string: e.g. "10 g", "125g", "67,6 g", "25 cl"
_WEIGHT_EXTRACT_RE = re.compile(
    r"(?:^|[\s(\[/=~≈])(-?\d+(?:[.,]\d+)?)\s*(g|gr|grammes?|ml|cl)\b",
    re.IGNORECASE,
)

# Matches standalone weight fragments to strip from the label
_INLINE_WEIGHT_RE = re.compile(
    r"(?:(?:env\.?|environ|approx\.?|ca\.?|~|≈)\s*)?"
    r"\b\d+(?:[.,]\d+)?\s*(?:g|gr|grammes?|ml|cl)\b",
    re.IGNORECASE,
)

_LEADING_SINGLE_RE = re.compile(r"^1\s+(?=[A-Za-zÀ-ÖØ-öø-ÿ])")
_GENERIC_LABELS = {
    "",
    "g",
    "gr",
    "gramme",
    "grammes",
    "ml",
    "cl",
    "portion",
    "portions",
    "serving",
    "servings",
    "part",
    "parts",
}


def _to_valid_grams(raw: Any) -> float | None:
    """Convert raw numeric/string serving_quantity to a validated gram float or None."""
    if raw is None or isinstance(raw, bool):
        return None
    val: float
    if isinstance(raw, (int, float)):
        val = float(raw)
    else:
        cleaned = str(raw).strip().replace("\xa0", "").replace(" ", "").replace(",", ".")
        if not cleaned:
            return None
        try:
            val = float(cleaned)
        except ValueError:
            return None

    if not math.isfinite(val) or val <= 0.0 or val > MAX_SERVING_SIZE_G:
        return None
    return round(val, 1)


def _extract_grams_from_text(serving_size: str) -> float | None:
    """Extract gram/ml equivalent from a free-text OpenFoodFacts serving_size."""
    for match in _WEIGHT_EXTRACT_RE.finditer(serving_size):
        raw_num = match.group(1).replace(",", ".")
        unit = match.group(2).lower()
        try:
            val = float(raw_num)
        except ValueError:
            continue
        if unit == "cl":
            val *= 10.0
        if math.isfinite(val) and 0.0 < val <= MAX_SERVING_SIZE_G:
            return round(val, 1)
    return None


def _clean_serving_label(serving_size: str | None) -> str:
    """Extract a clean, concise French label from an OFF serving_size string."""
    if not serving_size or not serving_size.strip():
        return DEFAULT_SERVING_LABEL

    text = serving_size.replace("\xa0", " ").strip()
    # Remove parenthetical weights like "(10 g)", "(45g)", "(250 ml)"
    text = _PAREN_WEIGHT_RE.sub(" ", text)
    # Remove remaining inline weight fragments like "125g", "30 g", "25 cl"
    text = _INLINE_WEIGHT_RE.sub(" ", text)
    # Remove stray punctuation & separators left behind
    text = re.sub(r"[\(\)\[\]{}]", " ", text)
    text = re.sub(r"\s+", " ", text).strip(" \t\r\n-–—/:;,=~≈.+*")
    # Strip leading "1 " when followed by a noun ("1 galette" -> "galette", "1 pot" -> "pot"),
    # while preserving counts > 1 ("2 tranches", "3 biscuits").
    text = _LEADING_SINGLE_RE.sub("", text).strip(" \t\r\n-–—/:;,=~≈.+*")
    text = re.sub(r"\s+", " ", text).strip()

    if not text:
        return DEFAULT_SERVING_LABEL

    # Discard pure numeric leftovers (e.g. "30", "1/2")
    if re.fullmatch(r"[\d.,/\s-]+", text):
        return DEFAULT_SERVING_LABEL

    lower = text.lower()
    if lower in _GENERIC_LABELS:
        return DEFAULT_SERVING_LABEL

    return text[:100]


def parse_off_serving(
    serving_quantity: Any,
    serving_size: Any,
) -> tuple[float | None, str | None]:
    """Parse OpenFoodFacts serving_quantity and serving_size into (serving_size_g, serving_label).

    Examples:
        - (10, "1 galette (10 g)")     -> (10.0, "galette")
        - (125, "1 pot 125g")          -> (125.0, "pot")
        - (None, "30 g")               -> (30.0, "portion")
        - (45, "2 tranches (45 g)")    -> (45.0, "2 tranches")
        - (None, "1 biscuit 67,6g")    -> (67.6, "biscuit")
        - (0, "")                      -> (None, None)
        - (9999, "pack 9999g")         -> (None, None)
    """
    text = str(serving_size).strip() if serving_size is not None else ""
    grams = _to_valid_grams(serving_quantity)
    if grams is None and text:
        grams = _extract_grams_from_text(text)

    if grams is None:
        return None, None

    label = _clean_serving_label(text)
    return grams, label


def normalize_serving_input(
    serving_size_g: float | None,
    serving_label: str | None,
) -> tuple[float | None, str | None]:
    """Validate and normalize a user-provided serving size + optional label.

    - If `serving_size_g` is None, clears both fields -> `(None, None)`.
    - Otherwise validates `0 < serving_size_g <= 5000` and defaults blank label to `"portion"`.
    """
    if serving_size_g is None:
        return None, None

    if (
        isinstance(serving_size_g, bool)
        or not isinstance(serving_size_g, (int, float))
        or not math.isfinite(serving_size_g)
        or serving_size_g <= 0.0
        or serving_size_g > MAX_SERVING_SIZE_G
    ):
        raise ValueError(
            f"Le poids d'une portion doit être compris entre 0 et {int(MAX_SERVING_SIZE_G)} g"
        )

    clean_label = (serving_label or "").strip()[:100]
    if not clean_label:
        clean_label = DEFAULT_SERVING_LABEL

    return round(float(serving_size_g), 1), clean_label
