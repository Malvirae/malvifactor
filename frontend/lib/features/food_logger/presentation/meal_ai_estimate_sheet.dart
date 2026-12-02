import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/ai/data/ai_repository.dart';
import 'package:malvifactor/features/dashboard/providers/dashboard_provider.dart';
import 'package:malvifactor/features/food_logger/data/food_repository.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/household_share_pill.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';

/// Merge newly dictated words onto existing text with a single separating space
/// so previously typed or dictated content is never overwritten.
String mergeDictatedText(String existingPrefix, String recognizedWords) {
  final spoken = recognizedWords.trim();
  if (spoken.isEmpty) return existingPrefix;
  final prefix = existingPrefix.trimRight();
  if (prefix.isEmpty) return spoken;
  return '$prefix $spoken';
}

const Color kAiAccentIndigo = Color(0xFF818CF8);
const Color kAiAccentCyan = Color(0xFF38BDF8);

const LinearGradient kAiPrimaryGradient = LinearGradient(
  colors: [kAiAccentIndigo, kAiAccentCyan],
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
);

class MealAiConfirmedItem {
  const MealAiConfirmedItem({
    required this.name,
    required this.quantityG,
    required this.kcal,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    this.logImmediately = false,
    this.shareWithHousehold = false,
    this.loggedTime,
  });

  final String name;
  final double quantityG;
  final double kcal;
  final double proteinG;
  final double fatG;
  final double carbsG;

  /// True for 1-tap `Logger ce plat` from Menu Scanner (logs straight to journal).
  final bool logImmediately;

  /// True when the user explicitly toggled `👥 Foyer` for this single add.
  final bool shareWithHousehold;

  /// Optional time override selected inside the AI confirmation step.
  final TimeOfDay? loggedTime;
}

Future<MealAiConfirmedItem?> openMealAiEstimateSheet(
  BuildContext context, {
  DateTime? targetDate,
  TimeOfDay? initialTime,
}) {
  return showModalBottomSheet<MealAiConfirmedItem>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => MealAiEstimateSheet(
      targetDate: targetDate,
      initialTime: initialTime,
    ),
  );
}

class MealAiEstimateSheet extends ConsumerStatefulWidget {
  const MealAiEstimateSheet({
    super.key,
    this.targetDate,
    this.initialTime,
  });

  final DateTime? targetDate;
  final TimeOfDay? initialTime;

  @override
  ConsumerState<MealAiEstimateSheet> createState() =>
      _MealAiEstimateSheetState();
}

