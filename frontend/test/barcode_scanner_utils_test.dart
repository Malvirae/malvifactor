import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'package:malvifactor/features/food_logger/data/barcode_scanner_utils.dart';

void main() {
  group('BarcodeScannerUtils checksum validation', () {
    test('validates EAN-13 codes accurately', () {
      expect(
        BarcodeScannerUtils.isValidFoodBarcode(
          '3017620422003',
          format: BarcodeFormat.ean13,
        ),
        isTrue,
      );
      expect(
        BarcodeScannerUtils.isValidFoodBarcode(
          '3017620422004',
          format: BarcodeFormat.ean13,
        ),
        isFalse,
      );
      expect(
        BarcodeScannerUtils.isValidFoodBarcode(
          '301762042200A',
          format: BarcodeFormat.ean13,
        ),
        isFalse,
      );
    });

    test('validates EAN-8 codes (Lidl-style) accurately', () {
      expect(
        BarcodeScannerUtils.isValidFoodBarcode(
          '96385074',
          format: BarcodeFormat.ean8,
        ),
        isTrue,
      );
      expect(
        BarcodeScannerUtils.isValidFoodBarcode(
          '20123451',
          format: BarcodeFormat.ean8,
        ),
        isTrue,
      );
      expect(
        BarcodeScannerUtils.isValidFoodBarcode(
          '96385075',
          format: BarcodeFormat.ean8,
        ),
        isFalse,
      );
    });

    test('validates UPC-A and UPC-E codes accurately', () {
      expect(
        BarcodeScannerUtils.isValidFoodBarcode(
          '036000291452',
          format: BarcodeFormat.upcA,
        ),
        isTrue,
      );
      expect(
        BarcodeScannerUtils.isValidFoodBarcode(
          '036000291453',
          format: BarcodeFormat.upcA,
        ),
        isFalse,
      );
      expect(
        BarcodeScannerUtils.expandUpcEToUpcA('04252614'),
        equals('042100005264'),
      );
      expect(
        BarcodeScannerUtils.isValidFoodBarcode(
          '04252614',
          format: BarcodeFormat.upcE,
        ),
        isTrue,
      );
      expect(
        BarcodeScannerUtils.isValidFoodBarcode(
          '04252615',
          format: BarcodeFormat.upcE,
        ),
        isFalse,
      );
    });

    test('validates numeric Code128 / ITF between 8 and 14 digits', () {
      expect(
        BarcodeScannerUtils.isValidFoodBarcode(
          '20012345',
          format: BarcodeFormat.code128,
        ),
        isTrue,
      );
      expect(
        BarcodeScannerUtils.isValidFoodBarcode(
          '12345678901234',
          format: BarcodeFormat.itf,
        ),
        isTrue,
      );
      expect(
        BarcodeScannerUtils.isValidFoodBarcode(
          '1234567',
          format: BarcodeFormat.code128,
        ),
        isFalse,
      );
      expect(
        BarcodeScannerUtils.isValidFoodBarcode(
          'ABC12345678',
          format: BarcodeFormat.code128,
        ),
        isFalse,
      );
    });

    test('pickBestValidBarcode ignores invalid checksums and prioritizes EAN-13', () {
      const invalidEan13 = Barcode(
        rawValue: '3017620422009',
        format: BarcodeFormat.ean13,
      );
      const validEan8 = Barcode(
        rawValue: '96385074',
        format: BarcodeFormat.ean8,
      );
      const validEan13 = Barcode(
        rawValue: '3017620422003',
        format: BarcodeFormat.ean13,
      );

      expect(
        BarcodeScannerUtils.pickBestValidBarcode([invalidEan13]),
        isNull,
      );
      expect(
        BarcodeScannerUtils.pickBestValidBarcode([invalidEan13, validEan8])
            ?.rawValue,
        equals('96385074'),
      );
      expect(
        BarcodeScannerUtils.pickBestValidBarcode([validEan8, validEan13])
            ?.rawValue,
        equals('3017620422003'),
      );
    });
  });

  group('BarcodeScannerUtils corners -> Rect projection', () {
    test('projects portrait ML Kit corners from landscape 1280x720 sensor with BoxFit.cover', () {
      // Widget is portrait 400x800; sensor reports 1280x720 -> swapped effective 720x1280.
      // scale = max(400/720, 800/1280) = max(0.5555..., 0.625) = 0.625.
      // scaledW = 720 * 0.625 = 450 -> offsetX = (400 - 450) / 2 = -25.
      // scaledH = 1280 * 0.625 = 800 -> offsetY = 0.
      const corners = [
        Offset(200, 480),
        Offset(520, 480),
        Offset(520, 640),
        Offset(200, 640),
      ];
      final rect = BarcodeScannerUtils.projectBarcodeCornersToWidgetRect(
        corners: corners,
        imageSize: const Size(1280, 720),
        widgetSize: const Size(400, 800),
      );

      // Projected raw x: 200*0.625 - 25 = 100 .. 520*0.625 - 25 = 300 (+12 padding -> 88..312)
      // Projected raw y: 480*0.625 = 300 .. 640*0.625 = 400 (+12 padding -> 288..412)
      expect(rect.left, closeTo(88.0, 0.5));
      expect(rect.right, closeTo(312.0, 0.5));
      expect(rect.top, closeTo(288.0, 0.5));
      expect(rect.bottom, closeTo(412.0, 0.5));
    });

    test('enforces minimum size 80x50 for very small barcodes', () {
      const tinyCorners = [
        Offset(350, 600),
        Offset(370, 600),
        Offset(370, 610),
        Offset(350, 610),
      ];
      final rect = BarcodeScannerUtils.projectBarcodeCornersToWidgetRect(
        corners: tinyCorners,
        imageSize: const Size(1280, 720),
        widgetSize: const Size(400, 800),
      );
      expect(rect.width, greaterThanOrEqualTo(80.0));
      expect(rect.height, greaterThanOrEqualTo(50.0));
    });

    test('clamps giant full-width barcodes inside 16px edge margin', () {
      const giantCorners = [
        Offset(0, 500),
        Offset(720, 500),
        Offset(720, 620),
        Offset(0, 620),
      ];
      final rect = BarcodeScannerUtils.projectBarcodeCornersToWidgetRect(
        corners: giantCorners,
        imageSize: const Size(1280, 720),
        widgetSize: const Size(400, 800),
      );
      expect(rect.left, greaterThanOrEqualTo(16.0));
      expect(rect.right, lessThanOrEqualTo(384.0));
      expect(rect.top, greaterThanOrEqualTo(16.0));
      expect(rect.bottom, lessThanOrEqualTo(784.0));
    });

    test('falls back cleanly to centered rect when corners are empty', () {
      final rect = BarcodeScannerUtils.projectBarcodeCornersToWidgetRect(
        corners: const [],
        imageSize: const Size(1280, 720),
        widgetSize: const Size(400, 800),
      );
      expect(rect.width, closeTo(220.0, 0.5));
      expect(rect.height, closeTo(100.0, 0.5));
      expect(rect.center.dx, closeTo(200.0, 0.5));
    });
  });
}
