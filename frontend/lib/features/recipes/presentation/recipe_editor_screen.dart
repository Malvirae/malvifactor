import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/food_category_avatar.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/ai/presentation/recipe_optimize_sheet.dart';
import 'package:malvifactor/features/food_logger/data/food_repository.dart';
import 'package:malvifactor/features/food_logger/presentation/barcode_review_sheet.dart';
import 'package:malvifactor/features/food_logger/presentation/barcode_scanner_screen.dart';
import 'package:malvifactor/features/food_logger/presentation/meal_ai_estimate_sheet.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/food_search_widgets.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/recipe_portion_input.dart';
import 'package:malvifactor/features/food_logger/providers/food_basket_provider.dart';
import 'package:malvifactor/features/recipes/data/recipe_repository.dart';
import 'package:malvifactor/features/recipes/domain/recipe_editor_draft.dart';

class RecipeEditorScreen extends ConsumerStatefulWidget {
  const RecipeEditorScreen({
    super.key,
    this.existingRecipeId,
    this.initialDraft,
  });

  final String? existingRecipeId;
  final RecipeEditorDraft? initialDraft;

  @override
  ConsumerState<RecipeEditorScreen> createState() => _RecipeEditorScreenState();
}

class _RecipeEditorScreenState extends ConsumerState<RecipeEditorScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _descController = TextEditingController();
  final _servingsController = TextEditingController(text: '1');
  final _finalWeightController = TextEditingController();

  final List<RecipeDraftIngredient> _ingredients = [];
  final Set<int> _creatingCustomIndices = <int>{};
  RecipeDetailModel? _loadedDetail;
  String? _sourceBanner;
  bool _isShared = true;
  bool _isLoading = false;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    if (widget.existingRecipeId != null) {
      _loadExisting(widget.existingRecipeId!);
    } else if (widget.initialDraft != null) {
      _applyInitialDraft(widget.initialDraft!);
    }
  }

  void _applyInitialDraft(RecipeEditorDraft draft) {
    _nameController.text = draft.name;
    _descController.text = draft.description ?? '';
    _servingsController.text = draft.servingsCount.toStringAsFixed(
      draft.servingsCount % 1 == 0 ? 0 : 1,
    );
    _isShared = draft.isShared;
    _sourceBanner = draft.sourceBanner;
    _ingredients
      ..clear()
      ..addAll(draft.ingredients);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descController.dispose();
    _servingsController.dispose();
    _finalWeightController.dispose();
    super.dispose();
  }

  Future<void> _loadExisting(String id) async {
    setState(() => _isLoading = true);
    try {
      final detail = await ref.read(recipeRepositoryProvider).getRecipe(id);
      if (!mounted) return;
      _loadedDetail = detail;
      _nameController.text = detail.name;
      _descController.text = detail.description ?? '';
      _servingsController.text = detail.servingsCount.toStringAsFixed(
        detail.servingsCount % 1 == 0 ? 0 : 1,
      );
      _isShared = detail.isShared;

      _ingredients.clear();
      for (final ing in detail.ingredients) {
        _ingredients.add(
          RecipeDraftIngredient(
            food: FoodModel(
              id: ing.foodId,
              source: ing.source,
              category: ing.category,
              name: ing.foodName,
              brand: ing.resolvedBrand,
              stores: ing.stores,
              servingSizeG: ing.servingSizeG,
              servingLabel: ing.servingLabel,
              kcalPer100g: ing.kcalPer100g,
              proteinPer100g: ing.proteinPer100g,
              fatPer100g: ing.fatPer100g,
              carbsPer100g: ing.carbsPer100g,
              fiberPer100g: 0,
            ),
            quantityG: ing.quantityG,
            rawName: ing.foodName,
            searchQuery: ing.foodName,
            matchSource: ing.source,
          ),
        );
      }

      // Leave optional cooked weight empty (Auto mode) whenever stored total_weight_g
      // already matches the sum of ingredients (<= 0.5 g tolerance).
      final ingredientsSum =
          _ingredients.fold<double>(0, (sum, i) => sum + i.quantityG);
      final hasDistinctCookedWeight = detail.totalWeightG > 0 &&
          (detail.totalWeightG - ingredientsSum).abs() > 0.5;
      _finalWeightController.text = hasDistinctCookedWeight
          ? (detail.totalWeightG % 1 == 0
              ? detail.totalWeightG.toStringAsFixed(0)
              : detail.totalWeightG.toStringAsFixed(1))
          : '';
      setState(() => _isLoading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de charger la recette : $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _addIngredientModal() async {
    final result = await showModalBottomSheet<RecipeDraftIngredient>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => const _IngredientPickerSheet(),
    );
    if (result != null) {
      setState(() => _ingredients.add(result));
    }
  }

  Future<void> _replaceIngredientModal(int index) async {
    final current = _ingredients[index];
    final result = await showModalBottomSheet<RecipeDraftIngredient>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => _IngredientPickerSheet(
        initialQuery: current.initialSearchQuery,
        initialQuantityG: current.quantityG,
      ),
    );
    if (result != null && result.food != null && mounted) {
      setState(() {
        _ingredients[index].food = result.food;
        _ingredients[index].quantityG = result.quantityG;
        _ingredients[index].matchSource = result.food!.source;
      });
    }
  }

  Future<void> _createCustomFoodForIngredient(int index) async {
    if (_creatingCustomIndices.contains(index)) return;
    final current = _ingredients[index];
    if (!current.isUnmatched) return;

    setState(() => _creatingCustomIndices.add(index));
    try {
      final created = await ref.read(foodRepositoryProvider).createCustomFood(
            name: current.displayName,
            kcalPer100g: current.fallbackKcal100g,
            proteinPer100g: current.fallbackProtein100g,
            fatPer100g: current.fallbackFat100g,
            carbsPer100g: current.fallbackCarbs100g,
          );
      if (!mounted) return;
      setState(() {
        _creatingCustomIndices.remove(index);
        if (index < _ingredients.length && identical(_ingredients[index], current)) {
          _ingredients[index].food = created;
          _ingredients[index].matchSource = 'custom';
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('« ${created.name} » ajouté aux aliments du foyer.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _creatingCustomIndices.remove(index));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de créer l’aliment : $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _openOptimizer() async {
    final detail = _loadedDetail;
    if (detail == null) return;
    final draft = await showRecipeOptimizeSheet(context, recipe: detail);
    if (draft == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RecipeEditorScreen(initialDraft: draft),
      ),
    );
    ref.invalidate(recipesListProvider);
  }

  Future<void> _editIngredientQuantityModal(int index) async {
    final current = _ingredients[index];
    if (current.isUnmatched) {
      await _replaceIngredientModal(index);
      return;
    }
    final updated = await showModalBottomSheet<RecipeDraftIngredient>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => _IngredientQuantityEditSheet(ingredient: current),
    );
    if (updated != null && updated.quantityG > 0 && mounted) {
      setState(() {
        _ingredients[index].food = updated.food;
        _ingredients[index].quantityG = updated.quantityG;
      });
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_ingredients.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Ajoutez au moins un ingrédient.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    final unmatched = _ingredients.where((e) => e.isUnmatched).toList();
    if (unmatched.isNotEmpty) {
      final autoCreate = await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text(
            '${unmatched.length} ingrédient${unmatched.length > 1 ? 's' : ''} à vérifier',
          ),
          content: Text(
            'Certains ingrédients importés ne sont pas encore associés à la base. '
            'Veux-tu les créer automatiquement comme aliments personnalisés du foyer '
            'avec les macros estimées, ou les vérifier d’abord ?',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Vérifier'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Créer et enregistrer'),
            ),
          ],
        ),
      );
      if (autoCreate != true || !mounted) return;

      setState(() => _isSaving = true);
      try {
        final foodRepo = ref.read(foodRepositoryProvider);
        for (final ing in unmatched) {
          final created = await foodRepo.createCustomFood(
            name: ing.displayName,
            kcalPer100g: ing.fallbackKcal100g,
            proteinPer100g: ing.fallbackProtein100g,
            fatPer100g: ing.fallbackFat100g,
            carbsPer100g: ing.fallbackCarbs100g,
          );
          ing.food = created;
          ing.matchSource = 'custom';
        }
      } catch (e) {
        if (!mounted) return;
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erreur lors de la création des aliments : $e'),
            backgroundColor: AppColors.error,
          ),
        );
        return;
      }
    }

    final servings =
        double.tryParse(_servingsController.text.replaceAll(',', '.')) ?? 1.0;
    final finalWeightRaw =
        _finalWeightController.text.trim().replaceAll(',', '.');
    final parsedFinalWeight =
        finalWeightRaw.isEmpty ? null : double.tryParse(finalWeightRaw);
    final finalWeight =
        (parsedFinalWeight != null && parsedFinalWeight > 0)
            ? parsedFinalWeight
            : null;

    final ingredientsPayload = _ingredients
        .where((e) => e.food != null)
        .map((e) => {'food_id': e.food!.id, 'quantity_g': e.quantityG})
        .toList();

    setState(() => _isSaving = true);
    try {
      final repo = ref.read(recipeRepositoryProvider);
      if (widget.existingRecipeId == null) {
        await repo.createRecipe(
          name: _nameController.text,
          description: _descController.text,
          servingsCount: servings > 0 ? servings : 1.0,
          isShared: _isShared,
          finalWeightG: finalWeight,
          ingredients: ingredientsPayload,
        );
      } else {
        await repo.updateRecipe(
          id: widget.existingRecipeId!,
          name: _nameController.text,
          description: _descController.text,
          servingsCount: servings > 0 ? servings : 1.0,
          isShared: _isShared,
          finalWeightG: finalWeight,
          ingredients: ingredientsPayload,
        );
      }
      ref.invalidate(recipesListProvider);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erreur lors de l’enregistrement : $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final rawWeight =
        _ingredients.fold<double>(0, (sum, i) => sum + i.quantityG);
    final customFinalWeight = double.tryParse(
      _finalWeightController.text.trim().replaceAll(',', '.'),
    );
    final effectiveWeight =
        (customFinalWeight != null && customFinalWeight > 0)
            ? customFinalWeight
            : rawWeight;

    double totalKcal = 0, totalP = 0, totalF = 0, totalC = 0;
    for (final ing in _ingredients) {
      final factor = ing.quantityG / 100.0;
      totalKcal += ing.effectiveKcal100g * factor;
      totalP += ing.effectiveProtein100g * factor;
      totalF += ing.effectiveFat100g * factor;
      totalC += ing.effectiveCarbs100g * factor;
    }
    final scale100 = effectiveWeight > 0 ? 100.0 / effectiveWeight : 0.0;
    final parsedServings = double.tryParse(
      _servingsController.text.trim().replaceAll(',', '.'),
    );
    final hasValidServings = parsedServings != null && parsedServings > 0;
    final servingWeightG =
        (hasValidServings && effectiveWeight > 0)
            ? effectiveWeight / parsedServings
            : 0.0;
    final scaleServing = hasValidServings ? 1.0 / parsedServings : 0.0;
    final unmatchedCount = _ingredients.where((e) => e.isUnmatched).length;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.existingRecipeId == null
              ? 'Nouvelle recette'
              : 'Modifier la recette',
        ),
        actions: [
          if (widget.existingRecipeId != null && _loadedDetail != null)
            IconButton(
              tooltip: 'Optimiser avec l’IA',
              onPressed: _isSaving ? null : _openOptimizer,
              icon: const Icon(
                LucideIcons.sparkles,
                size: 19,
                color: kAiAccentCyan,
              ),
            ),
          TextButton(
            onPressed: _isSaving ? null : _save,
            child: const Text(
              'Enregistrer',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      body: _isLoading
          ? ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: const [
                ShimmerBox(height: 128, borderRadius: 18),
                SizedBox(height: 14),
                ShimmerBox(height: 56, borderRadius: 12),
                SizedBox(height: 12),
                ShimmerBox(height: 56, borderRadius: 12),
                SizedBox(height: 14),
                ShimmerBox(height: 140, borderRadius: 16),
              ],
            )
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  if (_sourceBanner != null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: (unmatchedCount > 0
                                ? AppColors.warning
                                : kAiAccentIndigo)
                            .withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          color: (unmatchedCount > 0
                                  ? AppColors.warning
                                  : kAiAccentIndigo)
                              .withValues(alpha: 0.45),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            unmatchedCount > 0
                                ? LucideIcons.circleAlert
                                : LucideIcons.sparkles,
                            size: 16,
                            color: unmatchedCount > 0
                                ? AppColors.warning
                                : kAiAccentCyan,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              unmatchedCount > 0
                                  ? '$_sourceBanner — vérifie ou crée les ingrédients surlignés avant d’enregistrer.'
                                  : _sourceBanner!,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                                height: 1.3,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Container(
                    decoration: AppTheme.gradientCardDecoration(
                      accentColor: const Color(0xFF22D3EE),
                    ),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: Text(
                                hasValidServings && servingWeightG > 0
                                    ? 'Par portion (${formatGramsText(servingWeightG)})'
                                    : 'Par portion',
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              hasValidServings
                                  ? '${formatFrNumber(parsedServings, decimals: 1)} ${formatPortionsWord(parsedServings)}'
                                  : '— portions',
                              style: AppTheme.numericStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF22D3EE),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            _StatPill(
                              label: 'kcal / part',
                              value: hasValidServings
                                  ? '${(totalKcal * scaleServing).round()}'
                                  : '—',
                              color: AppColors.calories,
                            ),
                            _StatPill(
                              label: 'P (g)',
                              value: hasValidServings
                                  ? formatFrNumber(
                                      totalP * scaleServing,
                                      decimals: 1,
                                    )
                                  : '—',
                              color: AppColors.protein,
                            ),
                            _StatPill(
                              label: 'L (g)',
                              value: hasValidServings
                                  ? formatFrNumber(
                                      totalF * scaleServing,
                                      decimals: 1,
                                    )
                                  : '—',
                              color: AppColors.fat,
                            ),
                            _StatPill(
                              label: 'G (g)',
                              value: hasValidServings
                                  ? formatFrNumber(
                                      totalC * scaleServing,
                                      decimals: 1,
                                    )
                                  : '—',
                              color: AppColors.carbs,
                            ),
                          ],
                        ),
                        const Divider(height: 22),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Aux 100 g',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            Text(
                              'Total : ${formatGramsText(effectiveWeight)}',
                              style: AppTheme.numericStyle(
                                fontSize: 12,
                                color: AppColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            _StatPill(
                              label: 'kcal/100g',
                              value: '${(totalKcal * scale100).round()}',
                              color: AppColors.calories,
                              compact: true,
                            ),
                            _StatPill(
                              label: 'P/100g',
                              value: formatFrNumber(
                                totalP * scale100,
                                decimals: 1,
                              ),
                              color: AppColors.protein,
                              compact: true,
                            ),
                            _StatPill(
                              label: 'L/100g',
                              value: formatFrNumber(
                                totalF * scale100,
                                decimals: 1,
                              ),
                              color: AppColors.fat,
                              compact: true,
                            ),
                            _StatPill(
                              label: 'G/100g',
                              value: formatFrNumber(
                                totalC * scale100,
                                decimals: 1,
                              ),
                              color: AppColors.carbs,
                              compact: true,
                            ),
                          ],
                        ),
                        if (widget.existingRecipeId != null &&
                            _loadedDetail != null) ...[
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _isSaving ? null : _openOptimizer,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: kAiAccentCyan,
                                backgroundColor:
                                    kAiAccentIndigo.withValues(alpha: 0.12),
                                side: BorderSide(
                                  color: kAiAccentIndigo.withValues(alpha: 0.45),
                                ),
                                minimumSize: const Size.fromHeight(38),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(11),
                                ),
                              ),
                              icon: const Icon(LucideIcons.sparkles, size: 15),
                              label: const Text(
                                'Optimiser cette recette avec l’IA',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          TextFormField(
                            controller: _nameController,
                            decoration: const InputDecoration(
                              labelText: 'Nom de la recette',
                            ),
                            validator: (v) =>
                                v == null || v.trim().isEmpty ? 'Requis' : null,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _descController,
                            maxLines: 2,
                            decoration: const InputDecoration(
                              labelText: 'Description (optionnel)',
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: _servingsController,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                  decoration: const InputDecoration(
                                    labelText: 'Portions',
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextFormField(
                                  controller: _finalWeightController,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                  decoration: InputDecoration(
                                    labelText: 'Poids cuit (g)',
                                    hintText: rawWeight > 0
                                        ? 'Auto : ${formatGramsText(rawWeight)}'
                                        : 'Auto',
                                    suffixIcon: _finalWeightController.text
                                            .trim()
                                            .isNotEmpty
                                        ? Padding(
                                            padding:
                                                const EdgeInsets.only(right: 6),
                                            child: TextButton(
                                              style: TextButton.styleFrom(
                                                minimumSize: const Size(0, 28),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 2,
                                                ),
                                                tapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                                foregroundColor:
                                                    const Color(0xFF22D3EE),
                                              ),
                                              onPressed: () {
                                                _finalWeightController.clear();
                                                setState(() {});
                                              },
                                              child: const Text(
                                                'Auto',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          )
                                        : null,
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Partager avec le couple',
                              style: TextStyle(fontSize: 14),
                            ),
                            value: _isShared,
                            activeTrackColor: AppColors.calories,
                            onChanged: (v) => setState(() => _isShared = v),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Ingrédients (${_ingredients.length})',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _addIngredientModal,
                        icon: const Icon(LucideIcons.plus, size: 18),
                        label: const Text('Ajouter'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (_ingredients.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: Text(
                          'Aucun ingrédient ajouté. Appuyez sur Ajouter pour rechercher dans Ciqual / Open Food Facts.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    )
                  else
                    Container(
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          for (var idx = 0;
                              idx < _ingredients.length;
                              idx++) ...[
                            if (idx > 0)
                              const Divider(
                                height: 1,
                                thickness: 0.6,
                                color: Colors.white10,
                              ),
                            _CompactIngredientRow(
                              ingredient: _ingredients[idx],
                              showMatchBadge: _sourceBanner != null,
                              isCreatingCustom:
                                  _creatingCustomIndices.contains(idx),
                              onTapEdit: () =>
                                  _editIngredientQuantityModal(idx),
                              onTapReplace: () => _replaceIngredientModal(idx),
                              onTapCreateCustom: () =>
                                  _createCustomFoodForIngredient(idx),
                              onDelete: () =>
                                  setState(() => _ingredients.removeAt(idx)),
                            ),
                          ],
                        ],
                      ),
                    ),
                  const SizedBox(height: 18),
                  ElevatedButton(
                    onPressed: _isSaving ? null : _save,
                    child: _isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.background,
                            ),
                          )
                        : const Text('Enregistrer la recette'),
                  ),
                ],
              ),
            ),
    );
  }
}

