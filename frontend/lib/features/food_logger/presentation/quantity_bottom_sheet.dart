import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/analytics/providers/analytics_provider.dart';
import 'package:malvifactor/features/dashboard/providers/dashboard_provider.dart';
import 'package:malvifactor/features/food_logger/data/food_repository.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/food_search_widgets.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/household_share_pill.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/recipe_portion_input.dart';
import 'package:malvifactor/features/food_logger/providers/food_basket_provider.dart';
import 'package:malvifactor/features/journal/presentation/journal_screen.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';
import 'package:malvifactor/features/recipes/data/recipe_repository.dart';

enum QuantitySheetOutcome { addedToBasket, loggedSingle }

class QuantityBottomSheet extends ConsumerStatefulWidget {
  const QuantityBottomSheet({
    super.key,
    required this.targetDate,
    this.initialTime,
    this.initialQuantityG,
    this.defaultToPortions = false,
    this.food,
    this.recipe,
  }) : assert(food != null || recipe != null);

  final DateTime targetDate;
  final TimeOfDay? initialTime;
  final double? initialQuantityG;
  final bool defaultToPortions;
  final FoodModel? food;
  final RecipeSummaryModel? recipe;

  @override
  ConsumerState<QuantityBottomSheet> createState() =>
      _QuantityBottomSheetState();
}

class _QuantityBottomSheetState extends ConsumerState<QuantityBottomSheet> {
  late TimeOfDay _selectedTime;
  FoodModel? _food;
  double _quantityG = 100.0;
  bool _isSubmitting = false;
  bool _shareWithHousehold = false;

  @override
  void initState() {
    super.initState();
    _food = widget.food;
    final initialQty = widget.initialQuantityG ??
        widget.recipe?.resolvedServingWeightG ??
        _food?.defaultQuantityG ??
        100.0;
    _quantityG = initialQty > 0 ? initialQty : 100.0;
    _selectedTime = widget.initialTime ?? TimeOfDay.now();
  }

  String get _title => _food?.name ?? widget.recipe!.name;
  String? get _subtitle {
    if (_food != null) {
      final parts = <String>[
        if (_food!.brand != null && _food!.brand!.isNotEmpty) _food!.brand!,
        if (_food!.stores != null && _food!.stores!.isNotEmpty) _food!.stores!,
      ];
      return parts.isEmpty ? null : parts.join(' · ');
    }
    final recipe = widget.recipe!;
    if (recipe.hasServings) {
      final portionsStr =
          '${formatFrNumber(recipe.servingsCount, decimals: 1)} ${formatPortionsWord(recipe.servingsCount)}';
      return 'Recette partagée · $portionsStr (${formatGramsText(recipe.totalWeightG)} au total)';
    }
    return 'Recette partagée';
  }

  double get _kcal100 => _food?.kcalPer100g ?? widget.recipe!.kcalPer100g;
  double get _protein100 =>
      _food?.proteinPer100g ?? widget.recipe!.proteinPer100g;
  double get _fat100 => _food?.fatPer100g ?? widget.recipe!.fatPer100g;
  double get _carbs100 => _food?.carbsPer100g ?? widget.recipe!.carbsPer100g;

  String get _sourceTag => _food?.source ?? 'recipe';

