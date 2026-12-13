import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/features/food_logger/data/barcode_scanner_utils.dart';
import 'package:malvifactor/features/food_logger/data/food_repository.dart';
import 'package:malvifactor/features/food_logger/presentation/nutrition_label_scanner_screen.dart';

enum UnknownBarcodeAction { scanLabel, manual, editCode, cancel }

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
    this.returnRawCodeOnly = false,
  });

  final bool isActive;

  /// When true, immediately pops with the raw scanned/entered barcode [String]
  /// instead of querying the food database (used when editing a custom food's barcode).
  final bool returnRawCodeOnly;

  @override
  ConsumerState<BarcodeScannerScreen> createState() =>
      _BarcodeScannerScreenState();
}

class _BarcodeScannerScreenState extends ConsumerState<BarcodeScannerScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  final TextEditingController _manualController = TextEditingController();
  final BarcodeFrameStabilizer _frameStabilizer = BarcodeFrameStabilizer();
  MobileScannerController? _scannerController;

  late final AnimationController _lockAnimController;
  late final Animation<double> _lockCurveAnim;

  bool _isHandlingBarcode = false;
  bool _isSearching = false;
  bool _isLocked = false;
  bool _showSlowLookupPill = false;
  bool _torchOn = false;
  bool _startingCamera = false;
  bool _permissionGranted = false;
  bool _permanentlyDenied = false;
  String? _cameraError;
  String? _error;

  DateTime? _cameraStartedAt;
  Size _cameraViewportSize = Size.zero;
  Rect? _lockedTargetRect;
  Timer? _slowLookupTimer;

  // Quick zoom cycle: 1× (0.0) -> 1.5× (0.25) -> 2× (0.50)
  static const List<({String label, double scale})> _zoomSteps = [
    (label: '1×', scale: 0.0),
    (label: '1.5×', scale: 0.25),
    (label: '2×', scale: 0.50),
  ];
  int _zoomStepIndex = 0;

  // Transient tap-to-focus visual ring
  Offset? _focusRingPosition;
  Timer? _focusRingTimer;

  static const Duration _autofocusWarmup = Duration(milliseconds: 200);
  static const Duration _minLockDisplayDuration = Duration(milliseconds: 350);

  bool get _useCamera => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _lockAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    _lockCurveAnim = CurvedAnimation(
      parent: _lockAnimController,
      curve: Curves.easeOutBack,
    );

    if (_useCamera) {
      _scannerController = MobileScannerController(
        autoStart: false,
        cameraResolution: const Size(1280, 720),
        detectionSpeed: DetectionSpeed.normal,
        detectionTimeoutMs: 200,
        returnImage: false,
        formats: BarcodeScannerUtils.supportedCameraFormats,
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
    if (!oldWidget.isActive && widget.isActive && !_isHandlingBarcode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.isActive && !_isHandlingBarcode) {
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
    _slowLookupTimer?.cancel();
    _focusRingTimer?.cancel();
    _lockAnimController.dispose();
    _manualController.dispose();
    _scannerController?.dispose();
    super.dispose();
  }

  Future<void> _pauseCameraForFreeze() async {
    final ctrl = _scannerController;
    _cameraStartedAt = null;
    _frameStabilizer.reset();
    if (ctrl == null) return;
    try {
      if (ctrl.value.isRunning) {
        await ctrl.pause();
      }
    } catch (_) {
      // Fallback safely if already paused/stopped.
    }
  }

  Future<void> _stopCamera() async {
    final ctrl = _scannerController;
    _cameraStartedAt = null;
    if (ctrl == null) return;
    try {
      if (ctrl.value.isRunning) {
        await ctrl.stop();
      }
    } catch (_) {
      // Ignore teardown errors.
    }
  }

  Future<void> _cycleZoom() async {
    final ctrl = _scannerController;
    if (ctrl == null || !ctrl.value.isRunning || _isHandlingBarcode) return;
    final nextIndex = (_zoomStepIndex + 1) % _zoomSteps.length;
    final step = _zoomSteps[nextIndex];
    HapticFeedback.selectionClick();
    setState(() => _zoomStepIndex = nextIndex);
    try {
      if (step.scale <= 0.0) {
        await ctrl.resetZoomScale();
      } else {
        await ctrl.setZoomScale(step.scale);
      }
    } catch (_) {
      // Ignore on devices without zoom support.
    }
  }

  void _handleTapOnCamera(TapUpDetails details) {
    if (_isHandlingBarcode || !_permissionGranted) return;
    _focusRingTimer?.cancel();
    setState(() => _focusRingPosition = details.localPosition);
    _focusRingTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) {
        setState(() => _focusRingPosition = null);
      }
    });
  }

  void _handleBarcodeCapture(BarcodeCapture capture) {
    if (_isHandlingBarcode || _isSearching || _cameraStartedAt == null) return;

    final now = DateTime.now();
    if (now.difference(_cameraStartedAt!) < _autofocusWarmup) {
      return;
    }

    final best = _frameStabilizer.processFrame(capture.barcodes);
    if (best == null) return;

    final code = best.rawValue?.trim() ?? '';
    if (code.isEmpty) return;

    _isHandlingBarcode = true;
    HapticFeedback.mediumImpact();

    // Freeze live preview immediately on the last frame (zero black flash).
    unawaited(_pauseCameraForFreeze());

    final captureSize = capture.size.width > 0 && capture.size.height > 0
        ? capture.size
        : (_scannerController?.value.size ?? Size.zero);

    final targetRect = _cameraViewportSize.width > 0 &&
            _cameraViewportSize.height > 0
        ? BarcodeScannerUtils.projectBarcodeCornersToWidgetRect(
            corners: best.corners,
            imageSize: captureSize,
            widgetSize: _cameraViewportSize,
          )
        : null;

    setState(() {
      _isLocked = true;
      _lockedTargetRect = targetRect;
      _error = null;
      _focusRingPosition = null;
    });

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      _lockAnimController.value = 1.0;
    } else {
      _lockAnimController.forward(from: 0.0);
    }

    unawaited(_lookupBarcode(code, withLockShowcase: true));
  }

  Future<void> _resumeScannerAfterCancel() async {
    _slowLookupTimer?.cancel();
    _frameStabilizer.reset();
    if (!mounted) return;
    _lockAnimController.stop();
    _lockAnimController.value = 0.0;
    setState(() {
      _isHandlingBarcode = false;
      _isSearching = false;
      _isLocked = false;
      _lockedTargetRect = null;
      _showSlowLookupPill = false;
    });
    if (_useCamera && widget.isActive) {
      await Future<void>.delayed(const Duration(milliseconds: 180));
      if (mounted && widget.isActive && !_isHandlingBarcode) {
        await _initAndStartCamera();
      }
    }
  }

  Future<String?> _showManualBarcodeEntryDialog({String? initialCode}) async {
    final prefill = initialCode?.trim() ?? '';
    final ctrl = TextEditingController(text: prefill)
      ..selection = TextSelection.collapsed(offset: prefill.length);
    final isCorrection = prefill.isNotEmpty;

    final entered = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(isCorrection ? 'Corriger le code-barres' : 'Saisir un code'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isCorrection) ...[
              const Text(
                'Ajoutez ou corrigez les chiffres manquants puis relancez la recherche.',
                style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: AppTheme.numericStyle(fontSize: 16),
              decoration: const InputDecoration(
                labelText: 'Code EAN-8 / EAN-13 / UPC',
                hintText: '3017620422003',
              ),
              onSubmitted: (value) => Navigator.of(ctx).pop(value.trim()),
            ),
          ],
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
    return entered;
  }

  Future<void> _openManualBarcodeDialog() async {
    if (_isHandlingBarcode || _isSearching) return;
    _isHandlingBarcode = true;
    await _pauseCameraForFreeze();
    if (!mounted) return;

    final entered = await _showManualBarcodeEntryDialog();

    if (!mounted) return;
    if (entered != null && entered.isNotEmpty) {
      await _lookupBarcode(entered, withLockShowcase: false);
    } else {
      await _resumeScannerAfterCancel();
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

      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (!mounted || !widget.isActive || _isHandlingBarcode) return;

      if (!ctrl.value.isRunning) {
        await ctrl.start();
      }
      if (!mounted) return;

      // Re-apply selected zoom level cleanly after camera start.
      final activeZoom = _zoomSteps[_zoomStepIndex].scale;
      if (activeZoom > 0.0) {
        unawaited(ctrl.setZoomScale(activeZoom).catchError((_) {}));
      }
      _frameStabilizer.reset();
      _cameraStartedAt = DateTime.now();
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

  Future<void> _lookupBarcode(
    String barcode, {
    required bool withLockShowcase,
  }) async {
    final clean = barcode.trim();
    if (clean.isEmpty || _isSearching) return;

    _isHandlingBarcode = true;
    if (!withLockShowcase) {
      await _pauseCameraForFreeze();
    }
    if (!mounted) return;

    if (widget.returnRawCodeOnly) {
      if (withLockShowcase && !MediaQuery.disableAnimationsOf(context)) {
        await Future<void>.delayed(const Duration(milliseconds: 260));
      }
      if (!mounted) return;
      Navigator.of(context).pop<String>(clean);
      return;
    }

    _slowLookupTimer?.cancel();
    setState(() {
      _isSearching = true;
      _error = null;
      _showSlowLookupPill = !withLockShowcase;
    });

    if (withLockShowcase) {
      _slowLookupTimer = Timer(_minLockDisplayDuration, () {
        if (mounted && _isSearching) {
          setState(() => _showSlowLookupPill = true);
        }
      });
    }

    FoodModel? foundFood;
    Object? lookupError;

    final lookupFuture = ref
        .read(foodRepositoryProvider)
        .getFoodByBarcode(clean)
        .then<void>((food) {
          foundFood = food;
        })
        .catchError((Object err) {
          lookupError = err;
        });

    if (withLockShowcase) {
      await Future.wait<void>([
        lookupFuture,
        Future<void>.delayed(_minLockDisplayDuration),
      ]);
    } else {
      await lookupFuture;
    }

    _slowLookupTimer?.cancel();
    if (!mounted) return;

    if (foundFood != null) {
      Navigator.of(context).pop<BarcodeScanResult>(
        BarcodeScanResult(food: foundFood!, isNewlyCreated: false),
      );
      return;
    }

    final err = lookupError;
    if (err is DioException && err.response?.statusCode == 404) {
      setState(() {
        _isSearching = false;
        _showSlowLookupPill = false;
      });
      await _handleNotFound(clean);
      return;
    }

    String errorMessage = 'Erreur lors de la recherche du code-barres';
    if (err is DioException) {
      final data = err.response?.data;
      final detail = data is Map<String, dynamic>
          ? (data['detail'] as String?)
          : null;
      errorMessage = detail ?? 'Produit introuvable pour le code $clean';
    }

    setState(() {
      _isSearching = false;
      _showSlowLookupPill = false;
      _error = errorMessage;
    });
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    await _resumeScannerAfterCancel();
  }

  Future<void> _handleNotFound(String barcode) async {
    // Strictly close the dialog by returning an enum — NEVER push routes inside dialog callbacks.
    final action = await showDialog<UnknownBarcodeAction>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Code-barres non reconnu'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Code lu',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.textMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          barcode,
                          style: AppTheme.numericStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(dialogContext)
                        .pop(UnknownBarcodeAction.editCode),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: AppColors.calories,
                      side: BorderSide(
                        color: AppColors.calories.withValues(alpha: 0.55),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(LucideIcons.pencil, size: 13),
                    label: const Text(
                      'Corriger le code',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Ce produit est introuvable sur Open Food Facts.\n\nVous pouvez corriger le code ci-dessus s’il manque des chiffres, scanner l’étiquette nutritionnelle ou saisir les valeurs manuellement.',
              style: TextStyle(
                fontSize: 13,
                color: AppColors.textSecondary,
                height: 1.35,
              ),
            ),
          ],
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

    if (action == UnknownBarcodeAction.editCode) {
      final edited = await _showManualBarcodeEntryDialog(initialCode: barcode);
      if (!mounted) return;
      if (edited != null && edited.isNotEmpty) {
        await _lookupBarcode(edited, withLockShowcase: false);
      } else {
        await _resumeScannerAfterCancel();
      }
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
    final cameraControlsActive =
        _useCamera && _permissionGranted && _cameraError == null;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.returnRawCodeOnly
              ? 'Scanner le code-barres'
              : 'Scanner un code-barres',
        ),
        actions: [
          if (cameraControlsActive) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: InkWell(
                onTap: _cycleZoom,
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _zoomStepIndex > 0
                        ? AppColors.calories.withValues(alpha: 0.18)
                        : AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: _zoomStepIndex > 0
                          ? AppColors.calories
                          : AppColors.border,
                    ),
                  ),
                  child: Text(
                    _zoomSteps[_zoomStepIndex].label,
                    style: AppTheme.numericStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: _zoomStepIndex > 0
                          ? AppColors.calories
                          : AppColors.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Flash',
              onPressed: () {
                _scannerController?.toggleTorch();
                setState(() => _torchOn = !_torchOn);
              },
              icon: Icon(
                _torchOn ? LucideIcons.flashlightOff : LucideIcons.flashlight,
                color: _torchOn ? AppColors.fat : null,
              ),
            ),
          ],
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

    final bottomSafe = MediaQuery.viewPaddingOf(context).bottom;
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.biggest;
        _cameraViewportSize = viewport;

        final idleRect = BarcodeScannerUtils.defaultIdleReticleRect(viewport);
        final targetRect =
            _lockedTargetRect ?? BarcodeScannerUtils.fallbackLockedRect(viewport);

        final slowPillTop = math.min(
          targetRect.bottom + 14.0,
          viewport.height - 96.0,
        );

        return Stack(
          fit: StackFit.expand,
          children: [
            // Full-screen scanning (NO scanWindow) so giant Lidl & vertical barcodes are never clipped.
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTapUp: _handleTapOnCamera,
              child: MobileScanner(
                controller: _scannerController,
                fit: BoxFit.cover,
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
            ),

            // Animated 4-corner MacroFactor-style lock overlay (purely visual, non-blocking).
            IgnorePointer(
              child: AnimatedBuilder(
                animation: _lockAnimController,
                builder: (context, _) {
                  final rawT = _isLocked ? _lockAnimController.value : 0.0;
                  final curvedT = _isLocked ? _lockCurveAnim.value : 0.0;
                  return CustomPaint(
                    size: viewport,
                    painter: _BarcodeLockOverlayPainter(
                      idleRect: idleRect,
                      targetRect: targetRect,
                      curvedProgress: curvedT,
                      linearProgress: rawT,
                    ),
                  );
                },
              ),
            ),

            // Subtle tap-to-focus visual ring.
            if (_focusRingPosition != null)
              Positioned(
                left: _focusRingPosition!.dx - 28,
                top: _focusRingPosition!.dy - 28,
                child: IgnorePointer(
                  child: TweenAnimationBuilder<double>(
                    key: ValueKey<Offset>(_focusRingPosition!),
                    tween: Tween<double>(begin: 1.25, end: 0.92),
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    builder: (_, scale, child) => Transform.scale(
                      scale: scale,
                      child: child,
                    ),
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: AppColors.calories.withValues(alpha: 0.85),
                          width: 1.8,
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            // Subtle guidance pill while searching (hidden once locked).
            if (!_isLocked)
              Positioned(
                left: 24,
                right: 24,
                top: idleRect.bottom + 14,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.background.withValues(alpha: 0.68),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        'Placez un code-barres n’importe où dans l’image',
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

            // Discreet slow-lookup pill directly below the locked barcode frame (> 350 ms).
            if (_showSlowLookupPill)
              Positioned(
                left: 20,
                right: 20,
                top: slowPillTop,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surface.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: AppColors.calories.withValues(alpha: 0.45),
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.calories,
                            ),
                          ),
                          SizedBox(width: 9),
                          Text(
                            'Recherche du produit...',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // Discreet bottom manual entry button.
            Positioned(
              left: 20,
              right: 20,
              bottom: bottomSafe + (_error != null ? 88 : 20),
              child: Center(
                child: TextButton.icon(
                  onPressed: (_isSearching || _isHandlingBarcode)
                      ? null
                      : _openManualBarcodeDialog,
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
                    'Saisir un code',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),

            if (_error != null)
              Positioned(
                left: 20,
                right: 20,
                bottom: bottomSafe + 16,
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
                    'La caméra est disponible sur Android/iOS. Sur PC ou Web, saisissez un code EAN-8 ou EAN-13 (ex. 3017620422003).',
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
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: AppTheme.numericStyle(fontSize: 16),
                    decoration: const InputDecoration(
                      labelText: 'Code-barres EAN',
                      hintText: '3017620422003',
                      prefixIcon: Icon(Icons.qr_code_scanner_rounded),
                    ),
                    onSubmitted: (val) =>
                        _lookupBarcode(val, withLockShowcase: false),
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
                        : () => _lookupBarcode(
                              _manualController.text,
                              withLockShowcase: false,
                            ),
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

class _BarcodeLockOverlayPainter extends CustomPainter {
  const _BarcodeLockOverlayPainter({
    required this.idleRect,
    required this.targetRect,
    required this.curvedProgress,
    required this.linearProgress,
  });

  final Rect idleRect;
  final Rect targetRect;
  final double curvedProgress;
  final double linearProgress;

  // Global MalviFactor gauge colors:
  // Top-Left: Calories (#38BDF8), Top-Right: Protein (#FB923C),
  // Bottom-Right: Fat (#FACC15), Bottom-Left: Carbs (#4ADE80).
  static const Color _tlColor = AppColors.calories;
  static const Color _trColor = AppColors.protein;
  static const Color _brColor = AppColors.fat;
  static const Color _blColor = AppColors.carbs;

  @override
  void paint(Canvas canvas, Size size) {
    final tClamped = linearProgress.clamp(0.0, 1.0);
    final rawRect = Rect.lerp(idleRect, targetRect, curvedProgress) ?? idleRect;
    final rect = Rect.fromLTRB(
      rawRect.left.clamp(6.0, math.max(6.0, size.width - 26.0)),
      rawRect.top.clamp(6.0, math.max(6.0, size.height - 26.0)),
      rawRect.right.clamp(26.0, size.width - 6.0),
      rawRect.bottom.clamp(26.0, size.height - 6.0),
    );

    final cornerRadius = math.min(14.0, math.min(rect.width, rect.height) * 0.25);

    // 1. Cutout dark veil outside the reticle (0.20 idle -> 0.55 locked).
    final maskOpacity = lerpDouble(0.20, 0.55, tClamped)!;
    final fullScreen = Path()..addRect(Offset.zero & size);
    final hole = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(cornerRadius)));
    final maskPath = Path.combine(PathOperation.difference, fullScreen, hole);
    canvas.drawPath(
      maskPath,
      Paint()..color = Colors.black.withValues(alpha: maskOpacity),
    );

    // 2. Four rounded L-brackets in the 4 gauge colors.
    final strokeWidth = lerpDouble(3.5, 4.5, tClamped)!;
    final armLen = math.min(
      28.0,
      math.min(rect.width, rect.height) * 0.36,
    );
    final r = math.min(cornerRadius, armLen * 0.55);

    void drawBracket(Path path, Color color) {
      if (tClamped > 0.05) {
        final glowPaint = Paint()
          ..color = color.withValues(alpha: 0.48 * tClamped)
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth + 3.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 6.0 * tClamped);
        canvas.drawPath(path, glowPaint);
      }
      final paint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(path, paint);
    }

    // Top-Left (#38BDF8)
    final tl = Path()
      ..moveTo(rect.left, rect.top + armLen)
      ..lineTo(rect.left, rect.top + r)
      ..quadraticBezierTo(rect.left, rect.top, rect.left + r, rect.top)
      ..lineTo(rect.left + armLen, rect.top);
    drawBracket(tl, _tlColor);

    // Top-Right (#FB923C)
    final tr = Path()
      ..moveTo(rect.right - armLen, rect.top)
      ..lineTo(rect.right - r, rect.top)
      ..quadraticBezierTo(rect.right, rect.top, rect.right, rect.top + r)
      ..lineTo(rect.right, rect.top + armLen);
    drawBracket(tr, _trColor);

    // Bottom-Right (#FACC15)
    final br = Path()
      ..moveTo(rect.right, rect.bottom - armLen)
      ..lineTo(rect.right, rect.bottom - r)
      ..quadraticBezierTo(
          rect.right, rect.bottom, rect.right - r, rect.bottom)
      ..lineTo(rect.right - armLen, rect.bottom);
    drawBracket(br, _brColor);

    // Bottom-Left (#4ADE80)
    final bl = Path()
      ..moveTo(rect.left + armLen, rect.bottom)
      ..lineTo(rect.left + r, rect.bottom)
      ..quadraticBezierTo(rect.left, rect.bottom, rect.left, rect.bottom - r)
      ..lineTo(rect.left, rect.bottom - armLen);
    drawBracket(bl, _blColor);
  }

  @override
  bool shouldRepaint(covariant _BarcodeLockOverlayPainter oldDelegate) {
    return oldDelegate.idleRect != idleRect ||
        oldDelegate.targetRect != targetRect ||
        oldDelegate.curvedProgress != curvedProgress ||
        oldDelegate.linearProgress != linearProgress;
  }
}
