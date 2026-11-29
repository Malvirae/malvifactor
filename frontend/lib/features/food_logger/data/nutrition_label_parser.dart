import 'dart:math' as math;

import 'package:malvifactor/core/services/nutrition_ocr_service.dart';

class ParsedNutritionLabel {
  const ParsedNutritionLabel({
    this.kcalPer100g,
    this.proteinPer100g,
    this.fatPer100g,
    this.carbsPer100g,
    this.fiberPer100g,
    this.servingSizeG,
    this.servingLabel,
    this.name,
    this.brand,
    this.engine = 'local_ocr',
    this.confidence = 'low',
    this.warnings = const [],
  });

  final double? kcalPer100g;
  final double? proteinPer100g;
  final double? fatPer100g;
  final double? carbsPer100g;
  final double? fiberPer100g;
  final double? servingSizeG;
  final String? servingLabel;
  final String? name;
  final String? brand;
  final String engine; // 'gemini_vision' | 'local_ocr'
  final String confidence; // 'high' | 'medium' | 'low'
  final List<String> warnings;

  bool get isVisionAi => engine == 'gemini_vision';

  bool get hasAnyValue =>
      kcalPer100g != null ||
      proteinPer100g != null ||
      fatPer100g != null ||
      carbsPer100g != null ||
      fiberPer100g != null ||
      servingSizeG != null;

  int get detectedCoreCount {
    var count = 0;
    if (kcalPer100g != null) count++;
    if (proteinPer100g != null) count++;
    if (fatPer100g != null) count++;
    if (carbsPer100g != null) count++;
    return count;
  }

