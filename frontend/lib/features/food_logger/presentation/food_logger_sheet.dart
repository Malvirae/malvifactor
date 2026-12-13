import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/network/dio_client.dart';
import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/utils/number_parsing.dart';
import 'package:malvifactor/core/widgets/food_category_avatar.dart';
import 'package:malvifactor/core/widgets/pressable_scale.dart';
import 'package:malvifactor/features/ai/presentation/recipe_import_sheet.dart';
import 'package:malvifactor/features/analytics/providers/analytics_provider.dart';
import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/dashboard/providers/dashboard_provider.dart';
import 'package:malvifactor/features/food_logger/data/food_repository.dart';
import 'package:malvifactor/features/food_logger/presentation/barcode_review_sheet.dart';
import 'package:malvifactor/features/food_logger/presentation/barcode_scanner_screen.dart';
import 'package:malvifactor/features/food_logger/presentation/meal_ai_estimate_sheet.dart';
import 'package:malvifactor/features/food_logger/presentation/quantity_bottom_sheet.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/barcode_input_field.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/food_search_widgets.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/household_share_pill.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/recipe_portion_input.dart';
import 'package:malvifactor/features/food_logger/providers/food_basket_provider.dart';
import 'package:malvifactor/features/journal/presentation/journal_screen.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';
import 'package:malvifactor/features/recipes/data/recipe_repository.dart';
import 'package:malvifactor/features/recipes/domain/recipe_editor_draft.dart';
import 'package:malvifactor/features/recipes/presentation/recipe_editor_screen.dart';

Future<void> openFoodLoggerSheet(
  BuildContext context, {
  required DateTime targetDate,
  TimeOfDay? initialTime,
  bool openScannerDirectly = false,
  bool openAiEstimateDirectly = false,
  bool autoFocusSearch = false,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: false,
    enableDrag: false,
    backgroundColor: AppColors.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => FoodLoggerSheet(
      targetDate: targetDate,
      initialTime: initialTime,
      openScannerDirectly: openScannerDirectly,
      openAiEstimateDirectly: openAiEstimateDirectly,
      autoFocusSearch: autoFocusSearch,
    ),
  );
}

class FoodLoggerSheet extends ConsumerStatefulWidget {
  const FoodLoggerSheet({
    super.key,
    required this.targetDate,
    this.initialTime,
    this.openScannerDirectly = false,
    this.openAiEstimateDirectly = false,
    this.autoFocusSearch = false,
  });

  final DateTime targetDate;
  final TimeOfDay? initialTime;
  final bool openScannerDirectly;
  final bool openAiEstimateDirectly;
  final bool autoFocusSearch;

  @override
  ConsumerState<FoodLoggerSheet> createState() => _FoodLoggerSheetState();
}

