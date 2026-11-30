import 'dart:math' as math;
import 'dart:ui';

import 'package:mobile_scanner/mobile_scanner.dart';

class BarcodeScannerUtils {
  const BarcodeScannerUtils._();

  /// Supported camera formats for food scanning.
  ///
  /// Explicitly EXCLUDES `BarcodeFormat.itf` (carton/logistics format without
  /// mandatory checksum that frequently misreads truncated digit pairs on curved
  /// bottles and locks on the 1st frame).
  static const List<BarcodeFormat> supportedCameraFormats = [
    BarcodeFormat.ean13,
    BarcodeFormat.ean8,
    BarcodeFormat.upcA,
    BarcodeFormat.upcE,
    BarcodeFormat.code128,
  ];

  /// Retail formats with strict checksum validation accepted on the 1st frame.
  static bool isInstantRetailFormat(BarcodeFormat format) {
    return format == BarcodeFormat.ean13 ||
        format == BarcodeFormat.ean8 ||
        format == BarcodeFormat.upcA ||
        format == BarcodeFormat.upcE;
  }

  /// Strict GS1 modulo-10 checksum validation for EAN-8 (8), UPC-A (12),
  /// EAN-13 (13), and GTIN-14 (14) numeric codes.
  static bool isValidGs1Checksum(String raw) {
    final code = raw.trim();
    if (!RegExp(r'^(\d{8}|\d{12}|\d{13}|\d{14})$').hasMatch(code)) {
      return false;
    }
    var sum = 0;
    var weight = 3;
    for (var i = code.length - 2; i >= 0; i--) {
      sum += (code.codeUnitAt(i) - 48) * weight;
      weight = weight == 3 ? 1 : 3;
    }
    final expectedCheck = (10 - (sum % 10)) % 10;
    final actualCheck = code.codeUnitAt(code.length - 1) - 48;
    return expectedCheck == actualCheck;
  }

  /// Expand an 8-digit UPC-E barcode (number system 0/1 + 6 digits + check digit)
  /// to its canonical 12-digit UPC-A representation for modulo-10 verification.
  static String? expandUpcEToUpcA(String raw) {
    final code = raw.trim();
    if (!RegExp(r'^[01]\d{7}$').hasMatch(code)) {
      return null;
    }
    final ns = code[0];
    final d1 = code[1];
    final d2 = code[2];
    final d3 = code[3];
    final d4 = code[4];
    final d5 = code[5];
    final d6 = code[6];
    final chk = code[7];

    switch (d6) {
      case '0':
      case '1':
      case '2':
        return '$ns$d1$d2${d6}0000$d3$d4$d5$chk';
      case '3':
        return '$ns$d1$d2${d3}00000$d4$d5$chk';
      case '4':
        return '$ns$d1$d2$d3${d4}00000$d5$chk';
      default:
        return '$ns$d1$d2$d3$d4${d5}0000$d6$chk';
    }
  }

  /// Validate an 8-digit UPC-E barcode by expanding it to UPC-A and verifying checksum.
  static bool isValidUpcE(String raw) {
    final expanded = expandUpcEToUpcA(raw);
    if (expanded == null) return false;
    return isValidGs1Checksum(expanded);
  }

  /// Validate a detected food barcode:
  /// - EAN-13 / EAN-8 / UPC-A: strict GS1 modulo-10 checksum (1st-frame instant).
  /// - UPC-E: expansion to UPC-A + modulo-10 checksum (1st-frame instant).
  /// - Code128: numeric only, 8 to 14 digits (requires 3 consecutive identical
  ///   frames via [BarcodeFrameStabilizer] before locking).
  /// - ITF: ALWAYS rejected to prevent truncated digit-pair misreads on bottles.
  static bool isValidFoodBarcode(
    String raw, {
    BarcodeFormat format = BarcodeFormat.unknown,
  }) {
    final code = raw.trim();
    if (code.isEmpty) return false;

    switch (format) {
      case BarcodeFormat.ean13:
        return code.length == 13 && isValidGs1Checksum(code);
      case BarcodeFormat.ean8:
        return code.length == 8 && isValidGs1Checksum(code);
      case BarcodeFormat.upcA:
        return code.length == 12 && isValidGs1Checksum(code);
      case BarcodeFormat.upcE:
        if (code.length == 12) return isValidGs1Checksum(code);
        return isValidUpcE(code);
      case BarcodeFormat.code128:
        return RegExp(r'^\d{8,14}$').hasMatch(code);
      case BarcodeFormat.itf:
        return false;
      default:
        if (code.length == 8 || code.length == 12 || code.length == 13) {
          return isValidGs1Checksum(code) || isValidUpcE(code);
        }
        return false;
    }
  }

  static int _formatPriority(Barcode barcode) {
    final len = (barcode.rawValue ?? '').trim().length;
    switch (barcode.format) {
      case BarcodeFormat.ean13:
        return 500 + len;
      case BarcodeFormat.upcA:
        return 400 + len;
      case BarcodeFormat.ean8:
        return 300 + len;
      case BarcodeFormat.upcE:
        return 250 + len;
      case BarcodeFormat.code128:
        return 100 + len;
      default:
        return len;
    }
  }

  /// Select the highest-priority valid food barcode from a single camera frame.
  static Barcode? pickBestValidBarcode(List<Barcode> barcodes) {
    Barcode? best;
    var bestScore = -1;
    for (final barcode in barcodes) {
      final raw = barcode.rawValue?.trim() ?? '';
      if (!isValidFoodBarcode(raw, format: barcode.format)) continue;
      final score = _formatPriority(barcode);
      if (score > bestScore) {
        best = barcode;
        bestScore = score;
      }
    }
    return best;
  }

