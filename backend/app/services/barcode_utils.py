"""Pure barcode normalization helpers for UPC-A (12 digits) <-> EAN-13 (0 + 12 digits)."""


def build_barcode_lookup_candidates(barcode: str) -> list[str]:
    """Return ordered, deduplicated barcode lookup candidates.

    - Always starts with the cleaned raw barcode (whitespace removed).
    - If it is a 12-digit numeric UPC-A code, also tries the 13-digit EAN-13
      equivalent prefixed with '0'.
    - If it is a 13-digit numeric EAN-13 code starting with '0', also tries
      the 12-digit UPC-A equivalent with the leading '0' stripped.
    """
    clean = "".join(barcode.split())
    if not clean:
        return []

    candidates = [clean]
    if clean.isdigit():
        if len(clean) == 12:
            candidates.append(f"0{clean}")
        elif len(clean) == 13 and clean.startswith("0"):
            candidates.append(clean[1:])
    return candidates