class _MealAiEstimateSheetState extends ConsumerState<MealAiEstimateSheet>
    with SingleTickerProviderStateMixin {
  static const List<double> _multipliers = [0.5, 0.75, 1.0, 1.25, 1.5];

  final TextEditingController _descriptionCtrl = TextEditingController();
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _weightCtrl = TextEditingController();
  final TextEditingController _kcalCtrl = TextEditingController();
  final TextEditingController _proteinCtrl = TextEditingController();
  final TextEditingController _fatCtrl = TextEditingController();
  final TextEditingController _carbsCtrl = TextEditingController();

  final FocusNode _weightFocusNode = FocusNode();
  final FocusNode _kcalFocusNode = FocusNode();
  final FocusNode _proteinFocusNode = FocusNode();
  final FocusNode _fatFocusNode = FocusNode();
  final FocusNode _carbsFocusNode = FocusNode();

  final SpeechToText _speech = SpeechToText();
  late final AnimationController _micPulseController;
  bool _speechInitialized = false;
  bool _isListening = false;
  String _speechPrefixText = '';
  String? _preferredLocaleId;

  Uint8List? _imageBytes;
  String _imageFilename = 'meal.jpg';
  CancelToken? _cancelToken;
  bool _isEstimating = false;
  String? _errorMessage;

  // Mode: 0 = Estimer un plat, 1 = Scanner un menu 🍽️
  int _modeIndex = 0;

  // Step 1 = input, Step 2 = review & edit (Estimer un plat)
  int _step = 1;
  MealAiEstimateModel? _baseEstimate;

  // Menu Scanner state
  final TextEditingController _menuNoteCtrl = TextEditingController();
  Uint8List? _menuImageBytes;
  String _menuImageFilename = 'menu.jpg';
  CancelToken? _menuCancelToken;
  bool _isScanningMenu = false;
  String? _menuErrorMessage;
  MenuScanResponseModel? _menuResult;

  // Reference values for proportional weight scaling
  double _refWeightG = 100.0;
  double _refKcal = 0.0;
  double _refProteinG = 0.0;
  double _refFatG = 0.0;
  double _refCarbsG = 0.0;

  bool _linkMacrosToWeight = true;
  double? _activeMultiplier = 1.0;
  double _breakdownScale = 1.0;
  bool _isProgrammaticUpdate = false;
  bool _shareWithHousehold = false;
  late TimeOfDay _selectedTime;

  void _attachSelectAllOnFocus(
    FocusNode node,
    TextEditingController controller,
  ) {
    node.addListener(() {
      if (node.hasFocus && controller.text.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (node.hasFocus && controller.text.isNotEmpty) {
            controller.selection = TextSelection(
              baseOffset: 0,
              extentOffset: controller.text.length,
            );
          }
        });
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _selectedTime = widget.initialTime ?? TimeOfDay.now();
    _micPulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _descriptionCtrl.addListener(_onInputChanged);
    _attachSelectAllOnFocus(_weightFocusNode, _weightCtrl);
    _attachSelectAllOnFocus(_kcalFocusNode, _kcalCtrl);
    _attachSelectAllOnFocus(_proteinFocusNode, _proteinCtrl);
    _attachSelectAllOnFocus(_fatFocusNode, _fatCtrl);
    _attachSelectAllOnFocus(_carbsFocusNode, _carbsCtrl);
  }

  @override
  void dispose() {
    _cancelToken?.cancel('dispose');
    _menuCancelToken?.cancel('dispose');
    if (_isListening || _speech.isListening) {
      try {
        unawaited(_speech.cancel());
      } catch (_) {
        // Ignore platform teardown issues.
      }
    }
    _micPulseController.dispose();
    _descriptionCtrl.removeListener(_onInputChanged);
    _descriptionCtrl.dispose();
    _menuNoteCtrl.dispose();
    _nameCtrl.dispose();
    _weightCtrl.dispose();
    _kcalCtrl.dispose();
    _proteinCtrl.dispose();
    _fatCtrl.dispose();
    _carbsCtrl.dispose();
    _weightFocusNode.dispose();
    _kcalFocusNode.dispose();
    _proteinFocusNode.dispose();
    _fatFocusNode.dispose();
    _carbsFocusNode.dispose();
    super.dispose();
  }

  void _onInputChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  bool get _canSubmitEstimate =>
      !_isEstimating &&
      (_descriptionCtrl.text.trim().isNotEmpty || _imageBytes != null);

  double? _parseNum(String raw) {
    final cleaned = raw.trim().replaceAll(',', '.');
    if (cleaned.isEmpty) return null;
    return double.tryParse(cleaned);
  }

  String _fmtNumber(double value, {int decimals = 1}) {
    final rounded = double.parse(value.toStringAsFixed(decimals));
    if ((rounded - rounded.roundToDouble()).abs() < 0.05) {
      return rounded.round().toString();
    }
    return rounded.toStringAsFixed(decimals).replaceAll('.', ',');
  }

  String _fmtMultiplier(double mult) {
    if (mult == 1.0) return '1×';
    final str = mult.toString().replaceAll('.', ',');
    return '$str×';
  }

  Future<void> _pickImage(ImageSource source) async {
    if (_isEstimating) return;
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
      setState(() {
        _imageBytes = bytes;
        _imageFilename = picked.name.isNotEmpty ? picked.name : 'meal.jpg';
        _errorMessage = null;
      });
    } catch (e) {
      if (!mounted) return;
      _showError('Impossible de charger la photo : $e');
    }
  }

  void _removeImage() {
    if (_isEstimating) return;
    setState(() {
      _imageBytes = null;
      _errorMessage = null;
    });
  }

  void _cancelEstimate() {
    _cancelToken?.cancel('cancelled_by_user');
    _cancelToken = null;
    if (mounted) {
      setState(() {
        _isEstimating = false;
      });
    }
  }

  void _showError(String message) {
    setState(() {
      _errorMessage = message;
    });
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppColors.error,
      ),
    );
  }

  String _mapDioError(DioException e) {
    final status = e.response?.statusCode;
    final data = e.response?.data;

    String? detailMessage;
    String? detailCode;
    if (data is Map<String, dynamic>) {
      final detail = data['detail'];
      if (detail is String && detail.trim().isNotEmpty) {
        detailMessage = detail.trim();
      } else if (detail is Map<String, dynamic>) {
        detailCode = detail['code']?.toString();
        final msg = detail['message']?.toString();
        if (msg != null && msg.trim().isNotEmpty) {
          detailMessage = msg.trim();
        }
      }
    }

    if (status == 429) {
      return detailMessage ??
          'Quota IA journalier atteint. Remise à zéro à minuit.';
    }
    if (status == 503 ||
        detailCode == 'ai_disabled' ||
        detailCode == 'ai_not_configured') {
      return detailMessage ??
          'L’estimation IA est momentanément indisponible.';
    }
    if (e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return 'Serveur inaccessible ou délai dépassé. Vérifiez votre connexion internet et réessayez.';
    }
    if (status == 400 || status == 413) {
      return detailMessage ?? 'Données invalides pour l’estimation IA.';
    }
    if (status == 502) {
      return detailMessage ??
          'L’assistant IA n’a pas pu interpréter ce repas. Précisez votre description et réessayez.';
    }
    return detailMessage ?? 'Erreur lors de l’estimation IA.';
  }

  void _showInfoSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<String?> _resolveFrenchLocaleId() async {
    try {
      final locales = await _speech.locales();
      for (final loc in locales) {
        final norm = loc.localeId.replaceAll('-', '_').toLowerCase();
        if (norm == 'fr_fr') return loc.localeId;
      }
      for (final loc in locales) {
        final norm = loc.localeId.replaceAll('-', '_').toLowerCase();
        if (norm == 'fr' || norm.startsWith('fr_')) return loc.localeId;
      }
      final sys = await _speech.systemLocale();
      return sys?.localeId;
    } catch (_) {
      return null;
    }
  }

  void _finishListeningUi() {
    _micPulseController.stop();
    _micPulseController.value = 0.0;
    if (mounted && _isListening) {
      setState(() => _isListening = false);
    }
  }

  void _onSpeechStatus(String status) {
    if (status == 'done' || status == 'notListening') {
      _finishListeningUi();
    }
  }

  void _onSpeechError(SpeechRecognitionError error) {
    _finishListeningUi();
    if (!mounted) return;
    final msg = error.errorMsg.toLowerCase();
    if (msg.contains('permission') ||
        msg.contains('not-allowed') ||
        msg.contains('service-not-allowed')) {
      _showInfoSnackBar(
        'Permission micro refusée. Autorisez le microphone pour utiliser la dictée vocale.',
      );
    } else if (msg.contains('no_match') ||
        msg.contains('no-speech') ||
        msg.contains('speech_timeout')) {
      // Quiet timeout: stop cleanly without alarming error banner.
    } else if (error.permanent) {
      _showInfoSnackBar(
        'Dictée vocale indisponible sur cet appareil pour le moment.',
      );
    }
  }

  void _onSpeechResult(SpeechRecognitionResult result) {
    if (!mounted) return;
    final merged = mergeDictatedText(_speechPrefixText, result.recognizedWords);
    _descriptionCtrl.value = TextEditingValue(
      text: merged,
      selection: TextSelection.collapsed(offset: merged.length),
    );
    if (result.finalResult) {
      _finishListeningUi();
    }
  }

  Future<void> _stopListening() async {
    _finishListeningUi();
    try {
      if (_speech.isListening) {
        await _speech.stop();
      }
    } catch (_) {
      // Ignore stop issues on unsupported platforms.
    }
  }

  Future<void> _toggleVoiceDictation() async {
    if (_isEstimating) return;
    if (_isListening) {
      HapticFeedback.selectionClick();
      await _stopListening();
      return;
    }

    try {
      if (!_speechInitialized) {
        final available = await _speech.initialize(
          onStatus: _onSpeechStatus,
          onError: _onSpeechError,
        );
        if (!mounted) return;
        if (!available) {
          _showInfoSnackBar(
            'Dictée vocale indisponible ou permission micro refusée.',
          );
          return;
        }
        _speechInitialized = true;
        _preferredLocaleId = await _resolveFrenchLocaleId();
      }

      if (!mounted) return;
      _speechPrefixText = _descriptionCtrl.text;
      HapticFeedback.lightImpact();
      setState(() {
        _isListening = true;
        _errorMessage = null;
      });
      _micPulseController.repeat(reverse: true);

      await _speech.listen(
        onResult: _onSpeechResult,
        listenOptions: SpeechListenOptions(
          listenMode: ListenMode.dictation,
          partialResults: true,
          cancelOnError: true,
          localeId: _preferredLocaleId,
          listenFor: const Duration(seconds: 60),
          pauseFor: const Duration(seconds: 4),
        ),
      );
    } catch (_) {
      _finishListeningUi();
      _showInfoSnackBar(
        'Dictée vocale indisponible sur cet appareil ou navigateur.',
      );
    }
  }

  Future<void> _runEstimation() async {
    if (_isListening) {
      await _stopListening();
      if (!mounted) return;
    }
    if (!_canSubmitEstimate) return;
    FocusScope.of(context).unfocus();
    final cancelToken = CancelToken();
    _cancelToken = cancelToken;

    setState(() {
      _isEstimating = true;
      _errorMessage = null;
    });

    try {
      final estimate =
          await ref.read(foodRepositoryProvider).estimateMealWithAi(
                description: _descriptionCtrl.text.trim().isNotEmpty
                    ? _descriptionCtrl.text.trim()
                    : null,
                imageBytes: _imageBytes,
                filename: _imageFilename,
                cancelToken: cancelToken,
              );
      if (!mounted || cancelToken.isCancelled) return;
      _applyBaseEstimate(estimate);
      setState(() {
        _isEstimating = false;
        _cancelToken = null;
        _step = 2;
      });
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || !mounted) return;
      setState(() {
        _isEstimating = false;
        _cancelToken = null;
      });
      _showError(_mapDioError(e));
    } catch (e) {
      if (cancelToken.isCancelled || !mounted) return;
      setState(() {
        _isEstimating = false;
        _cancelToken = null;
      });
      _showError('Erreur inattendue : $e');
    }
  }

  void _applyBaseEstimate(MealAiEstimateModel estimate) {
    _baseEstimate = estimate;
    final safeW =
        estimate.estimatedWeightG > 0 ? estimate.estimatedWeightG : 100.0;
    _refWeightG = safeW;
    _refKcal = estimate.kcal;
    _refProteinG = estimate.proteinG;
    _refFatG = estimate.fatG;
    _refCarbsG = estimate.carbsG;
    _activeMultiplier = 1.0;
    _breakdownScale = 1.0;

    _isProgrammaticUpdate = true;
    _nameCtrl.text = estimate.name;
    _weightCtrl.text = _fmtNumber(safeW, decimals: 0);
    _kcalCtrl.text = _fmtNumber(estimate.kcal, decimals: 0);
    _proteinCtrl.text = _fmtNumber(estimate.proteinG, decimals: 1);
    _fatCtrl.text = _fmtNumber(estimate.fatG, decimals: 1);
    _carbsCtrl.text = _fmtNumber(estimate.carbsG, decimals: 1);
    _isProgrammaticUpdate = false;
  }

  void _applyMultiplier(double multiplier) {
    final base = _baseEstimate;
    if (base == null) return;
    HapticFeedback.selectionClick();
    final safeBaseW = base.estimatedWeightG > 0 ? base.estimatedWeightG : 100.0;
    final scaledW = safeBaseW * multiplier;
    final scaledKcal = base.kcal * multiplier;
    final scaledP = base.proteinG * multiplier;
    final scaledF = base.fatG * multiplier;
    final scaledC = base.carbsG * multiplier;

    // Reset proportional reference back to base estimate so subsequent weight edits scale cleanly
    _refWeightG = safeBaseW;
    _refKcal = base.kcal;
    _refProteinG = base.proteinG;
    _refFatG = base.fatG;
    _refCarbsG = base.carbsG;

    _isProgrammaticUpdate = true;
    _weightCtrl.text = _fmtNumber(scaledW, decimals: 0);
    _kcalCtrl.text = _fmtNumber(scaledKcal, decimals: 0);
    _proteinCtrl.text = _fmtNumber(scaledP, decimals: 1);
    _fatCtrl.text = _fmtNumber(scaledF, decimals: 1);
    _carbsCtrl.text = _fmtNumber(scaledC, decimals: 1);
    _isProgrammaticUpdate = false;

    setState(() {
      _activeMultiplier = multiplier;
      _breakdownScale = multiplier;
    });
  }

  void _onWeightChanged(String raw) {
    if (_isProgrammaticUpdate) return;
    final newW = _parseNum(raw);
    if (newW == null || newW <= 0) {
      setState(() => _activeMultiplier = null);
      return;
    }

    final baseW = (_baseEstimate?.estimatedWeightG ?? _refWeightG);
    final safeBaseW = baseW > 0 ? baseW : 100.0;
    final ratioToBase = newW / safeBaseW;

    double? matchedMult;
    for (final m in _multipliers) {
      if ((ratioToBase - m).abs() <= 0.02) {
        matchedMult = m;
        break;
      }
    }

    if (_linkMacrosToWeight && _refWeightG > 0) {
      final ratio = newW / _refWeightG;
      _isProgrammaticUpdate = true;
      _kcalCtrl.text = _fmtNumber(_refKcal * ratio, decimals: 0);
      _proteinCtrl.text = _fmtNumber(_refProteinG * ratio, decimals: 1);
      _fatCtrl.text = _fmtNumber(_refFatG * ratio, decimals: 1);
      _carbsCtrl.text = _fmtNumber(_refCarbsG * ratio, decimals: 1);
      _isProgrammaticUpdate = false;
    }

    setState(() {
      _activeMultiplier = matchedMult;
      _breakdownScale = _linkMacrosToWeight ? ratioToBase : _breakdownScale;
    });
  }

  void _onManualMacroEdited() {
    if (_isProgrammaticUpdate) return;
    final curW = _parseNum(_weightCtrl.text);
    final curKcal = _parseNum(_kcalCtrl.text);
    final curP = _parseNum(_proteinCtrl.text);
    final curF = _parseNum(_fatCtrl.text);
    final curC = _parseNum(_carbsCtrl.text);

    if (curW != null && curW > 0) {
      _refWeightG = curW;
      if (curKcal != null && curKcal >= 0) _refKcal = curKcal;
      if (curP != null && curP >= 0) _refProteinG = curP;
      if (curF != null && curF >= 0) _refFatG = curF;
      if (curC != null && curC >= 0) _refCarbsG = curC;
    }
    if (_activeMultiplier != null) {
      setState(() => _activeMultiplier = null);
    }
  }

  void _confirmAndAddToBasket() {
    final name = _nameCtrl.text.trim();
    final kcal = _parseNum(_kcalCtrl.text);
    final weight = _parseNum(_weightCtrl.text);
    final protein = _parseNum(_proteinCtrl.text) ?? 0.0;
    final fat = _parseNum(_fatCtrl.text) ?? 0.0;
    final carbs = _parseNum(_carbsCtrl.text) ?? 0.0;

    if (name.isEmpty) {
      _showError('Veuillez renseigner un nom pour cet aliment ou repas.');
      return;
    }
    if (kcal == null || kcal < 0) {
      _showError('Veuillez renseigner un nombre de calories valide.');
      return;
    }

    final share = _shareWithHousehold;
    setState(() => _shareWithHousehold = false);
    HapticFeedback.lightImpact();
    Navigator.of(context).pop(
      MealAiConfirmedItem(
        name: name,
        quantityG: (weight != null && weight > 0) ? weight : 100.0,
        kcal: kcal,
        proteinG: protein < 0 ? 0.0 : protein,
        fatG: fat < 0 ? 0.0 : fat,
        carbsG: carbs < 0 ? 0.0 : carbs,
        shareWithHousehold: share,
        loggedTime: _selectedTime,
      ),
    );
  }

  Future<void> _pickMenuImage(ImageSource source) async {
    if (_isScanningMenu) return;
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: source,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 82,
      );
      if (picked == null || !mounted) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        _menuImageBytes = bytes;
        _menuImageFilename = picked.name.isNotEmpty ? picked.name : 'menu.jpg';
        _menuErrorMessage = null;
        _menuResult = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _menuErrorMessage = 'Impossible de charger la photo : $e');
    }
  }

  Future<void> _runMenuScan() async {
    final bytes = _menuImageBytes;
    if (_isScanningMenu || bytes == null) return;
    FocusScope.of(context).unfocus();
    final cancelToken = CancelToken();
    _menuCancelToken = cancelToken;

    setState(() {
      _isScanningMenu = true;
      _menuErrorMessage = null;
    });

    try {
      final result = await ref.read(aiRepositoryProvider).scanRestaurantMenu(
            imageBytes: bytes,
            filename: _menuImageFilename,
            note: _menuNoteCtrl.text.trim(),
            cancelToken: cancelToken,
          );
      if (!mounted || cancelToken.isCancelled) return;
      HapticFeedback.lightImpact();
      setState(() {
        _isScanningMenu = false;
        _menuCancelToken = null;
        _menuResult = result;
      });
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || !mounted) return;
      final msg = extractAiToolErrorMessage(e);
      setState(() {
        _isScanningMenu = false;
        _menuCancelToken = null;
        _menuErrorMessage = msg;
      });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: AppColors.error),
      );
    } catch (e) {
      if (cancelToken.isCancelled || !mounted) return;
      final msg = 'Erreur inattendue : $e';
      setState(() {
        _isScanningMenu = false;
        _menuCancelToken = null;
        _menuErrorMessage = msg;
      });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: AppColors.error),
      );
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      useRootNavigator: true,
      initialTime: _selectedTime,
    );
    if (picked != null && mounted) {
      setState(() => _selectedTime = picked);
    }
  }

  Widget _buildDateTimeShareRow() {
    final profile = ref.watch(profileProvider).valueOrNull;
    final canShareHousehold = profile?.canShareWithHousehold ?? false;
    if (!canShareHousehold) {
      return const SizedBox.shrink();
    }
    final targetDate = widget.targetDate ?? DateTime.now();
    final now = DateTime.now();
    final isToday = targetDate.year == now.year &&
        targetDate.month == now.month &&
        targetDate.day == now.day;
    final dateStr = isToday
        ? 'Aujourd’hui'
        : DateFormat('d MMM', 'fr_FR').format(targetDate);
    final timeStr =
        '${_selectedTime.hour.toString().padLeft(2, '0')}:${_selectedTime.minute.toString().padLeft(2, '0')}';

    return Row(
      children: [
        InkWell(
          onTap: _pickTime,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  LucideIcons.calendarClock,
                  size: 14,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(width: 6),
                Text(
                  '$dateStr · $timeStr',
                  style: AppTheme.numericStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Align(
            alignment: Alignment.centerRight,
            child: HouseholdSharePill(
              shareWithHousehold: _shareWithHousehold,
              onChanged: (val) => setState(() => _shareWithHousehold = val),
            ),
          ),
        ),
      ],
    );
  }

  void _logMenuRecommendation(MenuRecommendationModel rec) {
    final share = _shareWithHousehold;
    setState(() => _shareWithHousehold = false);
    HapticFeedback.lightImpact();
    Navigator.of(context).pop(
      MealAiConfirmedItem(
        name: rec.dishName,
        quantityG: 350.0,
        kcal: rec.estimatedKcal,
        proteinG: rec.proteinG,
        fatG: rec.fatG,
        carbsG: rec.carbsG,
        logImmediately: true,
        shareWithHousehold: share,
        loggedTime: _selectedTime,
      ),
    );
  }

  Color _fitBadgeColor(String badge) {
    final lower = badge.toLowerCase();
    if (lower.contains('idéal') || lower.contains('ideal')) {
      return AppColors.carbs;
    }
    if (lower.contains('bon')) {
      return AppColors.calories;
    }
    return AppColors.warning;
  }

  Widget _buildMenuScannerBody() {
    final dash = ref.watch(dashboardProvider).valueOrNull;
    final dayLogs = dash?.dayLogs;
    final remKcal = _menuResult?.remainingBudget.remainingKcal ??
        (dayLogs != null
            ? (dayLogs.targets.kcal - dayLogs.totals.kcal)
            : null);
    final remP = _menuResult?.remainingBudget.remainingProteinG ??
        (dayLogs != null
            ? (dayLogs.targets.proteinG - dayLogs.totals.proteinG)
            : null);
    final remF = _menuResult?.remainingBudget.remainingFatG ??
        (dayLogs != null
            ? (dayLogs.targets.fatG - dayLogs.totals.fatG)
            : null);
    final remC = _menuResult?.remainingBudget.remainingCarbsG ??
        (dayLogs != null
            ? (dayLogs.targets.carbsG - dayLogs.totals.carbsG)
            : null);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Remaining budget reminder header
        if (remKcal != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  LucideIcons.target,
                  size: 14,
                  color: AppColors.calories,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: RichText(
                      text: TextSpan(
                        style: AppTheme.numericStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textSecondary,
                        ),
                        children: [
                          const TextSpan(text: 'Restant : '),
                          TextSpan(
                            text: '${remKcal.round()} kcal',
                            style: const TextStyle(color: AppColors.calories),
                          ),
                          const TextSpan(text: ' · '),
                          TextSpan(
                            text: 'P ${(remP ?? 0).round()}g',
                            style: const TextStyle(color: AppColors.protein),
                          ),
                          const TextSpan(text: ' · '),
                          TextSpan(
                            text: 'L ${(remF ?? 0).round()}g',
                            style: const TextStyle(color: AppColors.fat),
                          ),
                          const TextSpan(text: ' · '),
                          TextSpan(
                            text: 'G ${(remC ?? 0).round()}g',
                            style: const TextStyle(color: AppColors.carbs),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

        const SizedBox(height: 12),

        // Results view if already scanned
        if (_menuResult != null) ...[
          Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  kAiAccentIndigo.withValues(alpha: 0.16),
                  kAiAccentCyan.withValues(alpha: 0.10),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: kAiAccentIndigo.withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.auto_awesome,
                  size: 16,
                  color: Color(0xFFA5B4FC),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _menuResult!.summary,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _buildDateTimeShareRow(),
          if (ref.watch(profileProvider).valueOrNull?.canShareWithHousehold ??
              false)
            const SizedBox(height: 10),
          for (final rec in _menuResult!.recommendations) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: rec.rank == 1
                      ? AppColors.carbs.withValues(alpha: 0.45)
                      : Colors.white.withValues(alpha: 0.07),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: _fitBadgeColor(rec.fitBadge)
                              .withValues(alpha: 0.18),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '#${rec.rank}',
                          style: AppTheme.numericStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: _fitBadgeColor(rec.fitBadge),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          rec.dishName,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: _fitBadgeColor(rec.fitBadge)
                              .withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: _fitBadgeColor(rec.fitBadge)
                                .withValues(alpha: 0.45),
                            width: 0.8,
                          ),
                        ),
                        child: Text(
                          rec.fitBadge,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: _fitBadgeColor(rec.fitBadge),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: RichText(
                      text: TextSpan(
                        style: AppTheme.numericStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textSecondary,
                        ),
                        children: [
                          TextSpan(
                            text: '${rec.estimatedKcal.round()} kcal',
                            style: const TextStyle(color: AppColors.calories),
                          ),
                          const TextSpan(text: '  ·  '),
                          TextSpan(
                            text: 'P ${rec.proteinG.round()}g',
                            style: const TextStyle(color: AppColors.protein),
                          ),
                          const TextSpan(text: '  ·  '),
                          TextSpan(
                            text: 'L ${rec.fatG.round()}g',
                            style: const TextStyle(color: AppColors.fat),
                          ),
                          const TextSpan(text: '  ·  '),
                          TextSpan(
                            text: 'G ${rec.carbsG.round()}g',
                            style: const TextStyle(color: AppColors.carbs),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    rec.reason,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                      height: 1.35,
                    ),
                  ),
                  if (rec.tip.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Row(
                        children: [
                          const Text('💡', style: TextStyle(fontSize: 12)),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              rec.tip,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    onPressed: () => _logMenuRecommendation(rec),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: rec.rank == 1
                          ? AppColors.carbs
                          : AppColors.calories,
                      foregroundColor: AppColors.background,
                      minimumSize: const Size.fromHeight(40),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    icon: const Icon(LucideIcons.plusCircle, size: 16),
                    label: const Text(
                      'Logger ce plat',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          TextButton.icon(
            onPressed: () => setState(() {
              _menuResult = null;
              _menuErrorMessage = null;
            }),
            icon: const Icon(LucideIcons.camera, size: 15),
            label: const Text('Scanner une autre carte'),
          ),
        ] else ...[
          // Photo picker & preview
          if (_menuImageBytes != null) ...[
            Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.memory(
                    _menuImageBytes!,
                    height: 170,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: Material(
                    color: Colors.black.withValues(alpha: 0.65),
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: _isScanningMenu
                          ? null
                          : () => setState(() => _menuImageBytes = null),
                      child: const Padding(
                        padding: EdgeInsets.all(6),
                        child: Icon(
                          LucideIcons.x,
                          size: 16,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
          ] else
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isScanningMenu
                        ? null
                        : () => _pickMenuImage(ImageSource.camera),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 52),
                      side: BorderSide(
                        color: kAiAccentIndigo.withValues(alpha: 0.45),
                      ),
                      foregroundColor: AppColors.textPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(13),
                      ),
                    ),
                    icon: const Icon(
                      LucideIcons.camera,
                      size: 17,
                      color: kAiAccentIndigo,
                    ),
                    label: const Text('Photo de la carte'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isScanningMenu
                        ? null
                        : () => _pickMenuImage(ImageSource.gallery),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 52),
                      side: const BorderSide(color: AppColors.border),
                      foregroundColor: AppColors.textPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(13),
                      ),
                    ),
                    icon: const Icon(
                      LucideIcons.image,
                      size: 17,
                      color: AppColors.calories,
                    ),
                    label: const Text('Galerie'),
                  ),
                ),
              ],
            ),

          const SizedBox(height: 12),
          TextField(
            controller: _menuNoteCtrl,
            enabled: !_isScanningMenu,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Envie ou contrainte (optionnel)',
              hintText: 'Ex. : envie de poisson, sans frites, végétarien...',
            ),
          ),

          if (_menuErrorMessage != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.error.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.4),
                ),
              ),
              child: Text(
                _menuErrorMessage!,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ],

          const SizedBox(height: 14),
          if (_isScanningMenu) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: kAiAccentIndigo.withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: kAiAccentIndigo,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'Lecture de la carte et calcul du Top 3...',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      _menuCancelToken?.cancel('user_cancelled');
                      setState(() => _isScanningMenu = false);
                    },
                    child: const Text('Annuler'),
                  ),
                ],
              ),
            ),
          ] else
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: _menuImageBytes != null ? kAiPrimaryGradient : null,
                color: _menuImageBytes == null
                    ? AppColors.surfaceElevated
                    : null,
                borderRadius: BorderRadius.circular(14),
              ),
              child: ElevatedButton.icon(
                onPressed: _menuImageBytes == null ? null : _runMenuScan,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  disabledBackgroundColor: Colors.transparent,
                  shadowColor: Colors.transparent,
                  foregroundColor: AppColors.background,
                  disabledForegroundColor: AppColors.textMuted,
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: const Icon(Icons.auto_awesome, size: 17),
                label: const Text(
                  'Trouver le Top 3 de la carte',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomPadding = computeEdgeToEdgeBottomPadding(
      context,
      closedExtra: 18,
      minClosedPadding: 28,
      keyboardExtra: 14,
    );
    final maxHeight = MediaQuery.of(context).size.height * 0.90;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(18, 12, 18, bottomPadding),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Drag handle
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              // Header
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          kAiAccentIndigo.withValues(alpha: 0.24),
                          kAiAccentCyan.withValues(alpha: 0.20),
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: kAiAccentIndigo.withValues(alpha: 0.45),
                      ),
                    ),
                    child: const Icon(
                      Icons.auto_awesome,
                      size: 19,
                      color: Color(0xFFA5B4FC),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _modeIndex == 0
                              ? 'Assistant IA ✨'
                              : 'Scanner de menu 🍽️',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        Text(
                          _modeIndex == 1
                              ? 'Photographie la carte, je trouve les 3 meilleurs plats pour ta journée'
                              : (_step == 1
                                  ? 'Décrivez votre repas, prenez une photo, ou combinez les deux'
                                  : 'Vérifiez et ajustez librement avant d’ajouter au panier'),
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Fermer',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      _cancelToken?.cancel('closed');
                      _menuCancelToken?.cancel('closed');
                      unawaited(_stopListening());
                      Navigator.of(context).pop();
                    },
                    icon: const Icon(
                      LucideIcons.x,
                      size: 18,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SlidingSegmentedControl(
                labels: const ['Estimer un plat', 'Scanner un menu 🍽️'],
                selectedIndex: _modeIndex,
                height: 40,
                borderRadius: 20,
                trackColor: AppColors.background,
                activePillColor: kAiAccentIndigo,
                activeTextColor: AppColors.background,
                onChanged: (idx) {
                  if (_isEstimating || _isScanningMenu) return;
                  if (_isListening) {
                    unawaited(_stopListening());
                  }
                  setState(() => _modeIndex = idx);
                },
              ),
              const SizedBox(height: 14),
              if (_modeIndex == 1)
                _buildMenuScannerBody()
              else if (_step == 1)
                _buildStepOne()
              else
                _buildStepTwo(),
            ],
          ),
        ),
      );
  }

  Widget _buildStepOne() {
    const micActiveRed = Color(0xFFF43F5E);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          children: [
            TextField(
              controller: _descriptionCtrl,
              enabled: !_isEstimating,
              minLines: 2,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              style: const TextStyle(fontSize: 14),
              decoration: InputDecoration(
                hintText:
                    'Ex. : 2 tranches de brioche sucrée (~70 g), ou dictez / photographiez votre repas...',
                hintStyle: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 13,
                ),
                filled: true,
                fillColor: AppColors.surfaceElevated,
                contentPadding: const EdgeInsets.fromLTRB(14, 14, 56, 14),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(
                    color: _isListening ? micActiveRed : AppColors.border,
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(
                    color: _isListening
                        ? micActiveRed.withValues(alpha: 0.85)
                        : AppColors.border,
                    width: _isListening ? 1.5 : 1.0,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(
                    color: _isListening
                        ? micActiveRed
                        : kAiAccentIndigo.withValues(alpha: 0.85),
                    width: 1.5,
                  ),
                ),
              ),
            ),
            Positioned(
              right: 8,
              bottom: 8,
              child: AnimatedBuilder(
                animation: _micPulseController,
                builder: (context, child) {
                  final pulse = _isListening ? _micPulseController.value : 0.0;
                  return Tooltip(
                    message: _isListening
                        ? 'Arrêter la dictée vocale'
                        : 'Dicter au micro',
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: _isEstimating ? null : _toggleVoiceDictation,
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: _isListening
                                ? const LinearGradient(
                                    colors: [micActiveRed, kAiAccentIndigo],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  )
                                : null,
                            color: _isListening ? null : AppColors.surface,
                            border: Border.all(
                              color: _isListening
                                  ? Colors.white.withValues(alpha: 0.35)
                                  : AppColors.border,
                            ),
                            boxShadow: _isListening
                                ? [
                                    BoxShadow(
                                      color: micActiveRed.withValues(
                                        alpha: 0.25 + 0.35 * pulse,
                                      ),
                                      blurRadius: 8 + 8 * pulse,
                                      spreadRadius: 1 + 2 * pulse,
                                    ),
                                  ]
                                : null,
                          ),
                          child: Icon(
                            _isListening
                                ? Icons.stop_rounded
                                : Icons.mic_rounded,
                            size: 20,
                            color: _isListening
                                ? Colors.white
                                : (_isEstimating
                                    ? AppColors.textMuted
                                    : kAiAccentIndigo),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        if (_isListening) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  micActiveRed.withValues(alpha: 0.14),
                  kAiAccentIndigo.withValues(alpha: 0.12),
                ],
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
              ),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: micActiveRed.withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              children: [
                AnimatedBuilder(
                  animation: _micPulseController,
                  builder: (_, __) => Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: micActiveRed.withValues(
                        alpha: 0.45 + 0.55 * _micPulseController.value,
                      ),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Écoute en cours...',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: _stopListening,
                  child: const Text(
                    'Arrêter',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: micActiveRed,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        // Camera + Gallery capture row
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isEstimating
                    ? null
                    : () => _pickImage(ImageSource.camera),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                  backgroundColor: AppColors.surfaceElevated,
                  foregroundColor: AppColors.textPrimary,
                  side: const BorderSide(color: AppColors.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(LucideIcons.camera, size: 16),
                label: const Text(
                  'Prendre une photo',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isEstimating
                    ? null
                    : () => _pickImage(ImageSource.gallery),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                  backgroundColor: AppColors.surfaceElevated,
                  foregroundColor: AppColors.textPrimary,
                  side: const BorderSide(color: AppColors.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(LucideIcons.image, size: 16),
                label: const Text(
                  'Galerie',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
        // Image preview thumbnail (while keeping text field active)
        if (_imageBytes != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: kAiAccentIndigo.withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(
                        _imageBytes!,
                        width: 74,
                        height: 74,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Positioned(
                      top: -6,
                      right: -6,
                      child: GestureDetector(
                        onTap: _removeImage,
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            shape: BoxShape.circle,
                            border: Border.all(color: AppColors.border),
                          ),
                          child: const Icon(
                            LucideIcons.x,
                            size: 13,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Photo jointe',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _descriptionCtrl.text.trim().isEmpty
                            ? 'Vous pouvez aussi ajouter des précisions ci-dessus (poids, sauce, produit allégé...).'
                            : 'Photo et précisions seront analysées ensemble.',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_errorMessage != null) ...[
          const SizedBox(height: 12),
          _ErrorBanner(message: _errorMessage!),
        ],
        const SizedBox(height: 16),
        // Gradient primary Estimer button
        _AiGradientButton(
          enabled: _canSubmitEstimate,
          isLoading: _isEstimating,
          loadingLabel: 'Analyse et estimation en cours...',
          label: 'Estimer',
          icon: Icons.auto_awesome,
          onPressed: _runEstimation,
        ),
        if (_isEstimating) ...[
          const SizedBox(height: 6),
          Center(
            child: TextButton(
              onPressed: _cancelEstimate,
              child: const Text(
                'Annuler',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildStepTwo() {
    final estimate = _baseEstimate;
    if (estimate == null) return const SizedBox.shrink();

    final (confLabel, confColor) = switch (estimate.confidence) {
      'high' => ('Confiance élevée', AppColors.carbs),
      'low' => ('Estimation approximative', AppColors.protein),
      _ => ('Confiance moyenne', AppColors.fat),
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Summary card (confidence + notes + warnings)
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                kAiAccentIndigo.withValues(alpha: 0.11),
                kAiAccentCyan.withValues(alpha: 0.08),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: kAiAccentIndigo.withValues(alpha: 0.30),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: confColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: confColor.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: confColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          confLabel,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: confColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  if (_imageBytes != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Image.memory(
                        _imageBytes!,
                        width: 28,
                        height: 28,
                        fit: BoxFit.cover,
                      ),
                    ),
                ],
              ),
              if (estimate.notes.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  estimate.notes,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textPrimary,
                    height: 1.35,
                  ),
                ),
              ],
              if (estimate.warnings.isNotEmpty) ...[
                const SizedBox(height: 6),
                for (final warn in estimate.warnings)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '• $warn',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.warning,
                        height: 1.3,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),

        // Breakdown block
        if (estimate.breakdown.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'DÉTAIL ESTIMÉ',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: AppColors.textMuted,
                  ),
                ),
                const SizedBox(height: 6),
                for (var i = 0; i < estimate.breakdown.length; i++) ...[
                  if (i > 0)
                    const Divider(height: 10, color: AppColors.border),
                  Builder(
                    builder: (_) {
                      final b = estimate.breakdown[i];
                      final w = b.weightG * _breakdownScale;
                      final k = b.kcal * _breakdownScale;
                      return Row(
                        children: [
                          Expanded(
                            child: Text(
                              b.item,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${_fmtNumber(w, decimals: 0)} g · ${_fmtNumber(k, decimals: 0)} kcal',
                            style: AppTheme.numericStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ],

        const SizedBox(height: 14),

        // Quick portion multiplier pills
        Row(
          children: [
            for (var i = 0; i < _multipliers.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: Builder(
                  builder: (_) {
                    final mult = _multipliers[i];
                    final isSelected = _activeMultiplier != null &&
                        (_activeMultiplier! - mult).abs() < 0.01;
                    return InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => _applyMultiplier(mult),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          gradient: isSelected ? kAiPrimaryGradient : null,
                          color: isSelected
                              ? null
                              : AppColors.surfaceElevated,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: isSelected
                                ? Colors.transparent
                                : AppColors.border,
                          ),
                        ),
                        child: Text(
                          _fmtMultiplier(mult),
                          style: AppTheme.numericStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: isSelected
                                ? AppColors.background
                                : AppColors.textPrimary,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),

        const SizedBox(height: 14),

        // Editable Name
        TextField(
          controller: _nameCtrl,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Nom du plat ou aliment',
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),

        // Editable Weight + proportional link toggle + Calories
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              flex: 5,
              child: TextField(
                controller: _weightCtrl,
                focusNode: _weightFocusNode,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                onChanged: _onWeightChanged,
                decoration: InputDecoration(
                  labelText: 'Poids estimé (g)',
                  isDense: true,
                  suffixIcon: IconButton(
                    tooltip: _linkMacrosToWeight
                        ? 'Recalcul proportionnel activé'
                        : 'Recalcul proportionnel désactivé',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _linkMacrosToWeight = !_linkMacrosToWeight;
                        if (_linkMacrosToWeight) {
                          // Re-anchor proportional ref to current visible values
                          final curW = _parseNum(_weightCtrl.text);
                          if (curW != null && curW > 0) {
                            _refWeightG = curW;
                            _refKcal = _parseNum(_kcalCtrl.text) ?? _refKcal;
                            _refProteinG =
                                _parseNum(_proteinCtrl.text) ?? _refProteinG;
                            _refFatG = _parseNum(_fatCtrl.text) ?? _refFatG;
                            _refCarbsG =
                                _parseNum(_carbsCtrl.text) ?? _refCarbsG;
                          }
                        }
                      });
                    },
                    icon: Icon(
                      _linkMacrosToWeight ? Icons.link : Icons.link_off,
                      size: 18,
                      color: _linkMacrosToWeight
                          ? kAiAccentCyan
                          : AppColors.textMuted,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 5,
              child: TextField(
                controller: _kcalCtrl,
                focusNode: _kcalFocusNode,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => _onManualMacroEdited(),
                style: AppTheme.numericStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.calories,
                ),
                decoration: InputDecoration(
                  labelText: 'Calories (kcal)',
                  isDense: true,
                  labelStyle: const TextStyle(color: AppColors.calories),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(
                      color: AppColors.calories,
                      width: 1.5,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        // 3 colored macro fields: P / L / G
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _proteinCtrl,
                focusNode: _proteinFocusNode,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => _onManualMacroEdited(),
                style: AppTheme.numericStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.protein,
                ),
                decoration: InputDecoration(
                  labelText: 'Protéines (g)',
                  isDense: true,
                  labelStyle: const TextStyle(color: AppColors.protein),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(
                      color: AppColors.protein,
                      width: 1.5,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _fatCtrl,
                focusNode: _fatFocusNode,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => _onManualMacroEdited(),
                style: AppTheme.numericStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.fat,
                ),
                decoration: InputDecoration(
                  labelText: 'Lipides (g)',
                  isDense: true,
                  labelStyle: const TextStyle(color: AppColors.fat),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(
                      color: AppColors.fat,
                      width: 1.5,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _carbsCtrl,
                focusNode: _carbsFocusNode,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => _onManualMacroEdited(),
                style: AppTheme.numericStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.carbs,
                ),
                decoration: InputDecoration(
                  labelText: 'Glucides (g)',
                  isDense: true,
                  labelStyle: const TextStyle(color: AppColors.carbs),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(
                      color: AppColors.carbs,
                      width: 1.5,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),

        if (_errorMessage != null) ...[
          const SizedBox(height: 10),
          _ErrorBanner(message: _errorMessage!),
        ],

        if (ref.watch(profileProvider).valueOrNull?.canShareWithHousehold ??
            false) ...[
          const SizedBox(height: 14),
          _buildDateTimeShareRow(),
        ],

        const SizedBox(height: 18),

        // Bottom actions: Modifier / Refaire + Ajouter au panier
        Row(
          children: [
            Expanded(
              flex: 4,
              child: OutlinedButton(
                onPressed: () {
                  setState(() {
                    _step = 1;
                    _errorMessage = null;
                  });
                },
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  foregroundColor: AppColors.textPrimary,
                  side: const BorderSide(color: AppColors.border),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'Modifier / Refaire',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 6,
              child: _AiGradientButton(
                enabled: true,
                isLoading: false,
                loadingLabel: '',
                label: 'Ajouter au panier',
                icon: LucideIcons.plus,
                onPressed: _confirmAndAddToBasket,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(
              LucideIcons.circleAlert,
              size: 16,
              color: AppColors.error,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.textPrimary,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AiGradientButton extends StatelessWidget {
  const _AiGradientButton({
    required this.enabled,
    required this.isLoading,
    required this.loadingLabel,
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final bool enabled;
  final bool isLoading;
  final String loadingLabel;
  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final active = enabled && !isLoading;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: active ? onPressed : null,
        borderRadius: BorderRadius.circular(12),
        child: Ink(
          height: 48,
          decoration: BoxDecoration(
            gradient: active || isLoading ? kAiPrimaryGradient : null,
            color: active || isLoading ? null : AppColors.surfaceElevated,
            borderRadius: BorderRadius.circular(12),
            border: active || isLoading
                ? null
                : Border.all(color: AppColors.border),
          ),
          child: Center(
            child: isLoading
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.background,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        loadingLabel,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.background,
                        ),
                      ),
                    ],
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        icon,
                        size: 17,
                        color: active
                            ? AppColors.background
                            : AppColors.textMuted,
                      ),
                      const SizedBox(width: 7),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: active
                              ? AppColors.background
                              : AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
