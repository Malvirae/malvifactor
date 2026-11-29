import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

class OcrTextLine {
  const OcrTextLine({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;

  double get centerY => (top + bottom) / 2.0;
  double get height => (bottom - top).abs();
}

class OcrRecognitionResult {
  const OcrRecognitionResult({
    required this.rawText,
    required this.lines,
  });

  final String rawText;
  final List<OcrTextLine> lines;
}

class NutritionOcrService {
  const NutritionOcrService._();

  static bool get isSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static Future<OcrRecognitionResult?> recognizeSpatialFromImagePath(
    String imagePath,
  ) async {
    if (!isSupported) return null;

    final inputImage = InputImage.fromFilePath(imagePath);
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final recognized = await recognizer.processImage(inputImage);
      final ocrLines = <OcrTextLine>[];
      for (final block in recognized.blocks) {
        for (final line in block.lines) {
          final cleaned = line.text.trim();
          if (cleaned.isEmpty) continue;
          final box = line.boundingBox;
          ocrLines.add(
            OcrTextLine(
              text: cleaned,
              left: box.left,
              top: box.top,
              right: box.right,
              bottom: box.bottom,
            ),
          );
        }
      }
      return OcrRecognitionResult(
        rawText: recognized.text,
        lines: ocrLines,
      );
    } finally {
      await recognizer.close();
    }
  }

  static Future<String?> recognizeTextFromImagePath(String imagePath) async {
    final result = await recognizeSpatialFromImagePath(imagePath);
    return result?.rawText;
  }
}
