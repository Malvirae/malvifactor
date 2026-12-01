import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/ai/data/ai_repository.dart';
import 'package:malvifactor/features/food_logger/presentation/meal_ai_estimate_sheet.dart';
import 'package:malvifactor/features/recipes/data/recipe_repository.dart';
import 'package:malvifactor/features/recipes/domain/recipe_editor_draft.dart';

Future<RecipeEditorDraft?> showRecipeOptimizeSheet(
  BuildContext context, {
  required RecipeDetailModel recipe,
}) {
  return showModalBottomSheet<RecipeEditorDraft>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _RecipeOptimizeSheet(recipe: recipe),
  );
}

class _RecipeOptimizeSheet extends ConsumerStatefulWidget {
  const _RecipeOptimizeSheet({required this.recipe});

  final RecipeDetailModel recipe;

  @override
  ConsumerState<_RecipeOptimizeSheet> createState() =>
      _RecipeOptimizeSheetState();
}

class _RecipeOptimizeSheetState extends ConsumerState<_RecipeOptimizeSheet> {
  String _selectedGoal = 'more_protein';
  bool _isLoading = false;
  String? _error;
  RecipeOptimizeResponseModel? _result;
  CancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _optimize() async {
    _cancelToken?.cancel();
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final res = await ref.read(aiRepositoryProvider).optimizeRecipe(
            recipeId: widget.recipe.id,
            goal: _selectedGoal,
            cancelToken: token,
          );
      if (!mounted) return;
      setState(() {
        _result = res;
        _isLoading = false;
      });
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) return;
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = extractAiToolErrorMessage(e);
      });
    }
  }

  void _createVariant() {
    final res = _result;
    if (res == null) return;
    final draft = applyOptimizeSwapsToDraft(widget.recipe, res);
    Navigator.of(context).pop(draft);
  }

  @override
  Widget build(BuildContext context) {
    final recipe = widget.recipe;
    final result = _result;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.90,
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          18,
          12,
          18,
          computeEdgeToEdgeBottomPadding(
            context,
            closedExtra: 22,
            minClosedPadding: 30,
          ),
        ),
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
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    gradient: kAiPrimaryGradient,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(
                    LucideIcons.sparkles,
                    size: 18,
                    color: AppColors.background,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Optimiseur de recette IA',
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        recipe.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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
                  onPressed: _isLoading
                      ? null
                      : () => Navigator.of(context).pop(),
                  icon: const Icon(LucideIcons.x, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Goal selector cards
            Row(
              children: [
                Expanded(
                  child: _GoalCard(
                    selected: _selectedGoal == 'more_protein',
                    title: '+ de protéines',
                    subtitle: 'Booste les protéines par portion',
                    emoji: '🥩',
                    accent: AppColors.protein,
                    onTap: _isLoading
                        ? null
                        : () => setState(() {
                              _selectedGoal = 'more_protein';
                              _error = null;
                            }),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _GoalCard(
                    selected: _selectedGoal == 'fewer_calories',
                    title: '- de calories',
                    subtitle: 'Allège sans perdre le plaisir',
                    emoji: '🔥',
                    accent: AppColors.carbs,
                    onTap: _isLoading
                        ? null
                        : () => setState(() {
                              _selectedGoal = 'fewer_calories';
                              _error = null;
                            }),
                  ),
                ),
              ],
            ),

            if (result == null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(13),
                decoration: AppTheme.matteCardDecoration(borderRadius: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Actuellement par portion',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _MiniMacroStat(
                          label: 'kcal',
                          value: '${recipe.perServingKcal.round()}',
                          color: AppColors.calories,
                        ),
                        _MiniMacroStat(
                          label: 'Prot.',
                          value: '${recipe.perServingProteinG.round()} g',
                          color: AppColors.protein,
                        ),
                        _MiniMacroStat(
                          label: 'Lip.',
                          value: '${recipe.perServingFatG.round()} g',
                          color: AppColors.fat,
                        ),
                        _MiniMacroStat(
                          label: 'Gluc.',
                          value: '${recipe.perServingCarbsG.round()} g',
                          color: AppColors.carbs,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],

            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.error.withValues(alpha: 0.40),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      LucideIcons.circleAlert,
                      size: 17,
                      color: AppColors.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _error!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textPrimary,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 14),
            if (result == null || result.goal != _selectedGoal)
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: _isLoading ? null : kAiPrimaryGradient,
                  color: _isLoading ? AppColors.surfaceElevated : null,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: ElevatedButton.icon(
                  onPressed: _isLoading ? null : _optimize,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.transparent,
                    disabledBackgroundColor: Colors.transparent,
                    shadowColor: Colors.transparent,
                    foregroundColor: AppColors.background,
                    disabledForegroundColor: AppColors.textMuted,
                    minimumSize: const Size.fromHeight(46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: _isLoading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: kAiAccentCyan,
                          ),
                        )
                      : const Icon(LucideIcons.sparkles, size: 18),
                  label: Text(
                    _isLoading
                        ? 'Calcul des substitutions…'
                        : (result == null
                            ? 'Optimiser cette recette'
                            : 'Recalculer avec cet objectif'),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),

            if (result != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: AppTheme.gradientCardDecoration(
                  accentColor: kAiAccentIndigo,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      result.summary,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Avant → Après (par portion)',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    _BeforeAfterRow(
                      label: 'Calories',
                      before: result.currentPerServing.kcal,
                      after: result.estimatedNewPerServing.kcal,
                      unit: 'kcal',
                      color: AppColors.calories,
                      preferLower: result.goal == 'fewer_calories',
                    ),
                    const SizedBox(height: 6),
                    _BeforeAfterRow(
                      label: 'Protéines',
                      before: result.currentPerServing.proteinG,
                      after: result.estimatedNewPerServing.proteinG,
                      unit: 'g',
                      color: AppColors.protein,
                      preferHigher: true,
                    ),
                    const SizedBox(height: 6),
                    _BeforeAfterRow(
                      label: 'Lipides',
                      before: result.currentPerServing.fatG,
                      after: result.estimatedNewPerServing.fatG,
                      unit: 'g',
                      color: AppColors.fat,
                    ),
                    const SizedBox(height: 6),
                    _BeforeAfterRow(
                      label: 'Glucides',
                      before: result.currentPerServing.carbsG,
                      after: result.estimatedNewPerServing.carbsG,
                      unit: 'g',
                      color: AppColors.carbs,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Substitutions proposées (${result.swaps.length})',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              for (final swap in result.swaps) ...[
                _SwapCard(swap: swap),
                const SizedBox(height: 8),
              ],
              const SizedBox(height: 8),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: kAiPrimaryGradient,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: ElevatedButton.icon(
                  onPressed: _createVariant,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.transparent,
                    shadowColor: Colors.transparent,
                    foregroundColor: AppColors.background,
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(LucideIcons.copyPlus, size: 18),
                  label: const Text(
                    'Créer une variante',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _GoalCard extends StatelessWidget {
  const _GoalCard({
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.emoji,
    required this.accent,
    this.onTap,
  });

  final bool selected;
  final String title;
  final String subtitle;
  final String emoji;
  final Color accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: 0.14)
              : AppColors.surfaceElevated,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? accent : AppColors.border,
            width: selected ? 1.4 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(emoji, style: const TextStyle(fontSize: 18)),
                const Spacer(),
                if (selected)
                  Icon(LucideIcons.circleCheck, size: 17, color: accent),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: selected ? accent : AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
                height: 1.3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniMacroStat extends StatelessWidget {
  const _MiniMacroStat({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: AppTheme.numericStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(
            fontSize: 10.5,
            color: AppColors.textMuted,
          ),
        ),
      ],
    );
  }
}

class _BeforeAfterRow extends StatelessWidget {
  const _BeforeAfterRow({
    required this.label,
    required this.before,
    required this.after,
    required this.unit,
    required this.color,
    this.preferHigher = false,
    this.preferLower = false,
  });

  final String label;
  final double before;
  final double after;
  final String unit;
  final Color color;
  final bool preferHigher;
  final bool preferLower;

  @override
  Widget build(BuildContext context) {
    final delta = after - before;
    final roundedDelta = delta.round();
    final deltaSign = roundedDelta > 0 ? '+' : '';
    final isPositiveOutcome = (preferHigher && roundedDelta > 0) ||
        (preferLower && roundedDelta < 0);
    final deltaColor = isPositiveOutcome
        ? AppColors.carbs
        : (roundedDelta == 0 ? AppColors.textMuted : AppColors.textSecondary);

    return Row(
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 74,
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
        ),
        Expanded(
          child: Text(
            '${before.round()} → ${after.round()} $unit',
            style: AppTheme.numericStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: deltaColor.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Text(
            '$deltaSign$roundedDelta $unit',
            style: AppTheme.numericStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: deltaColor,
            ),
          ),
        ),
      ],
    );
  }
}

class _SwapCard extends StatelessWidget {
  const _SwapCard({required this.swap});

  final RecipeOptimizeSwapModel swap;

  @override
  Widget build(BuildContext context) {
    final (actionLabel, actionColor) = switch (swap.action.toLowerCase()) {
      'replace' => ('Remplacer', kAiAccentCyan),
      'adjust' => ('Ajuster', AppColors.fat),
      _ => ('Ajouter', AppColors.carbs),
    };

    final (sourceLabel, sourceColor) = switch (swap.matchSource) {
      'custom' => ('Foyer', kAiAccentIndigo),
      'ciqual' => ('Ciqual', AppColors.calories),
      'off' => ('OFF', AppColors.protein),
      _ => ('À vérifier', AppColors.warning),
    };

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: AppTheme.matteCardDecoration(borderRadius: 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: actionColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  actionLabel,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: actionColor,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: sourceColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  sourceLabel,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: sourceColor,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                '${swap.suggestedQuantityG.round()} g',
                style: AppTheme.numericStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          if (swap.originalIngredient != null &&
              swap.originalIngredient!.trim().isNotEmpty &&
              swap.action.toLowerCase() == 'replace')
            Text(
              '${swap.originalIngredient}  →  ${swap.matchedFood?.name ?? swap.suggestedIngredient}',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            )
          else
            Text(
              swap.matchedFood?.name ?? swap.suggestedIngredient,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
          if (swap.reason.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              swap.reason,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppColors.textSecondary,
                height: 1.3,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
