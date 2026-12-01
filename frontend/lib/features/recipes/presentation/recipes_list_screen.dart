import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/food_category_avatar.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/ai/presentation/recipe_import_sheet.dart';
import 'package:malvifactor/features/ai/presentation/recipe_optimize_sheet.dart';
import 'package:malvifactor/features/food_logger/presentation/meal_ai_estimate_sheet.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/recipe_portion_input.dart';
import 'package:malvifactor/features/recipes/data/recipe_repository.dart';
import 'package:malvifactor/features/recipes/domain/recipe_editor_draft.dart';
import 'package:malvifactor/features/recipes/presentation/recipe_editor_screen.dart';

class RecipesListScreen extends ConsumerWidget {
  const RecipesListScreen({super.key});

  Future<void> _openEditor(
    BuildContext context,
    WidgetRef ref, {
    String? recipeId,
    RecipeEditorDraft? initialDraft,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RecipeEditorScreen(
          existingRecipeId: recipeId,
          initialDraft: initialDraft,
        ),
      ),
    );
    ref.invalidate(recipesListProvider);
  }

  Future<void> _openAiImport(BuildContext context, WidgetRef ref) async {
    final imported = await showRecipeImportSheet(context);
    if (imported == null || !context.mounted) return;
    final draft = recipeImportToEditorDraft(imported);
    await _openEditor(context, ref, initialDraft: draft);
  }

  Future<void> _openAiOptimizer(
    BuildContext context,
    WidgetRef ref,
    RecipeSummaryModel recipe,
  ) async {
    try {
      final detail =
          await ref.read(recipeRepositoryProvider).getRecipe(recipe.id);
      if (!context.mounted) return;
      final draft = await showRecipeOptimizeSheet(context, recipe: detail);
      if (draft == null || !context.mounted) return;
      await _openEditor(context, ref, initialDraft: draft);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de charger la recette : $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    RecipeSummaryModel recipe,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Supprimer la recette ?'),
        content: Text(
          '« ${recipe.name} » sera définitivement supprimée.',
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(recipeRepositoryProvider).deleteRecipe(recipe.id);
      ref.invalidate(recipesListProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recipesAsync = ref.watch(recipesListProvider(''));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Recettes partagées'),
        actions: [
          IconButton(
            tooltip: 'Importer avec l’IA',
            onPressed: () => _openAiImport(context, ref),
            icon: const Icon(
              LucideIcons.sparkles,
              size: 19,
              color: kAiAccentCyan,
            ),
          ),
          IconButton(
            tooltip: 'Nouvelle recette',
            onPressed: () => _openEditor(context, ref),
            icon: const Icon(LucideIcons.plus),
          ),
        ],
      ),
      body: recipesAsync.when(
        loading: () => ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
          children: const [
            ShimmerBox(height: 82, borderRadius: 16),
            SizedBox(height: 10),
            ShimmerBox(height: 82, borderRadius: 16),
            SizedBox(height: 10),
            ShimmerBox(height: 82, borderRadius: 16),
            SizedBox(height: 10),
            ShimmerBox(height: 82, borderRadius: 16),
          ],
        ),
        error: (e, _) => Center(child: Text('Erreur : $e')),
        data: (recipes) {
          if (recipes.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: const Color(0xFF22D3EE).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: const Icon(
                        LucideIcons.chefHat,
                        size: 32,
                        color: Color(0xFF22D3EE),
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Aucune recette partagée',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 16),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: kAiPrimaryGradient,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: ElevatedButton.icon(
                        onPressed: () => _openAiImport(context, ref),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          shadowColor: Colors.transparent,
                          foregroundColor: AppColors.background,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(LucideIcons.sparkles, size: 17),
                        label: const Text(
                          'Importer avec l’IA',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () => _openEditor(context, ref),
                      icon: const Icon(LucideIcons.plus),
                      label: const Text('Créer manuellement'),
                    ),
                  ],
                ),
              ),
            );
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: InkWell(
                  onTap: () => _openAiImport(context, ref),
                  borderRadius: BorderRadius.circular(13),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 11,
                    ),
                    decoration: AppTheme.gradientCardDecoration(
                      accentColor: kAiAccentIndigo,
                      borderRadius: 13,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            gradient: kAiPrimaryGradient,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: const Icon(
                            LucideIcons.sparkles,
                            size: 15,
                            color: AppColors.background,
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Importer avec l’IA ✨',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              Text(
                                'Texte, liste ou photo → ingrédients Ciqual / Foyer',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          LucideIcons.chevronRight,
                          size: 17,
                          color: kAiAccentCyan,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (var index = 0; index < recipes.length; index++) ...[
                      if (index > 0)
                        const Divider(
                          height: 1,
                          thickness: 0.6,
                          color: Colors.white10,
                        ),
                      Builder(
                        builder: (_) {
                          final recipe = recipes[index];
                          final sw = recipe.resolvedServingWeightG;
                          final hasServings = recipe.hasServings && sw != null;
                          final portionsPill = hasServings
                              ? '${formatFrNumber(recipe.servingsCount, decimals: 1)} port. · ${formatGramsText(sw)}'
                              : null;

                          return InkWell(
                            onTap: () =>
                                _openEditor(context, ref, recipeId: recipe.id),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 7,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  FoodCategoryAvatar(
                                    name: recipe.name,
                                    source: 'recipe',
                                    size: 32,
                                    borderRadius: 9,
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                recipe.name,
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
                                            if (portionsPill != null) ...[
                                              const SizedBox(width: 6),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 1.5,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFF22D3EE)
                                                      .withValues(alpha: 0.14),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                  border: Border.all(
                                                    color:
                                                        const Color(0xFF22D3EE)
                                                            .withValues(
                                                                alpha: 0.45),
                                                    width: 0.7,
                                                  ),
                                                ),
                                                child: Text(
                                                  portionsPill,
                                                  style: AppTheme.numericStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w700,
                                                    color:
                                                        const Color(0xFF22D3EE),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        if (hasServings) ...[
                                          const SizedBox(height: 3),
                                          FittedBox(
                                            fit: BoxFit.scaleDown,
                                            alignment: Alignment.centerLeft,
                                            child: ColoredMacroInlineRow(
                                              prefix: '1 port. : ',
                                              kcal: recipe.perServingKcal,
                                              proteinG:
                                                  recipe.perServingProteinG,
                                              fatG: recipe.perServingFatG,
                                              carbsG: recipe.perServingCarbsG,
                                              fontSize: 11.5,
                                              macroDecimals: 1,
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 2.5),
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerLeft,
                                          child: ColoredMacroInlineRow(
                                            prefix: '100g : ',
                                            kcal: recipe.kcalPer100g,
                                            proteinG: recipe.proteinPer100g,
                                            fatG: recipe.fatPer100g,
                                            carbsG: recipe.carbsPer100g,
                                            suffix:
                                                ' · Total ${formatGramsText(recipe.totalWeightG)}',
                                            fontSize: 10.5,
                                            macroDecimals: 0,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 32,
                                      height: 32,
                                    ),
                                    tooltip: 'Optimiser avec l’IA',
                                    icon: const Icon(
                                      LucideIcons.sparkles,
                                      size: 16,
                                      color: kAiAccentCyan,
                                    ),
                                    onPressed: () =>
                                        _openAiOptimizer(context, ref, recipe),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 32,
                                      height: 32,
                                    ),
                                    tooltip: 'Modifier',
                                    icon: const Icon(
                                      LucideIcons.pencil,
                                      size: 17,
                                      color: AppColors.textSecondary,
                                    ),
                                    onPressed: () => _openEditor(
                                      context,
                                      ref,
                                      recipeId: recipe.id,
                                    ),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 32,
                                      height: 32,
                                    ),
                                    tooltip: 'Supprimer',
                                    icon: const Icon(
                                      LucideIcons.trash2,
                                      size: 17,
                                      color: AppColors.error,
                                    ),
                                    onPressed: () =>
                                        _confirmDelete(context, ref, recipe),
                                  ),
                                ],
                              ),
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
    );
  }
}