class _StatPill extends StatelessWidget {
  const _StatPill({
    required this.label,
    required this.value,
    required this.color,
    this.compact = false,
  });

  final String label;
  final String value;
  final Color color;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          value,
          style: AppTheme.numericStyle(
            fontSize: compact ? 14 : 18,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
        Text(
          label,
          style: TextStyle(
            fontSize: compact ? 10.5 : 11,
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _IngredientPickerSheet extends ConsumerStatefulWidget {
  const _IngredientPickerSheet({
    this.initialQuery,
    this.initialQuantityG,
  });

  final String? initialQuery;
  final double? initialQuantityG;

  @override
  ConsumerState<_IngredientPickerSheet> createState() =>
      _IngredientPickerSheetState();
}

class _IngredientPickerSheetState
    extends ConsumerState<_IngredientPickerSheet> {
  final _searchController = TextEditingController();
  Timer? _localDebounce;
  Timer? _offDebounce;
  int _searchSeq = 0;
  List<GroupedFoodItemModel> _historyItems = const [];
  List<GroupedFoodItemModel> _customItems = const [];
  List<GroupedFoodItemModel> _commonItems = const [];
  List<GroupedFoodItemModel> _offItems = const [];
  final Set<String> _expandedSections = <String>{};
  bool _loadingLocal = false;
  bool _loadingOff = false;
  FoodModel? _selectedFood;
  double _draftQtyG = 100.0;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialQuery?.trim();
    if (initial != null && initial.isNotEmpty) {
      _searchController.text = initial;
      if (initial.length >= 2) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _onSearchChanged(initial);
        });
      }
    }
  }

