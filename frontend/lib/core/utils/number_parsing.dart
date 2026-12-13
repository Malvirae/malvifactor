/// Normalizes French decimal input (replacing `,` with `.` and stripping
/// spaces / non-breaking spaces) before numeric parsing.
String normalizeNumericInput(String raw) {
  return raw
      .replaceAll('\u00A0', '')
      .replaceAll('\u202F', '')
      .replaceAll(' ', '')
      .replaceAll(',', '.')
      .trim();
}

/// Parses a French or international floating-point string (accepting `,` or `.`),
/// returning `null` if the trimmed input is empty or invalid.
double? parseFrDouble(String raw) {
  final cleaned = normalizeNumericInput(raw);
  if (cleaned.isEmpty) return null;
  return double.tryParse(cleaned);
}

/// Parses a French or international integer string (stripping whitespace),
/// returning `null` if empty or invalid.
int? parseFrInt(String raw) {
  final cleaned = normalizeNumericInput(raw);
  if (cleaned.isEmpty) return null;
  return int.tryParse(cleaned);
}