  /// Centered airy idle reticle rect before detection.
  static Rect defaultIdleReticleRect(Size widgetSize) {
    final width = math.min(widgetSize.width * 0.78, 300.0);
    final height = math.min(widgetSize.height * 0.24, 170.0);
    return Rect.fromCenter(
      center: Offset(widgetSize.width / 2.0, widgetSize.height * 0.45),
      width: width,
      height: height,
    );
  }

  /// Fallback locked rect when the platform does not return corner points (e.g. Web).
  static Rect fallbackLockedRect(Size widgetSize) {
    final width = math.min(widgetSize.width - 48.0, 220.0);
    const height = 100.0;
    return Rect.fromCenter(
      center: Offset(widgetSize.width / 2.0, widgetSize.height * 0.45),
      width: math.max(80.0, width),
      height: height,
    );
  }

  /// Project camera-space [corners] (with [imageSize]) to widget-space [Rect]
  /// accounting for [BoxFit.cover] scaling, centering offset, and sensor orientation
  /// swap when the camera frame is landscape while the display widget is portrait.
  static Rect projectBarcodeCornersToWidgetRect({
    required List<Offset> corners,
    required Size imageSize,
    required Size widgetSize,
    double padding = 12.0,
    double minWidth = 80.0,
    double minHeight = 50.0,
    double edgeMargin = 16.0,
  }) {
    if (widgetSize.width <= 0 || widgetSize.height <= 0) {
      return Rect.zero;
    }
    if (corners.length < 2 || imageSize.width <= 0 || imageSize.height <= 0) {
      return fallbackLockedRect(widgetSize);
    }

    // Align sensor orientation with widget orientation when ML Kit already rotated corners.
    var effectiveW = imageSize.width;
    var effectiveH = imageSize.height;
    final widgetIsPortrait = widgetSize.height > widgetSize.width;
    final imageIsLandscape = imageSize.width > imageSize.height;
    final widgetIsLandscape = widgetSize.width > widgetSize.height;
    final imageIsPortrait = imageSize.height > imageSize.width;

    if ((widgetIsPortrait && imageIsLandscape) ||
        (widgetIsLandscape && imageIsPortrait)) {
      effectiveW = imageSize.height;
      effectiveH = imageSize.width;
    }

    final scale = math.max(
      widgetSize.width / effectiveW,
      widgetSize.height / effectiveH,
    );
    final scaledW = effectiveW * scale;
    final scaledH = effectiveH * scale;
    final offsetX = (widgetSize.width - scaledW) / 2.0;
    final offsetY = (widgetSize.height - scaledH) / 2.0;

    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;

    for (final pt in corners) {
      final px = pt.dx * scale + offsetX;
      final py = pt.dy * scale + offsetY;
      if (px < minX) minX = px;
      if (py < minY) minY = py;
      if (px > maxX) maxX = px;
      if (py > maxY) maxY = py;
    }

    if (!minX.isFinite || !minY.isFinite || !maxX.isFinite || !maxY.isFinite) {
      return fallbackLockedRect(widgetSize);
    }

    // Apply padding and enforce comfortable minimum dimensions around center.
    var left = minX - padding;
    var top = minY - padding;
    var right = maxX + padding;
    var bottom = maxY + padding;

    final center = Offset((left + right) / 2.0, (top + bottom) / 2.0);
    final maxAllowedW = math.max(minWidth, widgetSize.width - edgeMargin * 2.0);
    final maxAllowedH =
        math.max(minHeight, widgetSize.height - edgeMargin * 2.0);

    final width = (right - left).clamp(minWidth, maxAllowedW);
    final height = (bottom - top).clamp(minHeight, maxAllowedH);

    left = center.dx - width / 2.0;
    top = center.dy - height / 2.0;

    // Clamp cleanly inside screen bounds with edgeMargin safety padding.
    final minLeft = edgeMargin;
    final maxLeft = math.max(edgeMargin, widgetSize.width - edgeMargin - width);
    final minTop = edgeMargin;
    final maxTop =
        math.max(edgeMargin, widgetSize.height - edgeMargin - height);

    left = left.clamp(minLeft, maxLeft);
    top = top.clamp(minTop, maxTop);

    return Rect.fromLTWH(left, top, width, height);
  }
}

/// Multi-frame stabilizer ensuring strict retail barcodes lock instantaneously
/// on frame 1 while `BarcodeFormat.code128` requires 3 strictly identical
/// consecutive frames so a partial Code128 never preempts a complete EAN-13.
class BarcodeFrameStabilizer {
  static const int requiredCode128Frames = 3;

  String? _lastCode128;
  int _code128Streak = 0;

  void reset() {
    _lastCode128 = null;
    _code128Streak = 0;
  }

  Barcode? processFrame(List<Barcode> barcodes) {
    final best = BarcodeScannerUtils.pickBestValidBarcode(barcodes);
    if (best == null) {
      reset();
      return null;
    }

    if (best.format == BarcodeFormat.code128) {
      final code = (best.rawValue ?? '').trim();
      if (code == _lastCode128) {
        _code128Streak += 1;
      } else {
        _lastCode128 = code;
        _code128Streak = 1;
      }
      if (_code128Streak >= requiredCode128Frames) {
        reset();
        return best;
      }
      return null;
    }

    reset();
    return best;
  }
}