  Future<bool> _saveFoodServing(double? sizeG, String? label) async {
    final food = _food;
    if (food == null || food.isRecipe) return false;
    final updated = await ref.read(foodRepositoryProvider).updateFoodServing(
          foodId: food.id,
          servingSizeG: sizeG,
          servingLabel: label,
        );
    if (!mounted) return true;
    setState(() {
      _food = food.copyWithServing(
        servingSizeG: updated.servingSizeG,
        servingLabel: updated.servingLabel,
      );
    });
    ref.read(foodBasketProvider.notifier).updateFoodServingInBasket(
          food.id,
          servingSizeG: updated.servingSizeG,
          servingLabel: updated.servingLabel,
        );
    ref.invalidate(foodSuggestionsProvider);
    ref.invalidate(customFoodsProvider);
    return true;
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      useRootNavigator: true,
      initialTime: _selectedTime,
    );
    if (picked != null) {
      setState(() => _selectedTime = picked);
    }
  }

  void _addToBasket() {
    if (_quantityG <= 0) return;
    final notifier = ref.read(foodBasketProvider.notifier);
    if (_selectedTime.hour != ref.read(foodBasketProvider).targetHour) {
      notifier.setTargetHour(_selectedTime.hour);
    }
    if (_shareWithHousehold) {
      notifier.setShareWithHousehold(true);
    }
    if (_food != null) {
      notifier.addFood(_food!, quantityG: _quantityG);
    } else if (widget.recipe != null) {
      notifier.addRecipe(widget.recipe!, quantityG: _quantityG);
    }
    setState(() => _shareWithHousehold = false);
    Navigator.of(context).pop(QuantitySheetOutcome.addedToBasket);
  }

  Future<void> _submitSingle() async {
    if (_quantityG <= 0) return;
    final shouldShare = _shareWithHousehold;
    setState(() => _isSubmitting = true);
    try {
      final repo = ref.read(foodRepositoryProvider);
      final List<String> sharedNames;
      if (_food != null) {
        sharedNames = await repo.logFood(
          loggedDate: widget.targetDate,
          loggedTime: _selectedTime,
          foodId: _food!.id,
          quantityG: _quantityG,
          shareWithHousehold: shouldShare,
        );
      } else {
        sharedNames = await repo.logRecipe(
          loggedDate: widget.targetDate,
          loggedTime: _selectedTime,
          recipeId: widget.recipe!.id,
          quantityG: _quantityG,
          shareWithHousehold: shouldShare,
        );
      }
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
      setState(() => _shareWithHousehold = false);
      if (sharedNames.isNotEmpty) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(formatHouseholdAddedMessage(sharedNames)),
            backgroundColor: AppColors.success,
          ),
        );
      }
      Navigator.of(context).pop(QuantitySheetOutcome.loggedSingle);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erreur lors de l’ajout : $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(profileProvider).valueOrNull;
    final canShareHousehold = profile?.canShareWithHousehold ?? false;
    final factor = _quantityG / 100.0;
    final kcal = _kcal100 * factor;
    final protein = _protein100 * factor;
    final fat = _fat100 * factor;
    final carbs = _carbs100 * factor;
    final timeStr =
        '${_selectedTime.hour.toString().padLeft(2, '0')}:${_selectedTime.minute.toString().padLeft(2, '0')}';
    final now = DateTime.now();
    final isToday = widget.targetDate.year == now.year &&
        widget.targetDate.month == now.month &&
        widget.targetDate.day == now.day;
    final dateStr = isToday
        ? 'Aujourd’hui'
        : DateFormat('d MMM', 'fr_FR').format(widget.targetDate);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        computeEdgeToEdgeBottomPadding(
          context,
          closedExtra: 18,
          minClosedPadding: 28,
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
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  _title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FoodSourceBadge(source: _sourceTag),
            ],
          ),
          if (_subtitle != null && _subtitle!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              _subtitle!,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _LiveMacro(
                      label: 'Calories',
                      value: '${kcal.round()}',
                      unit: 'kcal',
                      color: AppColors.calories,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _LiveMacro(
                      label: 'Protéines',
                      value: protein.toStringAsFixed(1),
                      unit: 'g',
                      color: AppColors.protein,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _LiveMacro(
                      label: 'Lipides',
                      value: fat.toStringAsFixed(1),
                      unit: 'g',
                      color: AppColors.fat,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _LiveMacro(
                      label: 'Glucides',
                      value: carbs.toStringAsFixed(1),
                      unit: 'g',
                      color: AppColors.carbs,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          PortionAwareQuantitySection(
            initialQuantityG: _quantityG,
            servingWeightG: widget.recipe?.resolvedServingWeightG ??
                _food?.effectiveServingWeightG,
            servingLabel: widget.recipe != null ? null : _food?.servingLabel,
            totalWeightG: widget.recipe?.totalWeightG ?? _food?.totalWeightG,
            servingsCount: widget.recipe?.servingsCount ?? _food?.servings,
            isRecipe: widget.recipe != null || (_food?.isRecipe ?? false),
            defaultToPortions: widget.defaultToPortions,
            showGramQuickChips: true,
            autofocus: true,
            onSaveServing: (_food != null && !_food!.isRecipe)
                ? _saveFoodServing
                : null,
            onQuantityChanged: (grams) => setState(() => _quantityG = grams),
            trailingBesideInput: InkWell(
              onTap: _pickTime,
              borderRadius: BorderRadius.circular(12),
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Heure',
                  prefixIcon: Icon(LucideIcons.clock, size: 18),
                ),
                child: Text(
                  timeStr,
                  style: AppTheme.numericStyle(fontSize: 15),
                ),
              ),
            ),
          ),
          if (canShareHousehold) ...[
            const SizedBox(height: 12),
            Row(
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
                      onChanged: (val) =>
                          setState(() => _shareWithHousehold = val),
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed:
                      _isSubmitting || _quantityG <= 0 ? null : _submitSingle,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    side: const BorderSide(color: AppColors.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: _isSubmitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.calories,
                          ),
                        )
                      : const Icon(LucideIcons.zap, size: 16),
                  label: const Text('Logger seul'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: ElevatedButton.icon(
                  onPressed:
                      _isSubmitting || _quantityG <= 0 ? null : _addToBasket,
                  icon: const Icon(LucideIcons.plus, size: 18),
                  label: const Text('Ajouter au panier'),
                ),
              ),
            ],
          ),
        ],
      ),
      ),
    );
  }
}

class _LiveMacro extends StatelessWidget {
  const _LiveMacro({
    required this.label,
    required this.value,
    required this.unit,
    required this.color,
  });

  final String label;
  final String value;
  final String unit;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: AppTheme.numericStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
        Text(
          '$label ($unit)',
          style: const TextStyle(
            fontSize: 11,
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }
}
