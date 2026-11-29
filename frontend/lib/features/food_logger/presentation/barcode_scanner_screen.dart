import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/features/food_logger/data/food_repository.dart';
import 'package:malvifactor/features/food_logger/presentation/nutrition_label_scanner_screen.dart';

enum UnknownBarcodeAction { scanLabel, manual, cancel }

class BarcodeScanResult {
  const BarcodeScanResult({
    required this.food,
    this.isNewlyCreated = false,
  });

  final FoodModel food;
  final bool isNewlyCreated;
}

class BarcodeScannerScreen extends ConsumerStatefulWidget {
  const BarcodeScannerScreen({
    super.key,
    this.isActive = true,
  });

  final bool isActive;

  @override
  ConsumerState<BarcodeScannerScreen> createState() =>
      _BarcodeScannerScreenState();
}

class _BarcodeScannerScreenState extends ConsumerState<BarcodeScannerScreen>
    with WidgetsBindingObserver {
  final TextEditingController _manualController = TextEditingController();
  MobileScannerController? _scannerController;

  bool _isHandlingBarcode = false;
  bool _isSearching = false;
  bool _torchOn = false;
  bool _startingCamera = false;
  bool _permissionGranted = false;
  bool _permanentlyDenied = false;
  String? _cameraError;
  String? _error;

  DateTime? _cameraStartedAt;
  String? _candidateCode;
  int _candidateHits = 0;
  DateTime? _candidateFirstSeenAt;

  static const int _requiredConsensusHits = 3;
  static const Duration _autofocusWarmup = Duration(milliseconds: 350);
  static const Duration _consensusWindow = Duration(milliseconds: 1200);

  bool get _useCamera =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_useCamera) {
      _scannerController = MobileScannerController(
        autoStart: false,
        detectionSpeed: DetectionSpeed.normal,
        formats: const [
          BarcodeFormat.ean13,
          BarcodeFormat.ean8,
          BarcodeFormat.upcA,
          BarcodeFormat.upcE,
        ],
      );
      if (widget.isActive) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.isActive) {
            _initAndStartCamera();
          }
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant BarcodeScannerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_useCamera) return;
    if (!oldWidget.isActive && widget.isActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.isActive) {
          _initAndStartCamera();
        }
      });
    } else if (oldWidget.isActive && !widget.isActive) {
      _stopCamera();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_useCamera) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _stopCamera();
    } else if (state == AppLifecycleState.resumed &&
        widget.isActive &&
        !_isHandlingBarcode) {
      _initAndStartCamera();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _manualController.dispose();
    _scannerController?.dispose();
    super.dispose();
  }

  void _resetConsensus() {
    _candidateCode = null;
    _candidateHits = 0;
    _candidateFirstSeenAt = null;
  }

  /// Strict GS1 EAN-8 / UPC-A (12) / EAN-13 digits-only & modulo-10 checksum validation.
  bool _isValidEanUpc(String raw) {
    final code = raw.trim();
    if (!RegExp(r'^(\d{8}|\d{12}|\d{13})$').hasMatch(code)) {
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

  void _handleBarcodeCapture(BarcodeCapture capture) {
    if (_isHandlingBarcode || _isSearching || _cameraStartedAt == null) return;

    final now = DateTime.now();
    if (now.difference(_cameraStartedAt!) < _autofocusWarmup) {
      return;
    }

    final validCodes = <String>[];
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue?.trim();
      if (raw != null && _isValidEanUpc(raw)) {
        validCodes.add(raw);
      }
    }
    if (validCodes.isEmpty) {
      return;
    }

    // Prioritize EAN-13 (13 digits) over shorter codes if multiple appear in the same frame.
    validCodes.sort((a, b) => b.length.compareTo(a.length));
    final bestCode = validCodes.first;

    if (_candidateCode == bestCode &&
        _candidateFirstSeenAt != null &&
        now.difference(_candidateFirstSeenAt!) <= _consensusWindow) {
      _candidateHits += 1;
    } else {
      _candidateCode = bestCode;
      _candidateHits = 1;
      _candidateFirstSeenAt = now;
    }

    if (_candidateHits >= _requiredConsensusHits) {
      _isHandlingBarcode = true;
      _resetConsensus();
      HapticFeedback.mediumImpact();
      unawaited(_lookupBarcode(bestCode));
    }
  }

  Future<void> _resumeScannerAfterCancel() async {
    if (!mounted) return;
    _resetConsensus();
    setState(() {
      _isHandlingBarcode = false;
      _isSearching = false;
    });
    if (_useCamera && widget.isActive) {
      await Future<void>.delayed(const Duration(milliseconds: 220));
      if (mounted && widget.isActive && !_isHandlingBarcode) {
        await _initAndStartCamera();
      }
    }
  }

  Future<void> _openManualBarcodeDialog() async {
    if (_isHandlingBarcode || _isSearching) return;
    _isHandlingBarcode = true;
    await _stopCamera();
    if (!mounted) return;

    final ctrl = TextEditingController();
    final entered = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Saisir le code-barres'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          style: AppTheme.numericStyle(fontSize: 16),
          decoration: const InputDecoration(
            labelText: 'Code EAN / UPC',
            hintText: '3017620422003',
          ),
          onSubmitted: (value) => Navigator.of(ctx).pop(value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Rechercher'),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (!mounted) return;
    if (entered != null && entered.isNotEmpty) {
      await _lookupBarcode(entered);
    } else {
      await _resumeScannerAfterCancel();
    }
  }

  Future<void> _stopCamera() async {
    final ctrl = _scannerController;
    _cameraStartedAt = null;
    _resetConsensus();
    if (ctrl == null) return;
    try {
      if (ctrl.value.isRunning) {
        await ctrl.stop();
      }
    } catch (_) {
      // Ignore stop errors during teardown/backgrounding.
    }
  }

  Future<void> _initAndStartCamera() async {
    final ctrl = _scannerController;
    if (!_useCamera || ctrl == null || _startingCamera || !widget.isActive) {
      return;
    }

    _startingCamera = true;
    if (mounted) {
      setState(() {
        _cameraError = null;
      });
    }

    try {
      var status = await Permission.camera.status;
      if (!status.isGranted) {
        status = await Permission.camera.request();
      }

      if (!mounted) return;

      if (status.isPermanentlyDenied || status.isRestricted) {
        setState(() {
          _permissionGranted = false;
          _permanentlyDenied = true;
          _cameraError =
              'L’accès à la caméra est refusé de façon permanente. Activez-le dans les paramètres de l’application.';
        });
        return;
      }

      if (!status.isGranted) {
        setState(() {
          _permissionGranted = false;
          _permanentlyDenied = false;
          _cameraError =
              'La permission caméra est nécessaire pour scanner un code-barres.';
        });
        return;
      }

      setState(() {
        _permissionGranted = true;
        _permanentlyDenied = false;
      });

      // Wait briefly for the system permission dialog to close and surface to attach.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (!mounted || !widget.isActive) return;

      if (!ctrl.value.isRunning) {
        await ctrl.start();
      }
      _cameraStartedAt = DateTime.now();
      _resetConsensus();
    } on MobileScannerException catch (e) {
      if (!mounted) return;
      final details = e.errorDetails?.message;
      setState(() {
        _cameraError =
            'Erreur caméra (${e.errorCode.name})${details != null && details.isNotEmpty ? ' : $details' : ''}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _cameraError = 'Impossible de démarrer la caméra : $e';
      });
    } finally {
      _startingCamera = false;
    }
  }

  Future<void> _retryCamera() async {
    await _stopCamera();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await _initAndStartCamera();
  }

  Future<void> _lookupBarcode(String barcode) async {
    final clean = barcode.trim();
    if (clean.isEmpty || _isSearching) return;

    _isHandlingBarcode = true;
    await _stopCamera();
    if (!mounted) return;

    setState(() {
      _isSearching = true;
      _error = null;
    });

    try {
      final food =
          await ref.read(foodRepositoryProvider).getFoodByBarcode(clean);
      if (!mounted) return;
      Navigator.of(context).pop<BarcodeScanResult>(
        BarcodeScanResult(food: food, isNewlyCreated: false),
      );
    } on DioException catch (e) {
      if (!mounted) return;
      if (e.response?.statusCode == 404) {
        // Keep _isHandlingBarcode = true and camera stopped while dialog/form run.
        setState(() => _isSearching = false);
        await _handleNotFound(clean);
        return;
      }
      final detail = e.response?.data is Map<String, dynamic>
          ? (e.response?.data['detail'] as String?)
          : null;
      setState(() {
        _isSearching = false;
        _error = detail ?? 'Produit introuvable pour le code $clean';
      });
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      await _resumeScannerAfterCancel();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _error = 'Erreur lors de la recherche du code-barres';
      });
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      await _resumeScannerAfterCancel();
    }
  }

  Future<void> _handleNotFound(String barcode) async {
    // Strictly close the dialog by returning an enum — NEVER push routes inside dialog callbacks.
    final action = await showDialog<UnknownBarcodeAction>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Code-barres non reconnu'),
        content: Text(
          'Le code EAN $barcode est introuvable sur Open Food Facts.\n\nSouhaitez-vous scanner l’étiquette nutritionnelle ou saisir les valeurs manuellement ?',
          style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(UnknownBarcodeAction.cancel),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(UnknownBarcodeAction.manual),
            child: const Text('Entrer manuellement'),
          ),
          ElevatedButton.icon(
            onPressed: () =>
                Navigator.of(dialogContext).pop(UnknownBarcodeAction.scanLabel),
            icon: const Icon(LucideIcons.camera, size: 17),
            label: const Text('Scanner l’étiquette'),
          ),
        ],
      ),
    );

    if (!mounted) return;
    if (action == null || action == UnknownBarcodeAction.cancel) {
      await _resumeScannerAfterCancel();
      return;
    }

    final created = await Navigator.of(context).push<FoodModel>(
      MaterialPageRoute(
        builder: (_) => NutritionLabelScannerScreen(
          barcode: barcode,
          startManualOnly: action == UnknownBarcodeAction.manual,
        ),
      ),
    );

    if (!mounted) return;
    if (created != null) {
      // Pop directly with isNewlyCreated=true so caller chains straight to QuantityBottomSheet.
      Navigator.of(context).pop<BarcodeScanResult>(
        BarcodeScanResult(food: created, isNewlyCreated: true),
      );
      return;
    }

    await _resumeScannerAfterCancel();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scanner un code-barres'),
        actions: [
          if (_useCamera && _permissionGranted && _cameraError == null)
            IconButton(
              tooltip: 'Flash',
              onPressed: () {
                _scannerController?.toggleTorch();
                setState(() => _torchOn = !_torchOn);
              },
              icon: Icon(
                _torchOn ? LucideIcons.flashlightOff : LucideIcons.flashlight,
              ),
            ),
        ],
      ),
      body: _useCamera ? _buildCameraView() : _buildManualView(),
    );
  }

  Widget _buildCameraErrorPanel({
    required String message,
    bool showSettings = false,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 400),
          decoration: AppTheme.matteCardDecoration(),
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(
                LucideIcons.cameraOff,
                color: AppColors.error,
                size: 40,
              ),
              const SizedBox(height: 14),
              const Text(
                'Caméra indisponible',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 18),
              ElevatedButton.icon(
                onPressed: _retryCamera,
                icon: const Icon(LucideIcons.refreshCw, size: 17),
                label: const Text('Réessayer'),
              ),
              if (showSettings) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    await openAppSettings();
                  },
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    side: const BorderSide(color: AppColors.border),
                  ),
                  icon: const Icon(LucideIcons.settings, size: 17),
                  label: const Text('Ouvrir les paramètres'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCameraView() {
    if (_cameraError != null) {
      return _buildCameraErrorPanel(
        message: _cameraError!,
        showSettings: _permanentlyDenied,
      );
    }

    if (!_permissionGranted) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: AppColors.calories),
            SizedBox(height: 14),
            Text(
              'Initialisation de la caméra...',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final winWidth = constraints.maxWidth * 0.85;
        const winHeight = 148.0;
        final centerY = constraints.maxHeight * 0.46;
        final scanWindow = Rect.fromCenter(
          center: Offset(constraints.maxWidth / 2, centerY),
          width: winWidth,
          height: winHeight,
        );

        return Stack(
          children: [
            MobileScanner(
              controller: _scannerController,
              scanWindow: scanWindow,
              errorBuilder: (context, error, _) {
                final details = error.errorDetails?.message;
                final isDenied =
                    error.errorCode == MobileScannerErrorCode.permissionDenied;
                return _buildCameraErrorPanel(
                  message:
                      'Erreur scanner (${error.errorCode.name})${details != null && details.isNotEmpty ? ' : $details' : ''}',
                  showSettings: isDenied || _permanentlyDenied,
                );
              },
              onDetect: _handleBarcodeCapture,
            ),
            Positioned.fromRect(
              rect: scanWindow,
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: AppColors.calories, width: 2.5),
                    color: AppColors.calories.withValues(alpha: 0.05),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 24,
              right: 24,
              top: scanWindow.bottom + 14,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.background.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      'Maintenez le code-barres bien à plat dans le cadre',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 20,
              right: 20,
              bottom: _error != null ? 92 : 28,
              child: Center(
                child: TextButton.icon(
                  onPressed: _isSearching ? null : _openManualBarcodeDialog,
                  style: TextButton.styleFrom(
                    backgroundColor: AppColors.surface.withValues(alpha: 0.88),
                    foregroundColor: AppColors.textPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                      side: const BorderSide(color: AppColors.border),
                    ),
                  ),
                  icon: const Icon(LucideIcons.keyboard, size: 16),
                  label: const Text(
                    'Saisir le code',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
            if (_isSearching)
              Container(
                color: AppColors.background.withValues(alpha: 0.7),
                child: const Center(
                  child: CircularProgressIndicator(color: AppColors.calories),
                ),
              ),
            if (_error != null)
              Positioned(
                left: 20,
                right: 20,
                bottom: 24,
                child: Card(
                  color: AppColors.error.withValues(alpha: 0.92),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildManualView() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(
                    Icons.qr_code_scanner_rounded,
                    color: AppColors.calories,
                    size: 44,
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Saisie manuelle du code EAN',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'La caméra est disponible sur Android/iOS. Sur PC ou Web, saisissez un code EAN (ex. 3017620422003).',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 18),
                  TextField(
                    controller: _manualController,
                    keyboardType: TextInputType.number,
                    style: AppTheme.numericStyle(fontSize: 16),
                    decoration: const InputDecoration(
                      labelText: 'Code-barres EAN',
                      hintText: '3017620422003',
                      prefixIcon: Icon(Icons.qr_code_scanner_rounded),
                    ),
                    onSubmitted: _lookupBarcode,
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: const TextStyle(
                        color: AppColors.error,
                        fontSize: 13,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  ElevatedButton(
                    onPressed: (_isSearching || _isHandlingBarcode)
                        ? null
                        : () => _lookupBarcode(_manualController.text),
                    child: _isSearching
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.background,
                            ),
                          )
                        : const Text('Rechercher'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