  factory ParsedNutritionLabel.fromJson(Map<String, dynamic> json) {
    return ParsedNutritionLabel(
      kcalPer100g: (json['kcal_per_100g'] as num?)?.toDouble(),
      proteinPer100g: (json['protein_per_100g'] as num?)?.toDouble(),
      fatPer100g: (json['fat_per_100g'] as num?)?.toDouble(),
      carbsPer100g: (json['carbs_per_100g'] as num?)?.toDouble(),
      fiberPer100g: (json['fiber_per_100g'] as num?)?.toDouble(),
      servingSizeG: (json['serving_size_g'] as num?)?.toDouble(),
      servingLabel: json['serving_label'] as String?,
      name: json['name'] as String?,
      brand: json['brand'] as String?,
      engine: (json['engine'] as String?) ?? 'gemini_vision',
      confidence: (json['confidence'] as String?) ?? 'low',
      warnings: (json['warnings'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
    );
  }
}

class NutritionLabelParser {
  const NutritionLabelParser._();

  static String _normalize(String input) {
    return input
        .toLowerCase()
        .replaceAll('\u00a0', ' ')
        .replaceAll('é', 'e')
        .replaceAll('è', 'e')
        .replaceAll('ê', 'e')
        .replaceAll('ë', 'e')
        .replaceAll('à', 'a')
        .replaceAll('â', 'a')
        .replaceAll('ä', 'a')
        .replaceAll('î', 'i')
        .replaceAll('ï', 'i')
        .replaceAll('ô', 'o')
        .replaceAll('ö', 'o')
        .replaceAll('ù', 'u')
        .replaceAll('û', 'u')
        .replaceAll('ü', 'u')
        .replaceAll('ç', 'c')
        .replaceAll('œ', 'oe');
  }

  static double? _parseNumber(String raw) {
    var cleaned = raw.trim().replaceAll(',', '.').replaceAll(' ', '');
    if (cleaned.startsWith('<')) {
      final upper = double.tryParse(cleaned.substring(1));
      return upper != null && upper >= 0
          ? double.parse((upper / 2.0).toStringAsFixed(1))
          : null;
    }
    return double.tryParse(cleaned);
  }

  static double? _validMacro(double? val) {
    if (val == null || !val.isFinite || val < 0 || val > 100.0) return null;
    return double.parse(val.toStringAsFixed(1));
  }

  static double? _validKcal(double? val) {
    if (val == null || !val.isFinite || val < 0 || val > 950.0) return null;
    return double.parse(val.toStringAsFixed(1));
  }

  /// Cluster ML Kit TextLines by vertical Y coordinate and sort left-to-right by X
  /// to reconstruct multi-column nutrition table rows accurately.
  static List<String> reconstructSpatialRows(List<OcrTextLine> lines) {
    if (lines.isEmpty) return const [];
    final sorted = [...lines]..sort((a, b) => a.centerY.compareTo(b.centerY));

    final clusters = <List<OcrTextLine>>[];
    for (final line in sorted) {
      var placed = false;
      for (final cluster in clusters) {
        final avgY = cluster.fold<double>(0, (s, l) => s + l.centerY) /
            cluster.length;
        final avgH = cluster.fold<double>(0, (s, l) => s + l.height) /
            cluster.length;
        final threshold = math.max(avgH * 0.65, 10.0);
        if ((line.centerY - avgY).abs() <= threshold) {
          cluster.add(line);
          placed = true;
          break;
        }
      }
      if (!placed) {
        clusters.add([line]);
      }
    }

    clusters.sort((a, b) {
      final ya = a.fold<double>(0, (s, l) => s + l.centerY) / a.length;
      final yb = b.fold<double>(0, (s, l) => s + l.centerY) / b.length;
      return ya.compareTo(yb);
    });

    return clusters.map((row) {
      row.sort((a, b) => a.left.compareTo(b.left));
      return row.map((l) => l.text.trim()).where((t) => t.isNotEmpty).join(' ');
    }).toList();
  }

  static double? _extractKcalFromText(String text) {
    final kcalMatch = RegExp(
      r'(\d+(?:[.,]\d+)?)\s*kcal\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (kcalMatch != null) {
      return _validKcal(_parseNumber(kcalMatch.group(1)!));
    }
    return null;
  }

  static double? _extractKjFromText(String text) {
    final kjMatch = RegExp(
      r'(\d+(?:[.,]\d+)?)\s*kj\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (kjMatch != null) {
      final kj = _parseNumber(kjMatch.group(1)!);
      if (kj != null && kj > 0 && kj <= 4000.0) {
        return kj;
      }
    }
    return null;
  }

  /// Extract the first gram value appearing in [segment] (prioritizing the 100g column).
  static double? _extractFirstGrams(String segment) {
    final gramMatch = RegExp(
      r'(<?\s*\d+(?:[.,]\d+)?)\s*g\b',
      caseSensitive: false,
    ).firstMatch(segment);
    if (gramMatch != null) {
      return _validMacro(_parseNumber(gramMatch.group(1)!));
    }
    final bareMatch = RegExp(
      r'(?:^|[\s:;|])(<?\s*\d+(?:[.,]\d+)?)(?:\s|$|[;|,])',
    ).firstMatch(segment);
    if (bareMatch != null) {
      return _validMacro(_parseNumber(bareMatch.group(1)!));
    }
    return null;
  }

  /// Extract value right after a keyword match inside an inline paragraph or row,
  /// stopping before excluded sub-nutrients ("dont", "satur", "sucre", "sel").
  static double? _extractAfterKeyword(String text, RegExp keywordPattern) {
    final match = keywordPattern.firstMatch(text);
    if (match == null) return null;
    var tail = text.substring(match.end);
    // Cut before sub-clauses or next nutrient keyword to avoid bleeding
    final stopMatch = RegExp(
      r'\b(dont|of which|satur|sucre|sugar|glucide|carbohydrate|lipide|matieres?\s+grasses|proteine|protein|fibre|fiber|sel|salt|sodium)\b',
      caseSensitive: false,
    ).firstMatch(tail);
    if (stopMatch != null) {
      tail = tail.substring(0, stopMatch.start);
    }
    return _extractFirstGrams(tail);
  }

  static (double?, String?) _extractServing(String normalizedAll) {
    // e.g. "pour 1 galette (10 g)", "par 2 tranches (45g)", "1 pot de 125 g"
    final namedPattern = RegExp(
      r'(?:pour|par|per)\s+(?:(\d+)\s+)?([a-z]{2,20})\s*(?:de\s*)?[\(\[]?\s*(\d+(?:[.,]\d+)?)\s*(g|ml)\b',
      caseSensitive: false,
    );
    for (final m in namedPattern.allMatches(normalizedAll)) {
      final countPrefix = m.group(1);
      final word = m.group(2)!.trim();
      if (word == '100' ||
          word == 'g' ||
          word == 'gr' ||
          word == 'ml' ||
          word == 'kj' ||
          word == 'kcal') {
        continue;
      }
      final qty = _parseNumber(m.group(3)!);
      if (qty != null && qty > 0 && qty <= 5000 && (qty - 100.0).abs() > 0.1) {
        final label = (countPrefix != null && countPrefix != '1')
            ? '$countPrefix $word'
            : word;
        return (double.parse(qty.toStringAsFixed(1)), label);
      }
    }

    // e.g. "portion : 30 g" or "serving size 30g"
    final genericPattern = RegExp(
      r'(?:portion|serving(?:\s+size)?)\s*[:=\-(]?\s*(\d+(?:[.,]\d+)?)\s*(g|ml)\b',
      caseSensitive: false,
    );
    final gm = genericPattern.firstMatch(normalizedAll);
    if (gm != null) {
      final qty = _parseNumber(gm.group(1)!);
      if (qty != null && qty > 0 && qty <= 5000) {
        return (double.parse(qty.toStringAsFixed(1)), 'portion');
      }
    }

    return (null, null);
  }

  static ParsedNutritionLabel parseSpatial(
    List<OcrTextLine> spatialLines, {
    String fallbackRawText = '',
  }) {
    final rows = spatialLines.isNotEmpty
        ? reconstructSpatialRows(spatialLines)
        : fallbackRawText
            .split(RegExp(r'\r?\n'))
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .toList();

    return _parseRows(rows, fallbackRawText: fallbackRawText);
  }

  static ParsedNutritionLabel parse(String rawText) {
    final rows = rawText
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    return _parseRows(rows, fallbackRawText: rawText);
  }

  static ParsedNutritionLabel _parseRows(
    List<String> rows, {
    required String fallbackRawText,
  }) {
    double? kcal;
    double? kj;
    double? fat;
    double? carbs;
    double? fiber;
    double? protein;
    final warnings = <String>[];

    final fatRe = RegExp(
      r'(?:matieres?\s+grasses|lipides|total\s+fat|\bfat\b)',
      caseSensitive: false,
    );
    final carbsRe = RegExp(
      r'(?:glucides|carbohydrates?|\bcarbs?\b)',
      caseSensitive: false,
    );
    final proteinRe = RegExp(
      r'(?:proteines?|proteins?)',
      caseSensitive: false,
    );
    final fiberRe = RegExp(
      r'(?:fibres?(?:\s+alimentaires)?|dietary\s+fib(?:re|er)|fib(?:re|er))',
      caseSensitive: false,
    );

    bool isSubFatLine(String line) =>
        (line.contains('satur') || line.contains('acides gras')) &&
        !line.contains('matieres grasses') &&
        !line.contains('lipides');

    bool isSubCarbLine(String line) =>
        (line.contains('sucre') || line.contains('sugar')) &&
        !line.contains('glucides') &&
        !line.contains('carbohydrate');

    bool isSaltLine(String line) =>
        RegExp(r'\b(sel|salt|sodium)\b').hasMatch(line) &&
        !fatRe.hasMatch(line) &&
        !carbsRe.hasMatch(line) &&
        !proteinRe.hasMatch(line);

    for (var i = 0; i < rows.length; i++) {
      final line = _normalize(rows[i]);
      final nextLine = i + 1 < rows.length ? _normalize(rows[i + 1]) : '';
      final combined = '$line $nextLine';

      if (isSaltLine(line)) continue;

      if (kcal == null &&
          (line.contains('energie') ||
              line.contains('energy') ||
              line.contains('valeur energetique') ||
              line.contains('kcal'))) {
        kcal = _extractKcalFromText(line) ?? _extractKcalFromText(combined);
        kj ??= _extractKjFromText(line) ?? _extractKjFromText(combined);
      }

      if (fat == null && fatRe.hasMatch(line) && !isSubFatLine(line)) {
        fat = _extractAfterKeyword(line, fatRe) ??
            (!isSubFatLine(nextLine) ? _extractFirstGrams(nextLine) : null);
      }

      if (carbs == null && carbsRe.hasMatch(line) && !isSubCarbLine(line)) {
        carbs = _extractAfterKeyword(line, carbsRe) ??
            (!isSubCarbLine(nextLine) ? _extractFirstGrams(nextLine) : null);
      }

      if (fiber == null && fiberRe.hasMatch(line)) {
        fiber = _extractAfterKeyword(line, fiberRe) ??
            _extractFirstGrams(nextLine);
      }

      if (protein == null && proteinRe.hasMatch(line)) {
        protein = _extractAfterKeyword(line, proteinRe) ??
            _extractFirstGrams(nextLine);
      }
    }

    // Inline paragraph fallback across full normalized text
    final fullNormalized = _normalize(
      rows.isNotEmpty ? rows.join(' ') : fallbackRawText,
    );
    kcal ??= _extractKcalFromText(fullNormalized);
    kj ??= _extractKjFromText(fullNormalized);
    fat ??= _extractAfterKeyword(fullNormalized, fatRe);
    carbs ??= _extractAfterKeyword(fullNormalized, carbsRe);
    fiber ??= _extractAfterKeyword(fullNormalized, fiberRe);
    protein ??= _extractAfterKeyword(fullNormalized, proteinRe);

    if (kcal == null && kj != null) {
      kcal = _validKcal(kj / 4.184);
      if (kcal != null) {
        warnings.add('Énergie convertie depuis kJ en kcal.');
      }
    }

    if (kcal == null && protein != null && fat != null && carbs != null) {
      final est = _validKcal(4.0 * protein + 9.0 * fat + 4.0 * carbs);
      if (est != null) {
        kcal = est;
        warnings.add('Calories estimées depuis les macros (4P + 9L + 4G).');
      }
    }

    final (servingG, servingLabel) = _extractServing(fullNormalized);

    final coreFound = [kcal, protein, fat, carbs].where((e) => e != null).length;
    final confidence = coreFound == 4
        ? 'high'
        : (coreFound >= 2 ? 'medium' : 'low');

    return ParsedNutritionLabel(
      kcalPer100g: kcal,
      proteinPer100g: protein,
      fatPer100g: fat,
      carbsPer100g: carbs,
      fiberPer100g: fiber,
      servingSizeG: servingG,
      servingLabel: servingLabel,
      engine: 'local_ocr',
      confidence: confidence,
      warnings: warnings,
    );
  }
}
