import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/services/nutrition_ocr_service.dart';
import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/utils/number_parsing.dart';
import 'package:malvifactor/features/food_logger/data/food_repository.dart';
import 'package:malvifactor/features/food_logger/data/nutrition_label_parser.dart';
import 'package:malvifactor/features/food_logger/providers/food_basket_provider.dart';

class NutritionLabelScannerScreen extends ConsumerStatefulWidget {
  const NutritionLabelScannerScreen({
    super.key,
    this.barcode,
    this.startManualOnly = false,
    this.initialImageSource,
  });

  final String? barcode;
  final bool startManualOnly;
  final ImageSource? initialImageSource;

  @override
  ConsumerState<NutritionLabelScannerScreen> createState() =>
      _NutritionLabelScannerScreenState();
}

class _NutritionLabelScannerScreenState
    extends ConsumerState<NutritionLabelScannerScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _brandCtrl = TextEditingController();
  final _servingSizeCtrl = TextEditingController();
  final _servingLabelCtrl = TextEditingController();
  final _kcalCtrl = TextEditingController();
  final _proteinCtrl = TextEditingController(text: '0');
  final _fatCtrl = TextEditingController(text: '0');
  final _carbsCtrl = TextEditingController(text: '0');
  final _fiberCtrl = TextEditingController(text: '0');

  Uint8List? _previewBytes;
  CancelToken? _activeCancelToken;
  bool _isScanning = false;
  bool _isSaving = false;
  ParsedNutritionLabel? _lastResult;
  String? _statusMessage;
  bool _statusIsWarning = false;

  @override
  void initState() {
    super.initState();
    if (!widget.startManualOnly) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _pickAndAnalyze(
          widget.initialImageSource ??
              (NutritionOcrService.isSupported
                  ? ImageSource.camera
                  : ImageSource.gallery),
        );
      });
    }
  }

  @override
  void dispose() {
    _activeCancelToken?.cancel('dispose');
    _nameCtrl.dispose();
    _brandCtrl.dispose();
    _servingSizeCtrl.dispose();
    _servingLabelCtrl.dispose();
    _kcalCtrl.dispose();
    _proteinCtrl.dispose();
    _fatCtrl.dispose();
    _carbsCtrl.dispose();
    _fiberCtrl.dispose();
    super.dispose();
  }

  void _cancelOngoingAnalysis() {
    _activeCancelToken?.cancel('cancelled_by_user');
    _activeCancelToken = null;
    if (mounted) {
      setState(() {
        _isScanning = false;
        _statusMessage = 'Analyse annulée. Vous pouvez réessayer ou saisir les valeurs.';
        _statusIsWarning = false;
      });
    }
  }

  bool _isVisionFallbackError(DioException e) {
    final code = e.response?.statusCode;
    if (code == 503 || code == 502 || code == 504) return true;
    if (e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.unknown) {
      return true;
    }
    final data = e.response?.data;
    if (data is Map<String, dynamic>) {
      final detail = data['detail'];
      if (detail is Map<String, dynamic> &&
          detail['code'] == 'vision_not_configured') {
        return true;
      }
    }
    return false;
  }

  Future<ParsedNutritionLabel?> _runLocalSpatialOcr(String imagePath) async {
    if (!NutritionOcrService.isSupported) return null;
    final spatial = await NutritionOcrService.recognizeSpatialFromImagePath(
      imagePath,
    );
    if (spatial == null) return null;
    if (spatial.lines.isEmpty && spatial.rawText.trim().isEmpty) {
      return null;
    }
    return NutritionLabelParser.parseSpatial(
      spatial.lines,
      fallbackRawText: spatial.rawText,
    );
  }

  void _applyParsedResult(ParsedNutritionLabel parsed) {
    if (parsed.kcalPer100g != null) {
      _kcalCtrl.text = _fmt(parsed.kcalPer100g!);
    }
    if (parsed.proteinPer100g != null) {
      _proteinCtrl.text = _fmt(parsed.proteinPer100g!);
    }
    if (parsed.fatPer100g != null) {
      _fatCtrl.text = _fmt(parsed.fatPer100g!);
    }
    if (parsed.carbsPer100g != null) {
      _carbsCtrl.text = _fmt(parsed.carbsPer100g!);
    }
    if (parsed.fiberPer100g != null) {
      _fiberCtrl.text = _fmt(parsed.fiberPer100g!);
    }
    if (parsed.servingSizeG != null && parsed.servingSizeG! > 0) {
      _servingSizeCtrl.text = _fmt(parsed.servingSizeG!);
      if (parsed.servingLabel != null &&
          parsed.servingLabel!.trim().isNotEmpty) {
        _servingLabelCtrl.text = parsed.servingLabel!.trim();
      }
    }
    if (parsed.name != null &&
        parsed.name!.trim().isNotEmpty &&
        _nameCtrl.text.trim().isEmpty) {
      _nameCtrl.text = parsed.name!.trim();
    }
    if (parsed.brand != null &&
        parsed.brand!.trim().isNotEmpty &&
        _brandCtrl.text.trim().isEmpty) {
      _brandCtrl.text = parsed.brand!.trim();
    }
  }

  Future<void> _pickAndAnalyze(ImageSource source) async {
    if (_isScanning) return;
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: source,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 80,
      );
      if (picked == null || !mounted) return;

      final bytes = await picked.readAsBytes();
      if (!mounted) return;

      final cancelToken = CancelToken();
      _activeCancelToken = cancelToken;

      setState(() {
        _previewBytes = bytes;
        _isScanning = true;
        _lastResult = null;
        _statusMessage = null;
        _statusIsWarning = false;
      });

      ParsedNutritionLabel? result;
      var fellBackToLocal = false;
      String? aiBlockNotice;

      try {
        result = await ref.read(foodRepositoryProvider).parseNutritionLabelImage(
              imageBytes: bytes,
              filename: picked.name.isNotEmpty ? picked.name : 'label.jpg',
              cancelToken: cancelToken,
            );
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) {
          return;
        }
        final code = e.response?.statusCode;
        if (code == 429 || code == 503) {
          final data = e.response?.data;
          if (data is Map) {
            final detail = data['detail'];
            if (detail is Map && detail['message'] != null) {
              aiBlockNotice = detail['message'].toString();
            } else if (detail is String && detail.trim().isNotEmpty) {
              aiBlockNotice = detail.trim();
            }
          }
        }
        if (_isVisionFallbackError(e)) {
          fellBackToLocal = true;
          result = await _runLocalSpatialOcr(picked.path);
        } else {
          fellBackToLocal = true;
          result = await _runLocalSpatialOcr(picked.path);
        }
      } catch (_) {
        if (cancelToken.isCancelled) return;
        fellBackToLocal = true;
        result = await _runLocalSpatialOcr(picked.path);
      }

      if (!mounted || cancelToken.isCancelled) return;

      if (result == null || !result.hasAnyValue) {
        setState(() {
          _isScanning = false;
          _activeCancelToken = null;
          _lastResult = result;
          _statusMessage = aiBlockNotice ??
              'Aucune valeur lisible détectée. Essayez avec une photo plus nette ou complétez manuellement.';
          _statusIsWarning = true;
        });
        return;
      }

      _applyParsedResult(result);
      final engineLabel = result.isVisionAi
          ? 'Vision IA'
          : (fellBackToLocal ? 'OCR local (hors-ligne)' : 'OCR local');
      setState(() {
        _isScanning = false;
        _activeCancelToken = null;
        _lastResult = result;
        _statusMessage =
            'Valeurs extraites par $engineLabel (${result!.detectedCoreCount}/4 macros). Vérifiez puis enregistrez.';
        _statusIsWarning = result.confidence == 'low';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isScanning = false;
        _activeCancelToken = null;
        _statusMessage = 'Erreur lors de la capture : $e';
        _statusIsWarning = true;
      });
    }
  }

  String _fmt(double v) => v.toStringAsFixed(v % 1 == 0 ? 0 : 1);

  double _parse(TextEditingController c) => parseFrDouble(c.text) ?? 0.0;

  Future<void> _save() async {
    if (_isSaving || _isScanning) return;
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);
    try {
      final parsedServing = parseFrDouble(_servingSizeCtrl.text);
      final validServing = (parsedServing != null &&
              parsedServing > 0 &&
              parsedServing <= 5000)
          ? parsedServing
          : null;

      final food = await ref.read(foodRepositoryProvider).createCustomFood(
            name: _nameCtrl.text.trim(),
            brand: _brandCtrl.text.trim(),
            externalId: widget.barcode,
            servingSizeG: validServing,
            servingLabel: validServing != null
                ? _servingLabelCtrl.text.trim()
                : null,
            kcalPer100g: _parse(_kcalCtrl),
            proteinPer100g: _parse(_proteinCtrl),
            fatPer100g: _parse(_fatCtrl),
            carbsPer100g: _parse(_carbsCtrl),
            fiberPer100g: _parse(_fiberCtrl),
          );

      ref.invalidate(customFoodsProvider);
      ref.invalidate(foodSuggestionsProvider);

      if (!mounted) return;
      Navigator.of(context).pop<FoodModel>(food);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erreur lors de la création : $e'),
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    const cyan = Color(0xFF22D3EE);
    final res = _lastResult;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.startManualOnly
              ? 'Nouvel aliment (100 g)'
              : 'Scanner l’étiquette',
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            32 + MediaQuery.viewPaddingOf(context).bottom,
          ),
          children: [
            if (widget.barcode != null && widget.barcode!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: AppTheme.matteCardDecoration(borderRadius: 12),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.qr_code_scanner_rounded,
                        size: 16,
                        color: AppColors.calories,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Code-barres associé : ${widget.barcode}',
                        style: AppTheme.numericStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Row(
              children: [
                if (NutritionOcrService.isSupported) ...[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isScanning
                          ? null
                          : () => _pickAndAnalyze(ImageSource.camera),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        side: const BorderSide(color: AppColors.calories),
                        foregroundColor: AppColors.calories,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(LucideIcons.camera, size: 17),
                      label: Text(
                        _previewBytes == null
                            ? 'Photo étiquette'
                            : 'Re-scanner',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isScanning
                        ? null
                        : () => _pickAndAnalyze(ImageSource.gallery),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      side: const BorderSide(color: AppColors.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(LucideIcons.image, size: 17),
                    label: const Text('Galerie'),
                  ),
                ),
              ],
            ),
            if (_isScanning) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: cyan.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cyan.withValues(alpha: 0.35)),
                ),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: cyan,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Analyse de l’étiquette...',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Extraction des macros pour 100 g et de la portion',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: _cancelOngoingAnalysis,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.textSecondary,
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('Annuler'),
                    ),
                  ],
                ),
              ),
            ],
            if (_previewBytes != null) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  height: 120,
                  child: Image.memory(
                    _previewBytes!,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ],
            if (_statusMessage != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: (_statusIsWarning
                          ? AppColors.warning
                          : (res?.isVisionAi == true ? cyan : AppColors.calories))
                      .withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: (_statusIsWarning
                            ? AppColors.warning
                            : (res?.isVisionAi == true
                                ? cyan
                                : AppColors.calories))
                        .withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          _statusIsWarning
                              ? LucideIcons.triangleAlert
                              : (res?.isVisionAi == true
                                  ? LucideIcons.sparkles
                                  : LucideIcons.scanText),
                          size: 15,
                          color: _statusIsWarning
                              ? AppColors.warning
                              : (res?.isVisionAi == true
                                  ? cyan
                                  : AppColors.calories),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _statusMessage!,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: _statusIsWarning
                                  ? AppColors.warning
                                  : AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (res != null && res.warnings.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      for (final w in res.warnings)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            '• $w',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                    ],
                    if (!_isScanning) ...[
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () => _pickAndAnalyze(
                            NutritionOcrService.isSupported
                                ? ImageSource.camera
                                : ImageSource.gallery,
                          ),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            foregroundColor: cyan,
                          ),
                          icon: const Icon(LucideIcons.refreshCw, size: 13),
                          label: const Text(
                            'Re-scanner l’étiquette',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            TextFormField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Nom du produit *',
              ),
              validator: (v) =>
                  v == null || v.trim().isEmpty ? 'Nom requis' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _brandCtrl,
              decoration: const InputDecoration(
                labelText: 'Marque (optionnel)',
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Valeurs nutritionnelles pour 100 g',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _kcalCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Calories (kcal) *',
                    ),
                    validator: (v) {
                      final parsed = double.tryParse(
                        (v ?? '').trim().replaceAll(',', '.'),
                      );
                      if (parsed == null || parsed < 0) return 'Invalide';
                      return null;
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _fiberCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Fibres (g)',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _proteinCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Protéines (g)'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    controller: _fatCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Lipides (g)'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    controller: _carbsCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Glucides (g)'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Text(
              'Portion par défaut (optionnel)',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextFormField(
                    controller: _servingSizeCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Portion (g)',
                      hintText: 'ex. 30',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 3,
                  child: TextFormField(
                    controller: _servingLabelCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nom portion',
                      hintText: 'galette, pot, tranche...',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            ElevatedButton.icon(
              onPressed: (_isSaving || _isScanning) ? null : _save,
              icon: _isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.background,
                      ),
                    )
                  : const Icon(LucideIcons.save),
              label: const Text('Enregistrer et choisir la quantité'),
            ),
          ],
        ),
      ),
    );
  }
}