  @override
  void dispose() {
    _localDebounce?.cancel();
    _offDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String query) {
    final trimmed = query.trim();
    _localDebounce?.cancel();
    _offDebounce?.cancel();
    _searchSeq += 1;
    final seq = _searchSeq;

    setState(() {
      _expandedSections.clear();
      if (trimmed.length < 2) {
        _historyItems = const [];
        _customItems = const [];
        _commonItems = const [];
        _offItems = const [];
        _loadingLocal = false;
        _loadingOff = false;
      } else {
        _loadingLocal = true;
        _loadingOff = true;
        _offItems = const [];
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
      List<GroupedFoodItemModel> onlyFoods(GroupedFoodSectionModel? sec) =>
          (sec?.items ?? const [])
              .where((item) => !item.isRecipe && !item.isQuickAdd)
              .toList();
      setState(() {
        if (scope == 'local') {
          _historyItems = onlyFoods(res.history);
          _customItems = onlyFoods(res.custom);
          _commonItems = onlyFoods(res.common);
          _loadingLocal = false;
        } else {
          _offItems = onlyFoods(res.openfoodfacts);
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

  void _selectFood(FoodModel food) {
    final overrideQty = widget.initialQuantityG;
    final defaultQty = (overrideQty != null && overrideQty > 0)
        ? overrideQty
        : food.defaultQuantityG;
    setState(() {
      _selectedFood = food;
      _draftQtyG = defaultQty > 0 ? defaultQty : 100.0;
    });
  }

  Future<void> _openBarcodeScanner() async {
    final scanResult = await Navigator.of(context, rootNavigator: true)
        .push<BarcodeScanResult>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerScreen()),
    );
    if (scanResult == null || !mounted) return;

    if (scanResult.isNewlyCreated) {
      _selectFood(scanResult.food);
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
      _selectFood(reviewed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final targetHour = DateTime.now().hour;
    final suggestionsAsync = ref.watch(foodSuggestionsProvider(targetHour));

    return SafeArea(
      top: true,
      bottom: false,
      child: SizedBox(
        height: _selectedFood == null
            ? MediaQuery.of(context).size.height * 0.90
            : null,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            12,
            16,
            computeEdgeToEdgeBottomPadding(
              context,
              closedExtra: 16,
              minClosedPadding: 26,
              keyboardExtra: 12,
            ),
          ),
          child: _selectedFood == null
              ? _buildSearchView(suggestionsAsync)
              : _buildQuantityView(_selectedFood!),
        ),
      ),
    );
  }

  Widget _buildSearchView(
    AsyncValue<FoodSuggestionsResponseModel> suggestionsAsync,
  ) {
    final query = _searchController.text.trim();
    final hasAnyResult = _historyItems.isNotEmpty ||
        _customItems.isNotEmpty ||
        _commonItems.isNotEmpty ||
        _offItems.isNotEmpty;

    void toggleSection(String key) {
      setState(() {
        if (_expandedSections.contains(key)) {
          _expandedSections.remove(key);
        } else {
          _expandedSections.add(key);
        }
      });
    }

    Widget buildIngredientRow(GroupedFoodItemModel item) {
      return FoodSearchResultRow(
        key: ValueKey<String>('ing_${item.id}'),
        name: item.name,
        brand: item.brand,
        stores: item.stores,
        source: item.source,
        category: item.category,
        quantityG: 100.0,
        kcal: item.kcalPer100g,
        proteinG: item.proteinPer100g,
        fatG: item.fatPer100g,
        carbsG: item.carbsPer100g,
        quantityPrefix: '/ ',
        onTapRow: () => _selectFood(item.toFoodModel()),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: Container(
            width: 38,
            height: 4,
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: AppColors.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        Row(
          children: [
            const Text(
              'Ajouter un ingrédient',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            IconButton(
              icon: const Icon(LucideIcons.x),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchController,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: _onSearchChanged,
                onSubmitted: _onSearchChanged,
                decoration: InputDecoration(
                  hintText: 'Rechercher un ingrédient (Ciqual / OFF)...',
                  prefixIcon: const Icon(LucideIcons.search, size: 18),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(LucideIcons.x, size: 16),
                          onPressed: () {
                            _searchController.clear();
                            _onSearchChanged('');
                          },
                        )
                      : null,
                ),
              ),
            ),
            const SizedBox(width: 8),
            InkWell(
              onTap: _openBarcodeScanner,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.border),
                ),
                child: const Icon(
                  Icons.qr_code_scanner_rounded,
                  color: AppColors.textPrimary,
                  size: 22,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (query.isNotEmpty) ...[
          Expanded(
            child: query.length < 2
                ? const Center(
                    child: Text(
                      'Tapez au moins 2 caractères pour rechercher...',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  )
                : _loadingLocal && !hasAnyResult
                    ? ListView(
                        padding: const EdgeInsets.only(top: 6, bottom: 16),
                        children: const [
                          ShimmerBox(height: 54, borderRadius: 12),
                          SizedBox(height: 8),
                          ShimmerBox(height: 54, borderRadius: 12),
                          SizedBox(height: 8),
                          ShimmerBox(height: 54, borderRadius: 12),
                        ],
                      )
                    : !_loadingLocal && !_loadingOff && !hasAnyResult
                        ? const Center(
                            child: Text(
                              'Aucun ingrédient trouvé pour cette recherche.',
                              style: TextStyle(color: AppColors.textSecondary),
                            ),
                          )
                        : ListView(
                            padding: const EdgeInsets.only(bottom: 12),
                            children: [
                              GroupedSearchSectionWidget<GroupedFoodItemModel>(
                                title: 'Historique',
                                items: _historyItems,
                                expanded: _expandedSections.contains('history'),
                                onToggleExpanded: () =>
                                    toggleSection('history'),
                                itemBuilder: (_, item) =>
                                    buildIngredientRow(item),
                              ),
                              GroupedSearchSectionWidget<GroupedFoodItemModel>(
                                title: 'Perso',
                                items: _customItems,
                                expanded: _expandedSections.contains('custom'),
                                onToggleExpanded: () => toggleSection('custom'),
                                itemBuilder: (_, item) =>
                                    buildIngredientRow(item),
                              ),
                              GroupedSearchSectionWidget<GroupedFoodItemModel>(
                                title: 'Communs (Ciqual)',
                                items: _commonItems,
                                expanded: _expandedSections.contains('common'),
                                onToggleExpanded: () => toggleSection('common'),
                                itemBuilder: (_, item) =>
                                    buildIngredientRow(item),
                              ),
                              GroupedSearchSectionWidget<GroupedFoodItemModel>(
                                title: 'Open Food Facts',
                                items: _offItems,
                                expanded: _expandedSections.contains('off'),
                                onToggleExpanded: () => toggleSection('off'),
                                isLoading: _loadingOff,
                                itemBuilder: (_, item) =>
                                    buildIngredientRow(item),
                              ),
                            ],
                          ),
          ),
        ] else
          Expanded(
            child: suggestionsAsync.when(
              skipLoadingOnRefresh: true,
              skipLoadingOnReload: true,
              loading: () => ListView(
                padding: const EdgeInsets.only(top: 6, bottom: 16),
                children: const [
                  ShimmerBox(height: 54, borderRadius: 12),
                  SizedBox(height: 8),
                  ShimmerBox(height: 54, borderRadius: 12),
                  SizedBox(height: 8),
                  ShimmerBox(height: 54, borderRadius: 12),
                ],
              ),
              error: (_, __) => const Center(
                child: Text(
                  'Recherchez un ingrédient ci-dessus ou scannez un code-barres.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              ),
              data: (suggestions) {
                final recentIngredients = suggestions.recentFoods
                    .where((item) => !item.isRecipe && !item.isQuickAdd)
                    .toList();
                if (recentIngredients.isEmpty) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        'Aucun ingrédient récent.\nRecherchez dans Ciqual / OpenFoodFacts ou scannez un produit.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                    ),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(bottom: 6),
                      child: Text(
                        'Récents',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textSecondary,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.only(bottom: 12),
                        itemCount: recentIngredients.length,
                        separatorBuilder: (_, __) => const Divider(),
                        itemBuilder: (context, index) {
                          final item = recentIngredients[index];
                          return FoodSearchResultRow(
                            name: item.name,
                            brand: item.brand,
                            stores: item.stores,
                            source: item.source,
                            quantityG: 100.0,
                            kcal: item.kcalPer100g,
                            proteinG: item.proteinPer100g,
                            fatG: item.fatPer100g,
                            carbsG: item.carbsPer100g,
                            quantityPrefix: '/ ',
                            onTapRow: () => _selectFood(item.toFoodModel()),
                          );
                        },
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

  Widget _buildQuantityView(FoodModel food) {
    final qty = _draftQtyG;
    final factor = qty > 0 ? qty / 100.0 : 0.0;
    final previewKcal = food.kcalPer100g * factor;
    final previewP = food.proteinPer100g * factor;
    final previewF = food.fatPer100g * factor;
    final previewC = food.carbsPer100g * factor;

    final metaSubtitle = buildJournalFoodMetaSubtitle(
      name: food.name,
      brand: food.brand,
      stores: food.stores,
      source: food.source,
    );

    void submitAdd() {
      if (_draftQtyG <= 0 || _selectedFood == null) return;
      Navigator.of(context).pop(
        RecipeDraftIngredient(
          food: _selectedFood!,
          quantityG: _draftQtyG,
          rawName: _selectedFood!.name,
          searchQuery: _selectedFood!.name,
          matchSource: _selectedFood!.source,
        ),
      );
    }

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconButton(
                icon: const Icon(LucideIcons.arrowLeft, size: 20),
                tooltip: 'Retour aux résultats',
                onPressed: () => setState(() => _selectedFood = null),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            food.name,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FoodSourceBadge(source: food.source),
                      ],
                    ),
                    if (metaSubtitle != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        metaSubtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          PortionAwareQuantitySection(
            key: ValueKey<String>(food.id),
            initialQuantityG: _draftQtyG,
            servingWeightG: food.servingSizeG,
            servingLabel: food.servingLabel,
            defaultToPortions: food.lastQuantityG == null && food.hasServing,
            showGramQuickChips: true,
            autofocus: true,
            onSaveServing: (sizeG, label) async {
              final updated = await ref
                  .read(foodRepositoryProvider)
                  .updateFoodServing(
                    foodId: food.id,
                    servingSizeG: sizeG,
                    servingLabel: label,
                  );
              if (!mounted) return true;
              setState(() {
                _selectedFood = food.copyWithServing(
                  servingSizeG: updated.servingSizeG,
                  servingLabel: updated.servingLabel,
                );
              });
              ref.invalidate(foodSuggestionsProvider);
              return true;
            },
            onQuantityChanged: (g) => setState(() => _draftQtyG = g),
            onSubmitted: submitAdd,
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _MacroPreviewChip(
                  label: 'Calories',
                  value: '${previewKcal.round()}',
                  unit: 'kcal',
                  color: AppColors.calories,
                ),
                _MacroPreviewChip(
                  label: 'Protéines',
                  value: '${previewP.round()}',
                  unit: 'g',
                  color: AppColors.protein,
                ),
                _MacroPreviewChip(
                  label: 'Lipides',
                  value: '${previewF.round()}',
                  unit: 'g',
                  color: AppColors.fat,
                ),
                _MacroPreviewChip(
                  label: 'Glucides',
                  value: '${previewC.round()}',
                  unit: 'g',
                  color: AppColors.carbs,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: qty > 0 ? submitAdd : null,
            child: const Text('Ajouter l’ingrédient'),
          ),
        ],
      ),
    );
  }
}

class _CompactIngredientRow extends StatelessWidget {
  const _CompactIngredientRow({
    required this.ingredient,
    required this.onTapEdit,
    required this.onTapReplace,
    required this.onTapCreateCustom,
    required this.onDelete,
    this.showMatchBadge = false,
    this.isCreatingCustom = false,
  });

  final RecipeDraftIngredient ingredient;
  final VoidCallback onTapEdit;
  final VoidCallback onTapReplace;
  final VoidCallback onTapCreateCustom;
  final VoidCallback onDelete;
  final bool showMatchBadge;
  final bool isCreatingCustom;

  @override
  Widget build(BuildContext context) {
    final food = ingredient.food;
    final factor = ingredient.quantityG / 100.0;

    if (food == null) {
      return Container(
        color: AppColors.warning.withValues(alpha: 0.08),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: AppColors.warning.withValues(alpha: 0.45),
                      width: 0.8,
                    ),
                  ),
                  child: const Icon(
                    LucideIcons.circleAlert,
                    size: 16,
                    color: AppColors.warning,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              ingredient.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                                height: 1.15,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.warning.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'À vérifier',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: AppColors.warning,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: ColoredMacroInlineRow(
                          kcal: ingredient.effectiveKcal100g * factor,
                          proteinG: ingredient.effectiveProtein100g * factor,
                          fatG: ingredient.effectiveFat100g * factor,
                          carbsG: ingredient.effectiveCarbs100g * factor,
                          suffix: ' · ${formatGramsText(ingredient.quantityG)} (est.)',
                          fontSize: 11.5,
                          macroDecimals: 0,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(),
                  tooltip: 'Supprimer',
                  onPressed: onDelete,
                  icon: Icon(
                    Icons.delete_outline,
                    size: 17,
                    color: AppColors.error.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const SizedBox(width: 41),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: isCreatingCustom ? null : onTapReplace,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: kAiAccentCyan,
                      side: BorderSide(
                        color: kAiAccentCyan.withValues(alpha: 0.45),
                      ),
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                    icon: const Icon(LucideIcons.search, size: 13),
                    label: const Text(
                      'Remplacer',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: isCreatingCustom ? null : onTapCreateCustom,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.warning,
                      side: BorderSide(
                        color: AppColors.warning.withValues(alpha: 0.50),
                      ),
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                    icon: isCreatingCustom
                        ? const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: AppColors.warning,
                            ),
                          )
                        : const Icon(LucideIcons.plus, size: 13),
                    label: const Text(
                      'Créer perso',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    final metaSubtitle = buildJournalFoodMetaSubtitle(
      name: food.name,
      brand: food.brand,
      stores: food.stores,
      source: food.source,
    );

    final (badgeLabel, badgeColor) = switch (ingredient.matchSource ?? food.source) {
      'custom' => ('Foyer', kAiAccentIndigo),
      'ciqual' => ('Ciqual', AppColors.calories),
      'off' || 'openfoodfacts' => ('OFF', AppColors.protein),
      _ => (null, AppColors.textMuted),
    };

    return InkWell(
      onTap: onTapEdit,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
        child: Row(
          children: [
            FoodCategoryAvatar(
              name: food.name,
              source: food.source,
              category: food.category,
              size: 32,
              borderRadius: 9,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          food.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                            height: 1.15,
                          ),
                        ),
                      ),
                      if (showMatchBadge && badgeLabel != null) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: badgeColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            badgeLabel,
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: badgeColor,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (metaSubtitle != null) ...[
                    const SizedBox(height: 1),
                    Text(
                      metaSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF94A3B8),
                        height: 1.15,
                      ),
                    ),
                  ],
                  const SizedBox(height: 3),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: ColoredMacroInlineRow(
                      kcal: food.kcalPer100g * factor,
                      proteinG: food.proteinPer100g * factor,
                      fatG: food.fatPer100g * factor,
                      carbsG: food.carbsPer100g * factor,
                      suffix:
                          ' · ${formatFoodQuantityDisplay(ingredient.quantityG, food.servingSizeG, food.servingLabel, compact: true)}',
                      fontSize: 11.5,
                      macroDecimals: 0,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.all(4),
              constraints: const BoxConstraints(),
              tooltip: 'Modifier la quantité',
              onPressed: onTapEdit,
              icon: const Icon(
                Icons.edit_outlined,
                size: 16,
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(width: 2),
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.all(4),
              constraints: const BoxConstraints(),
              tooltip: 'Supprimer',
              onPressed: onDelete,
              icon: Icon(
                Icons.delete_outline,
                size: 17,
                color: AppColors.error.withValues(alpha: 0.85),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IngredientQuantityEditSheet extends ConsumerStatefulWidget {
  const _IngredientQuantityEditSheet({required this.ingredient});

  final RecipeDraftIngredient ingredient;

  @override
  ConsumerState<_IngredientQuantityEditSheet> createState() =>
      _IngredientQuantityEditSheetState();
}

class _IngredientQuantityEditSheetState
    extends ConsumerState<_IngredientQuantityEditSheet> {
  late FoodModel _food;
  late double _draftQtyG;

  @override
  void initState() {
    super.initState();
    _food = widget.ingredient.food!;
    _draftQtyG = widget.ingredient.quantityG;
  }

  @override
  Widget build(BuildContext context) {
    final food = _food;
    final qty = _draftQtyG;
    final factor = qty > 0 ? qty / 100.0 : 0.0;
    final previewKcal = food.kcalPer100g * factor;
    final previewP = food.proteinPer100g * factor;
    final previewF = food.fatPer100g * factor;
    final previewC = food.carbsPer100g * factor;

    final metaSubtitle = buildJournalFoodMetaSubtitle(
      name: food.name,
      brand: food.brand,
      stores: food.stores,
      source: food.source,
    );

    void submit() {
      if (qty <= 0) return;
      Navigator.of(context).pop(
        RecipeDraftIngredient(
          food: _food,
          quantityG: qty,
          rawName: _food.name,
          searchQuery: _food.name,
          matchSource: _food.source,
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        computeEdgeToEdgeBottomPadding(
          context,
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
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FoodCategoryAvatar(
                    name: food.name,
                    source: food.source,
                    category: food.category,
                    size: 36,
                    borderRadius: 10,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                food.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FoodSourceBadge(source: food.source),
                          ],
                        ),
                        if (metaSubtitle != null) ...[
                          const SizedBox(height: 2.5),
                          Text(
                            metaSubtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Color(0xFF94A3B8),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              PortionAwareQuantitySection(
                initialQuantityG: _draftQtyG,
                servingWeightG: food.servingSizeG,
                servingLabel: food.servingLabel,
                showGramQuickChips: true,
                autofocus: true,
                onSaveServing: (sizeG, label) async {
                  final updated = await ref
                      .read(foodRepositoryProvider)
                      .updateFoodServing(
                        foodId: food.id,
                        servingSizeG: sizeG,
                        servingLabel: label,
                      );
                  if (!mounted) return true;
                  setState(() {
                    _food = _food.copyWithServing(
                      servingSizeG: updated.servingSizeG,
                      servingLabel: updated.servingLabel,
                    );
                  });
                  ref.invalidate(foodSuggestionsProvider);
                  return true;
                },
                onQuantityChanged: (g) => setState(() => _draftQtyG = g),
                onSubmitted: submit,
              ),
              const SizedBox(height: 12),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _MacroPreviewChip(
                      label: 'Calories',
                      value: '${previewKcal.round()}',
                      unit: 'kcal',
                      color: AppColors.calories,
                    ),
                    _MacroPreviewChip(
                      label: 'Protéines',
                      value: '${previewP.round()}',
                      unit: 'g',
                      color: AppColors.protein,
                    ),
                    _MacroPreviewChip(
                      label: 'Lipides',
                      value: '${previewF.round()}',
                      unit: 'g',
                      color: AppColors.fat,
                    ),
                    _MacroPreviewChip(
                      label: 'Glucides',
                      value: '${previewC.round()}',
                      unit: 'g',
                      color: AppColors.carbs,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: qty > 0 ? submit : null,
                child: const Text('Mettre à jour'),
              ),
            ],
          ),
        ),
    );
  }
}

class _MacroPreviewChip extends StatelessWidget {
  const _MacroPreviewChip({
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
          label,
          style: const TextStyle(
            fontSize: 10.5,
            color: AppColors.textMuted,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        RichText(
          text: TextSpan(
            style: AppTheme.numericStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: color,
            ),
            children: [
              TextSpan(text: value),
              TextSpan(
                text: ' $unit',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