class _FoodLoggerSheetState extends ConsumerState<FoodLoggerSheet> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final _quickNameController = TextEditingController();
  final _quickWeightController = TextEditingController();
  final _quickKcalController = TextEditingController(text: '0');
  final _quickProteinController = TextEditingController(text: '0');
  final _quickFatController = TextEditingController(text: '0');
  final _quickCarbsController = TextEditingController(text: '0');

  final _quickWeightFocusNode = FocusNode();
  final _quickKcalFocusNode = FocusNode();
  final _quickProteinFocusNode = FocusNode();
  final _quickFatFocusNode = FocusNode();
  final _quickCarbsFocusNode = FocusNode();

  Timer? _localDebounce;
  Timer? _offDebounce;
  int _searchSeq = 0;
  int _tabIndex = 0; // 0: Recherche, 1: Recettes, 2: Ajout libre
  GroupedFoodSectionModel _historySection = GroupedFoodSectionModel.empty;
  GroupedFoodSectionModel _customSection = GroupedFoodSectionModel.empty;
  GroupedFoodSectionModel _commonSection = GroupedFoodSectionModel.empty;
  GroupedFoodSectionModel _offSection = GroupedFoodSectionModel.empty;
  final Set<String> _expandedSections = <String>{};
  bool _loadingLocal = false;
  bool _loadingOff = false;
  bool _submittingQuick = false;
  bool _quickShareWithHousehold = false;
  bool _basketExpanded = false;
  bool _suppressInitialAutoFocus = false;

  double _alreadyLoggedKcal = 0.0;
  double _dayCalorieTarget = 2000.0;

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
    final initialHour = (widget.initialTime ?? TimeOfDay.now()).hour;
    _attachSelectAllOnFocus(_quickKcalFocusNode, _quickKcalController);
    _attachSelectAllOnFocus(_quickProteinFocusNode, _quickProteinController);
    _attachSelectAllOnFocus(_quickFatFocusNode, _quickFatController);
    _attachSelectAllOnFocus(_quickCarbsFocusNode, _quickCarbsController);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(foodBasketProvider.notifier)
          .initSession(widget.targetDate, initialHour);
      _loadDayCaloriesContext();
      if (widget.openScannerDirectly) {
        _openBarcodeScanner();
      } else if (widget.openAiEstimateDirectly) {
        _openMealAiEstimate();
      } else if (widget.autoFocusSearch) {
        Future<void>.delayed(const Duration(milliseconds: 220), () {
          if (!mounted || _tabIndex != 0 || _suppressInitialAutoFocus) return;
          _searchFocusNode.requestFocus();
          SystemChannels.textInput.invokeMethod<void>('TextInput.show');
        });
      }
    });
  }

  Future<void> _loadDayCaloriesContext() async {
    final fallbackTarget =
        ref.read(profileProvider).valueOrNull?.currentCalorieTarget ?? 2000.0;
    if (mounted) {
      setState(() => _dayCalorieTarget = fallbackTarget);
    }
    try {
      final day = await ref
          .read(dashboardRepositoryProvider)
          .fetchDayLogs(widget.targetDate);
      if (!mounted) return;
      setState(() {
        _alreadyLoggedKcal = day.totals.kcal;
        _dayCalorieTarget =
            day.targets.kcal > 0 ? day.targets.kcal : fallbackTarget;
      });
    } catch (_) {
      // Keep fallback target silently.
    }
  }

  @override
  void dispose() {
    _localDebounce?.cancel();
    _offDebounce?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _quickNameController.dispose();
    _quickWeightController.dispose();
    _quickKcalController.dispose();
    _quickProteinController.dispose();
    _quickFatController.dispose();
    _quickCarbsController.dispose();
    _quickWeightFocusNode.dispose();
    _quickKcalFocusNode.dispose();
    _quickProteinFocusNode.dispose();
    _quickFatFocusNode.dispose();
    _quickCarbsFocusNode.dispose();
    super.dispose();
  }

  void _onSearchQueryChanged(String value) {
    final trimmed = value.trim();
    _localDebounce?.cancel();
    _offDebounce?.cancel();
    _searchSeq += 1;
    final seq = _searchSeq;

    setState(() {
      _expandedSections.clear();
      if (_tabIndex == 2 && trimmed.isNotEmpty) {
        _tabIndex = 0;
      }
      if (trimmed.length < 2) {
        _historySection = GroupedFoodSectionModel.empty;
        _customSection = GroupedFoodSectionModel.empty;
        _commonSection = GroupedFoodSectionModel.empty;
        _offSection = GroupedFoodSectionModel.empty;
        _loadingLocal = false;
        _loadingOff = false;
      } else {
        _loadingLocal = true;
        _loadingOff = true;
        _offSection = GroupedFoodSectionModel.empty;
      }
    });

    if (trimmed.length < 2) return;

    _localDebounce = Timer(const Duration(milliseconds: 150), () {
      _fetchGroupedScope(trimmed, scope: 'local', seq: seq);
    });
    _offDebounce = Timer(const Duration(milliseconds: 350), () {
      _fetchGroupedScope(trimmed, scope: 'off', seq: seq);
    });
  }

  Future<void> _fetchGroupedScope(
    String query, {
    required String scope,
    required int seq,
  }) async {
    try {
      final res = await ref.read(foodRepositoryProvider).searchFoodsGrouped(
            query,
            scope: scope,
            limitPerGroup: 25,
          );
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        if (scope == 'local') {
          _historySection = res.history ?? GroupedFoodSectionModel.empty;
          _customSection = res.custom ?? GroupedFoodSectionModel.empty;
          _commonSection = res.common ?? GroupedFoodSectionModel.empty;
          _loadingLocal = false;
        } else {
          _offSection = res.openfoodfacts ?? GroupedFoodSectionModel.empty;
          _loadingOff = false;
        }
      });
    } catch (_) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        if (scope == 'local') {
          _loadingLocal = false;
        } else {
          _loadingOff = false;
        }
      });
    }
  }

  Future<void> _handleClose() async {
    final basket = ref.read(foodBasketProvider);
    if (basket.items.isEmpty) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Vider le panier en cours ?'),
        content: Text(
          'Vous avez ${basket.itemCount} élément${basket.itemCount > 1 ? 's' : ''} non enregistré${basket.itemCount > 1 ? 's' : ''} dans votre assiette.',
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Continuer'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: AppColors.textPrimary,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Vider et fermer'),
          ),
        ],
      ),
    );
    if (confirm == true && mounted) {
      ref.read(foodBasketProvider.notifier).clearBasket();
      Navigator.of(context).pop();
    }
  }

  Future<void> _pickTargetHour(int currentHour) async {
    final picked = await showDialog<int>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Heure du repas'),
        content: SizedBox(
          width: 300,
          child: GridView.builder(
            shrinkWrap: true,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.9,
            ),
            itemCount: 24,
            itemBuilder: (_, h) {
              final selected = h == currentHour;
              return InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => Navigator.of(ctx).pop(h),
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected
                        ? AppColors.calories
                        : AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: selected ? AppColors.calories : AppColors.border,
                    ),
                  ),
                  child: Text(
                    '${h.toString().padLeft(2, '0')}:00',
                    style: AppTheme.numericStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: selected
                          ? AppColors.background
                          : AppColors.textPrimary,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );

    if (picked != null && mounted) {
      ref.read(foodBasketProvider.notifier).setTargetHour(picked);
    }
  }

  Future<void> _openBarcodeScanner() async {
    _suppressInitialAutoFocus = true;
    _searchFocusNode.unfocus();
    final scanResult = await Navigator.of(context, rootNavigator: true)
        .push<BarcodeScanResult>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerScreen()),
    );
    if (scanResult == null || !mounted) return;

    if (scanResult.isNewlyCreated) {
      await _openQuantitySheet(
        food: scanResult.food,
        initialQuantityG: scanResult.food.defaultQuantityG,
        defaultToPortions: scanResult.food.hasServing,
      );
      return;
    }

    final reviewed = await showModalBottomSheet<FoodModel>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => BarcodeReviewSheet(food: scanResult.food),
    );
    if (reviewed != null && mounted) {
      await _openQuantitySheet(
        food: reviewed,
        initialQuantityG: reviewed.defaultQuantityG,
        defaultToPortions: reviewed.hasServing,
      );
    }
  }

  Future<void> _openQuantitySheet({
    FoodModel? food,
    RecipeSummaryModel? recipe,
    double? initialQuantityG,
    bool defaultToPortions = false,
  }) async {
    final basketHour = ref.read(foodBasketProvider).targetHour;
    final outcome = await showModalBottomSheet<QuantitySheetOutcome>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => QuantityBottomSheet(
        targetDate: widget.targetDate,
        initialTime: TimeOfDay(hour: basketHour, minute: 0),
        initialQuantityG: initialQuantityG,
        defaultToPortions: defaultToPortions,
        food: food,
        recipe: recipe,
      ),
    );
    if (!mounted) return;
    if (outcome == QuantitySheetOutcome.loggedSingle &&
        ref.read(foodBasketProvider).items.isEmpty) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _openCreateCustomFoodDialog() async {
    final nameCtrl = TextEditingController();
    final brandCtrl = TextEditingController();
    final barcodeCtrl = TextEditingController();
    final servingSizeCtrl = TextEditingController();
    final servingLabelCtrl = TextEditingController();
    final kcalCtrl = TextEditingController();
    final pCtrl = TextEditingController(text: '0');
    final fCtrl = TextEditingController(text: '0');
    final cCtrl = TextEditingController(text: '0');

    String? errorMsg;
    var isSaving = false;

    final created = await showDialog<FoodModel>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Text('Créer un aliment perso (100g)'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameCtrl,
                  enabled: !isSaving,
                  decoration: const InputDecoration(labelText: 'Nom'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: brandCtrl,
                  enabled: !isSaving,
                  decoration:
                      const InputDecoration(labelText: 'Marque (optionnel)'),
                ),
                const SizedBox(height: 10),
                BarcodeInputField(
                  controller: barcodeCtrl,
                  enabled: !isSaving,
                  onChanged: (_) {
                    if (errorMsg != null) {
                      setDialogState(() => errorMsg = null);
                    }
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: kcalCtrl,
                  enabled: !isSaving,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration:
                      const InputDecoration(labelText: 'Calories / 100g'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: pCtrl,
                        enabled: !isSaving,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(labelText: 'P (g)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: fCtrl,
                        enabled: !isSaving,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(labelText: 'L (g)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: cCtrl,
                        enabled: !isSaving,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(labelText: 'G (g)'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: servingSizeCtrl,
                        enabled: !isSaving,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Portion (g)',
                          hintText: 'optionnel',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: servingLabelCtrl,
                        enabled: !isSaving,
                        decoration: const InputDecoration(
                          labelText: 'Nom portion',
                          hintText: 'galette, pot...',
                        ),
                      ),
                    ),
                  ],
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.error.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppColors.error.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Text(
                      errorMsg!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFFFCA5A5),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSaving ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Annuler'),
            ),
            ElevatedButton(
              onPressed: isSaving
                  ? null
                  : () async {
                      if (nameCtrl.text.trim().isEmpty) {
                        setDialogState(
                          () => errorMsg = 'Veuillez saisir un nom.',
                        );
                        return;
                      }
                      final parsedServing = double.tryParse(
                        servingSizeCtrl.text.trim().replaceAll(',', '.'),
                      );
                      final validServing = (parsedServing != null &&
                              parsedServing > 0 &&
                              parsedServing <= 5000)
                          ? parsedServing
                          : null;
                      final cleanBarcode = barcodeCtrl.text.trim();

                      setDialogState(() {
                        isSaving = true;
                        errorMsg = null;
                      });

                      try {
                        final food = await ref
                            .read(foodRepositoryProvider)
                            .createCustomFood(
                              name: nameCtrl.text.trim(),
                              brand: brandCtrl.text.trim(),
                              externalId:
                                  cleanBarcode.isNotEmpty ? cleanBarcode : null,
                              servingSizeG: validServing,
                              servingLabel: validServing != null
                                  ? servingLabelCtrl.text.trim()
                                  : null,
                              kcalPer100g: double.tryParse(
                                    kcalCtrl.text.replaceAll(',', '.'),
                                  ) ??
                                  0,
                              proteinPer100g: double.tryParse(
                                    pCtrl.text.replaceAll(',', '.'),
                                  ) ??
                                  0,
                              fatPer100g: double.tryParse(
                                    fCtrl.text.replaceAll(',', '.'),
                                  ) ??
                                  0,
                              carbsPer100g: double.tryParse(
                                    cCtrl.text.replaceAll(',', '.'),
                                  ) ??
                                  0,
                            );
                        if (ctx.mounted) Navigator.of(ctx).pop(food);
                      } on DioException catch (e) {
                        final detail = extractApiErrorDetail(e.response?.data);
                        setDialogState(() {
                          isSaving = false;
                          errorMsg = detail ??
                              'Impossible de créer cet aliment personnalisé.';
                        });
                      } catch (e) {
                        setDialogState(() {
                          isSaving = false;
                          errorMsg = 'Erreur inattendue : $e';
                        });
                      }
                    },
              child: isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.background,
                      ),
                    )
                  : const Text('Créer'),
            ),
          ],
        ),
      ),
    );

    nameCtrl.dispose();
    brandCtrl.dispose();
    barcodeCtrl.dispose();
    servingSizeCtrl.dispose();
    servingLabelCtrl.dispose();
    kcalCtrl.dispose();
    pCtrl.dispose();
    fCtrl.dispose();
    cCtrl.dispose();

    if (created != null && mounted) {
      ref.invalidate(customFoodsProvider);
      ref.invalidate(foodSuggestionsProvider);
      await _openQuantitySheet(
        food: created,
        defaultToPortions: created.hasServing,
      );
    }
  }

  Future<void> _openMealAiEstimate() async {
    _suppressInitialAutoFocus = true;
    _searchFocusNode.unfocus();
    final basketHour = ref.read(foodBasketProvider).targetHour;
    final confirmed = await openMealAiEstimateSheet(
      context,
      targetDate: widget.targetDate,
      initialTime: widget.initialTime ?? TimeOfDay(hour: basketHour, minute: 0),
    );
    if (confirmed == null || !mounted) return;
    if (confirmed.logImmediately) {
      try {
        final sharedNames = await ref.read(foodRepositoryProvider).logQuickAdd(
              loggedDate: widget.targetDate,
              loggedTime: confirmed.loggedTime ??
                  widget.initialTime ??
                  TimeOfDay(hour: basketHour, minute: 0),
              customName: confirmed.name,
              quantityG: confirmed.quantityG,
              kcal: confirmed.kcal,
              proteinG: confirmed.proteinG,
              fatG: confirmed.fatG,
              carbsG: confirmed.carbsG,
              shareWithHousehold: confirmed.shareWithHousehold,
            );
        ref.invalidate(dashboardProvider);
        ref.invalidate(
          journalDayByDateProvider(journalDateKey(widget.targetDate)),
        );
        ref.invalidate(journalWeekLoggedDaysProvider);
        ref.invalidate(fullMetricContextProvider);
        ref.invalidate(foodSuggestionsProvider);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              sharedNames.isNotEmpty
                  ? formatHouseholdAddedMessage(sharedNames)
                  : '« ${confirmed.name} » loggé dans ton journal !',
            ),
            backgroundColor: AppColors.carbs,
          ),
        );
        Navigator.of(context).pop();
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erreur lors de l’ajout au journal : $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
      return;
    }
    final basketNotifier = ref.read(foodBasketProvider.notifier);
    if (confirmed.loggedTime != null) {
      basketNotifier.setTargetHour(confirmed.loggedTime!.hour);
    }
    if (confirmed.shareWithHousehold) {
      basketNotifier.setShareWithHousehold(true);
    }
    basketNotifier.addQuickAdd(
      name: confirmed.name,
      quantityG: confirmed.quantityG,
      kcal: confirmed.kcal,
      proteinG: confirmed.proteinG,
      fatG: confirmed.fatG,
      carbsG: confirmed.carbsG,
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('« ${confirmed.name} » ajouté au panier.'),
        duration: const Duration(milliseconds: 1600),
        backgroundColor: AppColors.surfaceElevated,
      ),
    );
  }

  Future<void> _editBasketItemQuantity(BasketItem item) async {
    if (item.isQuickAdd) return;
    double draftQtyG = item.quantityG;
    double? currentServingG = item.effectiveServingWeightG;
    String? currentServingLabel = item.servingLabel;

    final newQty = await showModalBottomSheet<double>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final factor = draftQtyG / 100.0;
          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              14,
              20,
              computeEdgeToEdgeBottomPadding(
                ctx,
                closedExtra: 16,
                minClosedPadding: 26,
                keyboardExtra: 14,
              ),
            ),
            child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (item.itemType == 'recipe') ...[
                      const SizedBox(width: 8),
                      const FoodSourceBadge(source: 'recipe'),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                ColoredMacroInlineRow(
                  prefix: 'Portion : ',
                  kcal: item.kcalPer100g * factor,
                  proteinG: item.proteinPer100g * factor,
                  fatG: item.fatPer100g * factor,
                  carbsG: item.carbsPer100g * factor,
                  fontSize: 13.5,
                ),
                const SizedBox(height: 14),
                PortionAwareQuantitySection(
                  initialQuantityG: item.quantityG,
                  servingWeightG: currentServingG,
                  servingLabel: item.isRecipe ? null : currentServingLabel,
                  totalWeightG: item.recipeTotalWeightG,
                  servingsCount: item.recipeServings,
                  isRecipe: item.isRecipe,
                  autofocus: true,
                  onSaveServing: (!item.isRecipe && item.foodId != null)
                      ? (sizeG, label) async {
                          final updated = await ref
                              .read(foodRepositoryProvider)
                              .updateFoodServing(
                                foodId: item.foodId!,
                                servingSizeG: sizeG,
                                servingLabel: label,
                              );
                          setModalState(() {
                            currentServingG = updated.servingSizeG;
                            currentServingLabel = updated.servingLabel;
                          });
                          ref
                              .read(foodBasketProvider.notifier)
                              .updateFoodServingInBasket(
                                item.foodId!,
                                servingSizeG: updated.servingSizeG,
                                servingLabel: updated.servingLabel,
                              );
                          ref.invalidate(foodSuggestionsProvider);
                          return true;
                        }
                      : null,
                  onQuantityChanged: (g) => setModalState(() => draftQtyG = g),
                ),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: draftQtyG > 0
                      ? () => Navigator.of(ctx).pop(draftQtyG)
                      : null,
                  child: const Text('Valider'),
                ),
              ],
            ),
            ),
          );
        },
      ),
    );

    if (newQty != null && newQty > 0) {
      ref
          .read(foodBasketProvider.notifier)
          .updateItemQuantity(item.localId, newQty);
    }
  }

  Future<void> _submitQuickAddToBasket({required bool logAlone}) async {
    final name = _quickNameController.text.trim();
    final kcal = parseFrDouble(_quickKcalController.text);
    if (name.isEmpty || kcal == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Nom et calories requis pour l’ajout libre.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    final weightParsed = parseFrDouble(_quickWeightController.text);
    final weightG =
        (weightParsed != null && weightParsed > 0) ? weightParsed : null;
    final protein = parseFrDouble(_quickProteinController.text) ?? 0;
    final fat = parseFrDouble(_quickFatController.text) ?? 0;
    final carbs = parseFrDouble(_quickCarbsController.text) ?? 0;

    if (!logAlone) {
      HapticFeedback.lightImpact();
      final notifier = ref.read(foodBasketProvider.notifier);
      if (_quickShareWithHousehold) {
        notifier.setShareWithHousehold(true);
      }
      notifier.addQuickAdd(
        name: name,
        quantityG: weightG ?? 0.0,
        kcal: kcal,
        proteinG: protein,
        fatG: fat,
        carbsG: carbs,
      );
      _quickNameController.clear();
      _quickWeightController.clear();
      _quickKcalController.text = '0';
      _quickProteinController.text = '0';
      _quickFatController.text = '0';
      _quickCarbsController.text = '0';
      setState(() => _quickShareWithHousehold = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('« $name » ajouté au panier.'),
          duration: const Duration(milliseconds: 1400),
          backgroundColor: AppColors.surfaceElevated,
        ),
      );
      return;
    }

    final shouldShare = _quickShareWithHousehold;
    setState(() => _submittingQuick = true);
    try {
      final hour = ref.read(foodBasketProvider).targetHour;
      final sharedNames = await ref.read(foodRepositoryProvider).logQuickAdd(
            loggedDate: widget.targetDate,
            loggedTime: TimeOfDay(hour: hour, minute: 0),
            customName: name,
            quantityG: weightG,
            kcal: kcal,
            proteinG: protein,
            fatG: fat,
            carbsG: carbs,
            shareWithHousehold: shouldShare,
          );
      ref.invalidate(dashboardProvider);
      ref.invalidate(
        journalDayByDateProvider(journalDateKey(widget.targetDate)),
      );
      ref.invalidate(
        journalWeekLoggedDaysProvider(journalWeekKey(widget.targetDate)),
      );
      ref.invalidate(fullMetricContextProvider);
      ref.invalidate(foodSuggestionsProvider);
      if (!mounted) return;
      setState(() => _quickShareWithHousehold = false);
      if (sharedNames.isNotEmpty) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(formatHouseholdAddedMessage(sharedNames)),
            backgroundColor: AppColors.success,
          ),
        );
      }
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _submittingQuick = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erreur : $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _submitBasket() async {
    final result = await ref.read(foodBasketProvider.notifier).submitBasket();
    if (!mounted) return;
    if (result.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erreur lors de l’enregistrement : ${result.error}'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }
    if (result.sharedWithNames.isNotEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(formatHouseholdAddedMessage(result.sharedWithNames)),
          backgroundColor: AppColors.success,
        ),
      );
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final basket = ref.watch(foodBasketProvider);
    final recipesAsync = ref.watch(recipesListProvider(_searchController.text));
    final suggestionsAsync = ref.watch(foodSuggestionsProvider(basket.targetHour));

    return PopScope(
      canPop: basket.items.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleClose();
        }
      },
      child: SafeArea(
        top: true,
        bottom: false,
        child: SizedBox(
          height: math.min(
            MediaQuery.of(context).size.height * 0.94,
            MediaQuery.of(context).size.height -
                MediaQuery.viewPaddingOf(context).top,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top dynamic header pills (strictly fixed widths around Expanded kcal gauge)
              FoodLoggerHeaderBar(
                alreadyLoggedKcal: _alreadyLoggedKcal,
                dayCalorieTarget: _dayCalorieTarget,
                basketExpanded: _basketExpanded,
                onClose: _handleClose,
                onPickTargetHour: _pickTargetHour,
                onToggleBasketExpanded: () => setState(
                  () => _basketExpanded = !_basketExpanded,
                ),
              ),

              // Expandable Plate / Basket Drawer
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: _basketExpanded
                    ? _BasketDrawer(
                        basket: basket,
                        onEditItem: _editBasketItemQuantity,
                        onRemoveItem: (id) => ref
                            .read(foodBasketProvider.notifier)
                            .removeItem(id),
                        onClear: () => ref
                            .read(foodBasketProvider.notifier)
                            .clearBasket(),
                      )
                    : const SizedBox.shrink(),
              ),

              // Unified 44 px Mode Tabs (SlidingSegmentedControl) + IA + + Perso
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 2, 14, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: SlidingSegmentedControl(
                        labels: const ['Recherche', 'Recettes', 'Ajout libre'],
                        selectedIndex: _tabIndex,
                        height: 44,
                        borderRadius: 22,
                        fontSize: 12,
                        onChanged: (idx) => setState(() {
                          _suppressInitialAutoFocus = true;
                          _tabIndex = idx;
                        }),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _AiEstimateActionButton(
                      onTap: _openMealAiEstimate,
                    ),
                    const SizedBox(width: 8),
                    Tooltip(
                      message: 'Créer un aliment perso',
                      child: PressableScale(
                        onTap: _openCreateCustomFoodDialog,
                        scale: 0.94,
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.08),
                              width: 1,
                            ),
                          ),
                          child: const Icon(
                            LucideIcons.plus,
                            size: 19,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Main Scrollable Body (OLED Dashboard-matched section cards)
              Expanded(
                child: AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 200),
                  switchInCurve: Curves.easeOutCubic,
                  child: switch (_tabIndex) {
                    0 => KeyedSubtree(
                        key: const ValueKey<int>(0),
                        child: _buildSearchOrSuggestionsTab(
                          suggestionsAsync: suggestionsAsync,
                          basket: basket,
                        ),
                      ),
                    1 => KeyedSubtree(
                        key: const ValueKey<int>(1),
                        child: _buildRecipesTab(recipesAsync, basket),
                      ),
                    _ => KeyedSubtree(
                        key: const ValueKey<int>(2),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: _buildQuickAddTab(),
                        ),
                      ),
                  },
                ),
              ),

              // Fixed Bottom Action Bar (Edge-to-Edge Gesture Safe + OLED Black)
              Container(
                padding: EdgeInsets.fromLTRB(
                  14,
                  10,
                  14,
                  computeEdgeToEdgeBottomPadding(
                    context,
                    closedExtra: 16,
                    minClosedPadding: 26,
                    keyboardExtra: 10,
                  ),
                ),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  border: Border(
                    top: BorderSide(
                      color: Colors.white.withValues(alpha: 0.07),
                      width: 1,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        focusNode: _searchFocusNode,
                        autofocus: widget.autoFocusSearch &&
                            !widget.openScannerDirectly &&
                            _tabIndex == 0,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: 'Rechercher un aliment...',
                          filled: true,
                          fillColor: AppColors.surface,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(999),
                            borderSide: BorderSide(
                              color: Colors.white.withValues(alpha: 0.08),
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(999),
                            borderSide: BorderSide(
                              color: Colors.white.withValues(alpha: 0.08),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(999),
                            borderSide: const BorderSide(
                              color: AppColors.calories,
                              width: 1.5,
                            ),
                          ),
                          prefixIcon: const Icon(LucideIcons.search, size: 17),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_searchController.text.isNotEmpty)
                                IconButton(
                                  tooltip: 'Effacer',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () {
                                    _searchController.clear();
                                    _onSearchQueryChanged('');
                                  },
                                  icon: const Icon(LucideIcons.x, size: 16),
                                ),
                              IconButton(
                                tooltip: 'Scanner un code-barres',
                                visualDensity: VisualDensity.compact,
                                onPressed: _openBarcodeScanner,
                                icon: const Icon(
                                  Icons.qr_code_scanner_rounded,
                                  size: 19,
                                  color: AppColors.calories,
                                ),
                              ),
                            ],
                          ),
                        ),
                        onChanged: _onSearchQueryChanged,
                      ),
                    ),
                    const SizedBox(width: 10),
                    _BasketSubmitButton(onSubmit: _submitBasket),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGroupedRow(GroupedFoodItemModel item, FoodBasketState basket) {
    final qty = item.defaultQuantityG;
    final count = item.isQuickAdd
        ? basket.countFor(quickName: item.name)
        : (item.isRecipe
            ? basket.countFor(recipeId: item.id)
            : basket.countFor(foodId: item.id));
    return FoodSearchResultRow(
      key: ValueKey<String>('${item.itemType}_${item.id}'),
      name: item.name,
      brand: item.brand,
      stores: item.stores,
      source: item.source,
      category: item.category,
      quantityG: qty,
      customQuantityText: item.isQuickAdd
          ? 'Ajout libre'
          : (item.isRecipe && item.servingWeightG != null
              ? formatRecipeUnitSubtitle(qty, item.servingWeightG)
              : (item.hasServing
                  ? formatFoodQuantityDisplay(
                      qty,
                      item.servingSizeG,
                      item.servingLabel,
                      compact: true,
                    )
                  : null)),
      kcal: item.previewKcal,
      proteinG: item.previewProteinG,
      fatG: item.previewFatG,
      carbsG: item.previewCarbsG,
      basketCount: count,
      onQuickAdd: () {
        if (item.isQuickAdd) {
          ref.read(foodBasketProvider.notifier).addQuickAdd(
                name: item.name,
                kcal: item.previewKcal,
                proteinG: item.previewProteinG,
                fatG: item.previewFatG,
                carbsG: item.previewCarbsG,
              );
        } else {
          ref
              .read(foodBasketProvider.notifier)
              .addFood(item.toFoodModel(), quantityG: qty);
        }
      },
      onTapRow: () async {
        if (item.isQuickAdd) {
          setState(() {
            _quickNameController.text = item.name;
            _quickKcalController.text = item.previewKcal
                .toStringAsFixed(item.previewKcal % 1 == 0 ? 0 : 1);
            _quickProteinController.text = item.previewProteinG
                .toStringAsFixed(item.previewProteinG % 1 == 0 ? 0 : 1);
            _quickFatController.text = item.previewFatG
                .toStringAsFixed(item.previewFatG % 1 == 0 ? 0 : 1);
            _quickCarbsController.text = item.previewCarbsG
                .toStringAsFixed(item.previewCarbsG % 1 == 0 ? 0 : 1);
            _tabIndex = 2;
          });
        } else if (item.isRecipe) {
          final detail =
              await ref.read(recipeRepositoryProvider).getRecipe(item.id);
          if (!mounted) return;
          await _openQuantitySheet(
            recipe: detail,
            initialQuantityG: qty,
          );
        } else {
          await _openQuantitySheet(
            food: item.toFoodModel(),
            initialQuantityG: qty,
            defaultToPortions: item.lastQuantityG == null && item.hasServing,
          );
        }
      },
    );
  }

  Widget _buildSearchOrSuggestionsTab({
    required AsyncValue<FoodSuggestionsResponseModel> suggestionsAsync,
    required FoodBasketState basket,
  }) {
    final query = _searchController.text.trim();
    if (query.isNotEmpty) {
      if (query.length < 2) {
        return const Center(
          child: Text(
            'Tapez au moins 2 caractères pour rechercher...',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
          ),
        );
      }

      final hasAnyResult = _historySection.items.isNotEmpty ||
          _customSection.items.isNotEmpty ||
          _commonSection.items.isNotEmpty ||
          _offSection.items.isNotEmpty;

      if (_loadingLocal && !hasAnyResult) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          children: const [
            SkeletonPulseBox(height: 50, borderRadius: 10),
            SizedBox(height: 8),
            SkeletonPulseBox(height: 50, borderRadius: 10),
            SizedBox(height: 8),
            SkeletonPulseBox(height: 50, borderRadius: 10),
          ],
        );
      }

      if (!_loadingLocal && !_loadingOff && !hasAnyResult) {
        return const Center(
          child: Text(
            'Aucun aliment trouvé pour cette recherche.',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        );
      }

      void toggle(String key) {
        setState(() {
          if (_expandedSections.contains(key)) {
            _expandedSections.remove(key);
          } else {
            _expandedSections.add(key);
          }
        });
      }

      return ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          GroupedSearchSectionWidget<GroupedFoodItemModel>(
            title: 'Historique',
            items: _historySection.items,
            expanded: _expandedSections.contains('history'),
            onToggleExpanded: () => toggle('history'),
            itemBuilder: (_, item) => _buildGroupedRow(item, basket),
          ),
          GroupedSearchSectionWidget<GroupedFoodItemModel>(
            title: 'Perso & Recettes',
            items: _customSection.items,
            expanded: _expandedSections.contains('custom'),
            onToggleExpanded: () => toggle('custom'),
            itemBuilder: (_, item) => _buildGroupedRow(item, basket),
          ),
          GroupedSearchSectionWidget<GroupedFoodItemModel>(
            title: 'Communs (Ciqual)',
            items: _commonSection.items,
            expanded: _expandedSections.contains('common'),
            onToggleExpanded: () => toggle('common'),
            itemBuilder: (_, item) => _buildGroupedRow(item, basket),
          ),
          GroupedSearchSectionWidget<GroupedFoodItemModel>(
            title: 'Open Food Facts',
            items: _offSection.items,
            expanded: _expandedSections.contains('off'),
            onToggleExpanded: () => toggle('off'),
            isLoading: _loadingOff,
            itemBuilder: (_, item) => _buildGroupedRow(item, basket),
          ),
        ],
      );
    }

    // Empty search query: Habituels (max 5) + Récents only (stale-while-revalidate).
    return suggestionsAsync.when(
      skipLoadingOnRefresh: true,
      skipLoadingOnReload: true,
      loading: () => ListView(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        children: const [
          SkeletonPulseBox(height: 50, borderRadius: 10),
          SizedBox(height: 8),
          SkeletonPulseBox(height: 50, borderRadius: 10),
          SizedBox(height: 8),
          SkeletonPulseBox(height: 50, borderRadius: 10),
        ],
      ),
      error: (e, _) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Impossible de charger les suggestions : $e',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: () =>
                  ref.invalidate(foodSuggestionsProvider(basket.targetHour)),
              child: const Text('Réessayer'),
            ),
          ],
        ),
      ),
      data: (suggestions) {
        if (suggestions.timePicks.isEmpty && suggestions.recentFoods.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.border),
                    ),
                    child: const Icon(
                      LucideIcons.utensils,
                      size: 26,
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Recherchez, scannez ou créez un aliment. Vos aliments récents et habitudes horaires apparaîtront automatiquement ici.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        final hourLabel =
            '${basket.targetHour.toString().padLeft(2, '0')}:00';
        return ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            if (suggestions.timePicks.isNotEmpty) ...[
              _SectionTitle('Habituels • $hourLabel'),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 14),
                clipBehavior: Clip.antiAlias,
                decoration: AppTheme.matteCardDecoration(borderRadius: 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: _buildSuggestionRows(
                    suggestions.timePicks.take(5).toList(),
                    basket,
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ],
            if (suggestions.recentFoods.isNotEmpty) ...[
              const _SectionTitle('Récents'),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 14),
                clipBehavior: Clip.antiAlias,
                decoration: AppTheme.matteCardDecoration(borderRadius: 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: _buildSuggestionRows(
                    suggestions.recentFoods,
                    basket,
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  List<Widget> _buildSuggestionRows(
    List<FoodSuggestionItemModel> items,
    FoodBasketState basket,
  ) {
    final widgets = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (i > 0) widgets.add(kCompactFoodDivider);
      final count = item.isQuickAdd
          ? basket.countFor(quickName: item.name)
          : (item.isRecipe
              ? basket.countFor(recipeId: item.id)
              : basket.countFor(foodId: item.id));
      widgets.add(
        FoodSearchResultRow(
          name: item.name,
          brand: item.brand,
          stores: item.stores,
          source: item.source,
          category: item.category,
          quantityG: item.lastQuantityG,
          customQuantityText: item.isQuickAdd
              ? 'Ajout libre'
              : (item.isRecipe && item.servingWeightG != null
                  ? formatRecipeUnitSubtitle(
                      item.lastQuantityG, item.servingWeightG)
                  : ((item.servingSizeG != null && item.servingSizeG! > 0)
                      ? formatFoodQuantityDisplay(
                          item.lastQuantityG,
                          item.servingSizeG,
                          item.servingLabel,
                          compact: true,
                        )
                      : null)),
          kcal: item.previewKcal,
          proteinG: item.previewProteinG,
          fatG: item.previewFatG,
          carbsG: item.previewCarbsG,
          basketCount: count,
          onQuickAdd: () {
            ref.read(foodBasketProvider.notifier).addSuggestion(item);
          },
          onTapRow: () async {
            if (item.isQuickAdd) {
              setState(() {
                _quickNameController.text = item.name;
                _quickWeightController.text = item.lastQuantityG > 0
                    ? item.lastQuantityG.toStringAsFixed(
                        item.lastQuantityG % 1 == 0 ? 0 : 1,
                      )
                    : '';
                _quickKcalController.text =
                    item.previewKcal.toStringAsFixed(item.previewKcal % 1 == 0 ? 0 : 1);
                _quickProteinController.text =
                    item.previewProteinG.toStringAsFixed(item.previewProteinG % 1 == 0 ? 0 : 1);
                _quickFatController.text =
                    item.previewFatG.toStringAsFixed(item.previewFatG % 1 == 0 ? 0 : 1);
                _quickCarbsController.text =
                    item.previewCarbsG.toStringAsFixed(item.previewCarbsG % 1 == 0 ? 0 : 1);
                _tabIndex = 2;
              });
            } else if (item.isRecipe) {
              final detail =
                  await ref.read(recipeRepositoryProvider).getRecipe(item.id);
              if (!mounted) return;
              await _openQuantitySheet(
                recipe: RecipeSummaryModel(
                  id: detail.id,
                  name: detail.name,
                  description: detail.description,
                  totalWeightG: detail.totalWeightG,
                  servingsCount: detail.servingsCount,
                  kcalPer100g: detail.kcalPer100g,
                  proteinPer100g: detail.proteinPer100g,
                  fatPer100g: detail.fatPer100g,
                  carbsPer100g: detail.carbsPer100g,
                  isShared: detail.isShared,
                ),
                initialQuantityG: item.lastQuantityG,
              );
            } else {
              await _openQuantitySheet(
                food: item.toFoodModel(),
                initialQuantityG: item.lastQuantityG,
              );
            }
          },
        ),
      );
    }
    return widgets;
  }

  Widget _buildRecipesTab(
    AsyncValue<List<RecipeSummaryModel>> recipesAsync,
    FoodBasketState basket,
  ) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 10, 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton.icon(
                onPressed: () async {
                  final imported = await showRecipeImportSheet(context);
                  if (imported == null || !mounted) return;
                  final draft = recipeImportToEditorDraft(imported);
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => RecipeEditorScreen(initialDraft: draft),
                    ),
                  );
                  ref.invalidate(recipesListProvider);
                },
                style: TextButton.styleFrom(
                  foregroundColor: kAiAccentCyan,
                ),
                icon: const Icon(LucideIcons.sparkles, size: 15),
                label: const Text(
                  'Importer IA',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 4),
              TextButton.icon(
                onPressed: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const RecipeEditorScreen(),
                    ),
                  );
                  ref.invalidate(recipesListProvider);
                },
                icon: const Icon(LucideIcons.chefHat, size: 16),
                label: const Text('Nouvelle recette'),
              ),
            ],
          ),
        ),
        Expanded(
          child: recipesAsync.when(
            loading: () => ListView(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
              children: const [
                ShimmerBox(height: 58, borderRadius: 14),
                SizedBox(height: 8),
                ShimmerBox(height: 58, borderRadius: 14),
                SizedBox(height: 8),
                ShimmerBox(height: 58, borderRadius: 14),
                SizedBox(height: 8),
                ShimmerBox(height: 58, borderRadius: 14),
              ],
            ),
            error: (e, _) => Center(child: Text('Erreur : $e')),
            data: (recipes) {
              if (recipes.isEmpty) {
                return const Center(
                  child: Text(
                    'Aucune recette partagée pour le moment.',
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                );
              }
              return ListView(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
                children: [
                  Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: AppTheme.matteCardDecoration(borderRadius: 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var index = 0; index < recipes.length; index++) ...[
                          if (index > 0) kCompactFoodDivider,
                          Builder(
                            builder: (context) {
                              final recipe = recipes[index];
                              final defaultQty =
                                  recipe.resolvedServingWeightG ?? 100.0;
                              final factor = defaultQty / 100.0;
                              final count =
                                  basket.countFor(recipeId: recipe.id);
                              return FoodSearchResultRow(
                                name: recipe.name,
                                brand: null,
                                stores: null,
                                source: 'recipe',
                                quantityG: defaultQty,
                                customQuantityText: recipe.hasServings
                                    ? formatRecipeUnitSubtitle(
                                        defaultQty,
                                        recipe.resolvedServingWeightG,
                                      )
                                    : null,
                                kcal: recipe.kcalPer100g * factor,
                                proteinG: recipe.proteinPer100g * factor,
                                fatG: recipe.fatPer100g * factor,
                                carbsG: recipe.carbsPer100g * factor,
                                basketCount: count,
                                trailingExtra: IconButton(
                                  visualDensity: VisualDensity.compact,
                                  icon: const Icon(LucideIcons.pencil, size: 15),
                                  onPressed: () async {
                                    await Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => RecipeEditorScreen(
                                          existingRecipeId: recipe.id,
                                        ),
                                      ),
                                    );
                                    ref.invalidate(recipesListProvider);
                                  },
                                ),
                                onQuickAdd: () {
                                  ref
                                      .read(foodBasketProvider.notifier)
                                      .addRecipe(
                                        recipe,
                                        quantityG: defaultQty,
                                      );
                                },
                                onTapRow: () => _openQuantitySheet(
                                  recipe: recipe,
                                  initialQuantityG: defaultQty,
                                ),
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildQuickAddTab() {
    final profile = ref.watch(profileProvider).valueOrNull;
    final canShareHousehold = profile?.canShareWithHousehold ?? false;
    final targetHour = ref.watch(
      foodBasketProvider.select((b) => b.targetHour),
    );
    final now = DateTime.now();
    final isToday = widget.targetDate.year == now.year &&
        widget.targetDate.month == now.month &&
        widget.targetDate.day == now.day;
    final dateStr = isToday
        ? 'Aujourd’hui'
        : DateFormat('d MMM', 'fr_FR').format(widget.targetDate);
    final timeStr = '${targetHour.toString().padLeft(2, '0')}:00';

    return ListView(
      padding: const EdgeInsets.only(top: 6, bottom: 16),
      children: [
        TextField(
          controller: _quickNameController,
          decoration: const InputDecoration(
            labelText: 'Nom (ex. Repas restaurant)',
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: TextField(
                controller: _quickKcalController,
                focusNode: _quickKcalFocusNode,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Calories (kcal)',
                  labelStyle: const TextStyle(color: AppColors.calories),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide:
                        const BorderSide(color: AppColors.calories, width: 1.5),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: TextField(
                controller: _quickWeightController,
                focusNode: _quickWeightFocusNode,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Poids (g)',
                  hintText: 'Optionnel',
                  suffixText: 'g',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _quickProteinController,
                focusNode: _quickProteinFocusNode,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Protéines (g)',
                  labelStyle: const TextStyle(color: AppColors.protein),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide:
                        const BorderSide(color: AppColors.protein, width: 1.5),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _quickFatController,
                focusNode: _quickFatFocusNode,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Lipides (g)',
                  labelStyle: const TextStyle(color: AppColors.fat),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide:
                        const BorderSide(color: AppColors.fat, width: 1.5),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _quickCarbsController,
                focusNode: _quickCarbsFocusNode,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Glucides (g)',
                  labelStyle: const TextStyle(color: AppColors.carbs),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide:
                        const BorderSide(color: AppColors.carbs, width: 1.5),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (canShareHousehold) ...[
          const SizedBox(height: 14),
          Row(
            children: [
              InkWell(
                onTap: () => _pickTargetHour(targetHour),
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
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
                    shareWithHousehold: _quickShareWithHousehold,
                    onChanged: (val) =>
                        setState(() => _quickShareWithHousehold = val),
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _submittingQuick
                    ? null
                    : () => _submitQuickAddToBasket(logAlone: true),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  side: const BorderSide(color: AppColors.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(LucideIcons.zap, size: 16),
                label: const Text('Logger seul'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: ElevatedButton.icon(
                onPressed: _submittingQuick
                    ? null
                    : () => _submitQuickAddToBasket(logAlone: false),
                icon: const Icon(LucideIcons.plus, size: 18),
                label: const Text('Ajouter au panier'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _AiEstimateActionButton extends StatelessWidget {
  const _AiEstimateActionButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Estimation IA (texte ou photo)',
      child: PressableScale(
        onTap: onTap,
        scale: 0.94,
        haptic: true,
        borderRadius: BorderRadius.circular(22),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.surface,
            gradient: LinearGradient(
              colors: [
                kAiAccentIndigo.withValues(alpha: 0.22),
                kAiAccentCyan.withValues(alpha: 0.16),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: kAiAccentIndigo.withValues(alpha: 0.55),
              width: 1,
            ),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.auto_awesome,
                size: 15,
                color: Color(0xFFA5B4FC),
              ),
              SizedBox(width: 5),
              Text(
                'IA',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.3,
                  color: Color(0xFFE0E7FF),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Strictly fixed width for the Food Logger plate/basket toggle pill so the
/// floating corner counter badge never widens the button or squeezes the kcal gauge.
const double kFoodLoggerPlateButtonWidth = 44.0;

/// Compact top header bar for [FoodLoggerSheet] with strictly fixed-width
/// surrounding controls (`X`, hour, optional `Moi`/`Foyer` pill, and plate toggle
/// with floating corner badge) so the middle calorie gauge keeps 100 % constant
/// readable width regardless of household mode or basket item count.
class FoodLoggerHeaderBar extends ConsumerWidget {
  const FoodLoggerHeaderBar({
    super.key,
    required this.alreadyLoggedKcal,
    required this.dayCalorieTarget,
    required this.basketExpanded,
    required this.onClose,
    required this.onPickTargetHour,
    required this.onToggleBasketExpanded,
  });

  final double alreadyLoggedKcal;
  final double dayCalorieTarget;
  final bool basketExpanded;
  final VoidCallback onClose;
  final ValueChanged<int> onPickTargetHour;
  final VoidCallback onToggleBasketExpanded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final targetHour = ref.watch(
      foodBasketProvider.select((b) => b.targetHour),
    );
    final shareWithHousehold = ref.watch(
      foodBasketProvider.select((b) => b.shareWithHousehold),
    );
    final canShareHousehold =
        ref.watch(profileProvider).valueOrNull?.canShareWithHousehold ?? false;

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 14, 10, 8),
      child: Row(
        children: [
          // Close X pill (fixed 38 x 38 circle)
          _HeaderPillButton(
            width: 38,
            padding: EdgeInsets.zero,
            onTap: onClose,
            child: const Icon(
              LucideIcons.x,
              size: 17,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(width: 6),
          // Hour selector pill (compact horizontal padding)
          _HeaderPillButton(
            padding: const EdgeInsets.symmetric(horizontal: 7),
            onTap: () => onPickTargetHour(targetHour),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  LucideIcons.clock,
                  size: 13.5,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(width: 3.5),
                Text(
                  '${targetHour.toString().padLeft(2, '0')}:00',
                  style: AppTheme.numericStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          if (canShareHousehold) ...[
            const SizedBox(width: 6),
            HouseholdSharePill(
              compact: true,
              shareWithHousehold: shareWithHousehold,
              onChanged: (val) => ref
                  .read(foodBasketProvider.notifier)
                  .setShareWithHousehold(val),
            ),
          ],
          const SizedBox(width: 6),
          // Live Calorie Gauge pill (isolated with .select, gets max readable width)
          Expanded(
            child: Consumer(
              builder: (context, ref, _) {
                final basketKcal = ref.watch(
                  foodBasketProvider.select((b) => b.totalKcal),
                );
                final basketCount = ref.watch(
                  foodBasketProvider.select((b) => b.itemCount),
                );
                final projected = alreadyLoggedKcal + basketKcal;
                final safeT =
                    dayCalorieTarget <= 0 ? 2000.0 : dayCalorieTarget;
                final ratio = (projected / safeT).clamp(0.0, 1.0);
                return Container(
                  key: const ValueKey<String>('food_logger_calorie_gauge'),
                  height: 38,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: basketCount > 0
                          ? AppColors.calories.withValues(alpha: 0.65)
                          : Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: AnimatedNumberText(
                          value: projected,
                          duration: const Duration(milliseconds: 350),
                          curve: Curves.easeOutCubic,
                          formatter: (v) =>
                              '${v.round()} / ${safeT.round()} kcal',
                          style: AppTheme.numericStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      AnimatedMacroBar(
                        value: ratio,
                        begin: null,
                        color: AppColors.calories,
                        minHeight: 3.5,
                        duration: const Duration(milliseconds: 350),
                        curve: Curves.easeOutCubic,
                        backgroundColor: Colors.white.withValues(alpha: 0.08),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: 6),
          // Fixed-width Plate / Basket toggle pill with floating corner counter badge
          Consumer(
            builder: (context, ref, _) {
              final itemCount = ref.watch(
                foodBasketProvider.select((b) => b.itemCount),
              );
              final disableAnim = MediaQuery.disableAnimationsOf(context);
              return SizedBox(
                key: const ValueKey<String>('food_logger_plate_button'),
                width: kFoodLoggerPlateButtonWidth,
                height: 38,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    _HeaderPillButton(
                      width: kFoodLoggerPlateButtonWidth,
                      padding: EdgeInsets.zero,
                      highlighted: itemCount > 0 || basketExpanded,
                      onTap: onToggleBasketExpanded,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            LucideIcons.utensils,
                            size: 15,
                            color: itemCount > 0
                                ? AppColors.calories
                                : AppColors.textSecondary,
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            basketExpanded
                                ? LucideIcons.chevronUp
                                : LucideIcons.chevronDown,
                            size: 13,
                            color: AppColors.textSecondary,
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      top: -5,
                      right: -4,
                      child: IgnorePointer(
                        child: AnimatedSwitcher(
                          duration: disableAnim
                              ? Duration.zero
                              : const Duration(milliseconds: 180),
                          switchInCurve: Curves.easeOutBack,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, anim) => ScaleTransition(
                            scale: anim,
                            child: FadeTransition(
                              opacity: anim,
                              child: child,
                            ),
                          ),
                          child: itemCount > 0
                              ? Container(
                                  key: ValueKey<int>(itemCount),
                                  constraints: const BoxConstraints(
                                    minWidth: 18,
                                    minHeight: 18,
                                  ),
                                  padding: EdgeInsets.symmetric(
                                    horizontal: itemCount >= 10 ? 5 : 4,
                                  ),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF4ADE80),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: AppColors.background,
                                      width: 1.5,
                                    ),
                                  ),
                                  child: Text(
                                    '$itemCount',
                                    textAlign: TextAlign.center,
                                    style: AppTheme.numericStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: const Color(0xFF0B0D13),
                                    ).copyWith(height: 1.0),
                                  ),
                                )
                              : const SizedBox.shrink(
                                  key: ValueKey<String>('plate_badge_hidden'),
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _HeaderPillButton extends StatelessWidget {
  const _HeaderPillButton({
    required this.child,
    required this.onTap,
    this.highlighted = false,
    this.width,
    this.padding = const EdgeInsets.symmetric(horizontal: 11),
  });

  final Widget child;
  final VoidCallback onTap;
  final bool highlighted;
  final double? width;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: onTap,
      scale: 0.95,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        width: width,
        height: 38,
        padding: padding,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: highlighted
                ? AppColors.calories
                : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: child,
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.1,
          color: AppColors.textPrimary,
        ),
      ),
    );
  }
}

class _BasketDrawer extends StatelessWidget {
  const _BasketDrawer({
    required this.basket,
    required this.onEditItem,
    required this.onRemoveItem,
    required this.onClear,
  });

  final FoodBasketState basket;
  final ValueChanged<BasketItem> onEditItem;
  final ValueChanged<String> onRemoveItem;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      padding: const EdgeInsets.all(12),
      constraints: const BoxConstraints(maxHeight: 250),
      decoration: AppTheme.matteCardDecoration(borderRadius: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  children: [
                    Text(
                      '${basket.totalKcal.round()} kcal',
                      style: AppTheme.numericStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: AppColors.calories,
                      ),
                    ),
                    Text(
                      '${basket.totalProteinG.round()} P',
                      style: AppTheme.numericStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.protein,
                      ),
                    ),
                    Text(
                      '${basket.totalFatG.round()} L',
                      style: AppTheme.numericStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.fat,
                      ),
                    ),
                    Text(
                      '${basket.totalCarbsG.round()} G',
                      style: AppTheme.numericStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.carbs,
                      ),
                    ),
                  ],
                ),
              ),
              if (basket.items.isNotEmpty)
                TextButton(
                  onPressed: onClear,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: AppColors.error,
                  ),
                  child: const Text('Vider', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
          const Divider(height: 12),
          if (basket.items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text(
                'Votre panier est vide. Appuyez sur + pour ajouter des aliments.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textMuted, fontSize: 12),
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: basket.items.length,
                separatorBuilder: (_, __) => const Divider(height: 10),
                itemBuilder: (_, idx) {
                  final item = basket.items[idx];
                  final qtyStr = item.isQuickAdd
                      ? (item.quantityG > 1.0
                          ? '${formatFrNumber(item.quantityG, decimals: 1)} g · Ajout libre'
                          : 'Ajout libre')
                      : (item.isRecipe && item.recipeServingWeightG != null
                          ? formatRecipeUnitSubtitle(
                              item.quantityG, item.recipeServingWeightG)
                          : formatFoodQuantityDisplay(
                              item.quantityG,
                              item.servingSizeG,
                              item.servingLabel,
                              compact: true,
                            ));
                  return Dismissible(
                    key: ValueKey(item.localId),
                    direction: DismissDirection.endToStart,
                    onDismissed: (_) => onRemoveItem(item.localId),
                    background: Container(
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 12),
                      decoration: BoxDecoration(
                        color: AppColors.error.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        LucideIcons.trash2,
                        size: 16,
                        color: AppColors.error,
                      ),
                    ),
                    child: InkWell(
                      onTap: () => onEditItem(item),
                      child: Row(
                        children: [
                          FoodCategoryAvatar(
                            name: item.name,
                            source: item.source ??
                                (item.itemType == 'recipe' ? 'recipe' : null),
                            category: item.category,
                            size: 34,
                            borderRadius: 9,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  '$qtyStr · ${item.kcal.round()} kcal',
                                  style: AppTheme.numericStyle(
                                    fontSize: 11,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            onPressed: () => onRemoveItem(item.localId),
                            icon: const Icon(
                              LucideIcons.trash2,
                              size: 15,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _BasketSubmitButton extends ConsumerStatefulWidget {
  const _BasketSubmitButton({required this.onSubmit});

  final VoidCallback onSubmit;

  @override
  ConsumerState<_BasketSubmitButton> createState() =>
      _BasketSubmitButtonState();
}

class _BasketSubmitButtonState extends ConsumerState<_BasketSubmitButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _bounceController;
  late final Animation<double> _bounceScale;

  @override
  void initState() {
    super.initState();
    _bounceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _bounceScale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 1.07)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 42,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.07, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 58,
      ),
    ]).animate(_bounceController);
  }

  @override
  void dispose() {
    _bounceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final itemCount = ref.watch(
      foodBasketProvider.select((b) => b.itemCount),
    );
    final isSubmitting = ref.watch(
      foodBasketProvider.select((b) => b.isSubmitting),
    );
    final disableAnim = MediaQuery.disableAnimationsOf(context);

    ref.listen<int>(
      foodBasketProvider.select((b) => b.itemCount),
      (previous, next) {
        if (previous != null && next > previous) {
          if (!disableAnim) {
            _bounceController.forward(from: 0.0);
          }
        }
      },
    );

    final isActive = itemCount > 0 && !isSubmitting;

    return ScaleTransition(
      scale: disableAnim ? const AlwaysStoppedAnimation(1.0) : _bounceScale,
      child: AnimatedContainer(
        duration: disableAnim
            ? Duration.zero
            : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          boxShadow: isActive
              ? [
                  BoxShadow(
                    color: Colors.white.withValues(alpha: 0.14),
                    blurRadius: 12,
                    spreadRadius: 0,
                  ),
                ]
              : const [],
        ),
        child: ElevatedButton(
          onPressed: itemCount == 0 || isSubmitting ? null : widget.onSubmit,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFF8FAFC),
            foregroundColor: AppColors.background,
            disabledBackgroundColor: AppColors.surface,
            disabledForegroundColor: AppColors.textMuted,
            minimumSize: const Size(106, 44),
            padding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 11,
            ),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(999),
              side: isActive
                  ? BorderSide.none
                  : BorderSide(
                      color: Colors.white.withValues(alpha: 0.08),
                      width: 1,
                    ),
            ),
          ),
          child: isSubmitting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.background,
                  ),
                )
              : ClipRect(
                  child: AnimatedSwitcher(
                    duration: disableAnim
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, anim) => SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.45),
                        end: Offset.zero,
                      ).animate(anim),
                      child: FadeTransition(
                        opacity: anim,
                        child: child,
                      ),
                    ),
                    child: Text(
                      itemCount > 0 ? 'Logger ($itemCount)' : 'Logger',
                      key: ValueKey<int>(itemCount),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
