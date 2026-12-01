import 'package:intl/intl.dart';

/// Pure French formatting utilities for the OLED Sysadmin Console.

String formatBytesFr(int bytes) {
  if (bytes < 1024) return '$bytes o';
  final kb = bytes / 1024.0;
  if (kb < 1024.0) {
    return '${kb.toStringAsFixed(kb >= 100 ? 0 : 1).replaceAll('.', ',')} Ko';
  }
  final mb = kb / 1024.0;
  if (mb < 1024.0) {
    return '${mb.toStringAsFixed(mb >= 100 ? 0 : 1).replaceAll('.', ',')} Mo';
  }
  final gb = mb / 1024.0;
  return '${gb.toStringAsFixed(2).replaceAll('.', ',')} Go';
}

String formatUptimeFr(int totalSeconds) {
  final secs = totalSeconds < 0 ? 0 : totalSeconds;
  if (secs < 60) return '$secs s';
  final mins = secs ~/ 60;
  if (mins < 60) return '$mins min';
  final hours = mins ~/ 60;
  final remMins = mins % 60;
  if (hours < 24) {
    return remMins > 0 ? '${hours}h ${remMins.toString().padLeft(2, '0')}m' : '${hours}h';
  }
  final days = hours ~/ 24;
  final remHours = hours % 24;
  return remHours > 0 ? '${days}j ${remHours}h' : '${days}j';
}

String formatCompactCountFr(int count) {
  if (count >= 1000000) {
    final m = count / 1000000.0;
    return '${m.toStringAsFixed(m >= 10 ? 1 : 2).replaceAll('.', ',')} M';
  }
  if (count >= 10000) {
    final k = count / 1000.0;
    return '${k.toStringAsFixed(1).replaceAll('.', ',')} k';
  }
  final digits = count.toString();
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    final fromRight = digits.length - i;
    if (i > 0 && fromRight % 3 == 0) {
      buf.write('\u00A0');
    }
    buf.write(digits[i]);
  }
  return buf.toString();
}

String formatRelativeActivityFr(
  DateTime? lastActiveAt,
  DateTime? lastActivityDate, {
  DateTime? now,
}) {
  final reference = (now ?? DateTime.now()).toUtc();
  if (lastActiveAt != null) {
    final diff = reference.difference(lastActiveAt.toUtc());
    if (diff.isNegative || diff.inMinutes < 1) {
      return 'Actif à l’instant';
    }
    if (diff.inMinutes < 60) {
      return 'Actif il y a ${diff.inMinutes} min';
    }
    if (diff.inHours < 24) {
      return 'Actif il y a ${diff.inHours} h';
    }
    if (diff.inDays < 30) {
      return 'Actif il y a ${diff.inDays} j';
    }
    return 'Actif le ${DateFormat('dd/MM/yyyy').format(lastActiveAt.toLocal())}';
  }
  if (lastActivityDate != null) {
    return 'Dernier log le ${DateFormat('dd/MM/yyyy').format(lastActivityDate)}';
  }
  return 'Jamais connecté';
}

String formatAiFeatureLabel(String feature) {
  switch (feature) {
    case 'food_estimate':
      return 'Estimation repas';
    case 'label_scan':
      return 'Scan étiquette';
    case 'menu_scan':
      return 'Scan menu';
    case 'recipe_import':
      return 'Import recette';
    case 'recipe_optimize':
      return 'Optimisation recette';
    case 'diagnostic_30d':
      return 'Diagnostic 30 j';
    default:
      return feature;
  }
}

String formatUserAiQuotaSummary({
  required int usedToday,
  required int? overrideLimit,
  required int defaultLimit,
}) {
  final effectiveLimit = overrideLimit ?? defaultLimit;
  if (effectiveLimit <= 0) {
    return '$usedToday/∞';
  }
  return '$usedToday/$effectiveLimit';
}
