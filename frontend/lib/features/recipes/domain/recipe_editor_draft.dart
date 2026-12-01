import 'package:malvifactor/features/ai/data/ai_repository.dart';
import 'package:malvifactor/features/food_logger/data/food_repository.dart';
import 'package:malvifactor/features/recipes/data/recipe_repository.dart';

class RecipeDraftIngredient {
  RecipeDraftIngredient({
    required this.quantityG,
    this.food,
    this.rawName,
    this.searchQuery,
    this.matchSource,
    this.fallbackKcal100g = 0.0,
    this.fallbackProtein100g = 0.0,
    this.fallbackFat100g = 0.0,
    this.fallbackCarbs100g = 0.0,
  });

  FoodModel? food;
  double quantityG;
  String? rawName;
  String? searchQuery;
  String? matchSource; // 'custom' | 'ciqual' | 'off' | null
  double fallbackKcal100g;
  double fallbackProtein100g;
  double fallbackFat100g;
  double fallbackCarbs100g;

  bool get isUnmatched => food == null;

  String get displayName {
    final bound = food;
    if (bound != null) return bound.name;
    final raw = rawName?.trim() ?? '';
    if (raw.isNotEmpty) return raw;
    final query = searchQuery?.trim() ?? '';
    if (query.isNotEmpty) return query;
    return 'Ingrédient à vérifier';
  }

  String get initialSearchQuery {
    final q = searchQuery?.trim() ?? '';
    if (q.isNotEmpty) return q;
    final raw = rawName?.trim() ?? '';
    if (raw.isNotEmpty) return raw;
    return food?.name ?? '';
  }

  double get effectiveKcal100g => food?.kcalPer100g ?? fallbackKcal100g;
  double get effectiveProtein100g =>
      food?.proteinPer100g ?? fallbackProtein100g;
  double get effectiveFat100g => food?.fatPer100g ?? fallbackFat100g;
  double get effectiveCarbs100g => food?.carbsPer100g ?? fallbackCarbs100g;
}

class RecipeEditorDraft {
  const RecipeEditorDraft({
    required this.name,
    this.description,
    required this.servingsCount,
    this.isShared = true,
    this.sourceBanner,
    required this.ingredients,
  });

  final String name;
  final String? description;
  final double servingsCount;
  final bool isShared;
  final String? sourceBanner;
  final List<RecipeDraftIngredient> ingredients;
}

RecipeEditorDraft recipeImportToEditorDraft(
  RecipeImportResponseModel imported,
) {
  final ingredients = imported.ingredients
      .map(
        (ing) => RecipeDraftIngredient(
          food: ing.matchedFood,
          quantityG: ing.quantityG > 0 ? ing.quantityG : 50.0,
          rawName: ing.rawName,
          searchQuery: ing.searchQuery.isNotEmpty ? ing.searchQuery : ing.rawName,
          matchSource: ing.matchSource ?? ing.matchedFood?.source,
          fallbackKcal100g: ing.fallbackKcal100g,
          fallbackProtein100g: ing.fallbackProtein100g,
          fallbackFat100g: ing.fallbackFat100g,
          fallbackCarbs100g: ing.fallbackCarbs100g,
        ),
      )
      .toList();

  final unmatched = ingredients.where((e) => e.isUnmatched).length;
  final matched = ingredients.length - unmatched;
  final banner = unmatched > 0
      ? 'Importé par l’IA · $matched associé${matched > 1 ? 's' : ''}, $unmatched à vérifier'
      : 'Importé par l’IA · $matched ingrédient${matched > 1 ? 's' : ''} associé${matched > 1 ? 's' : ''}';

  return RecipeEditorDraft(
    name: imported.name.isNotEmpty ? imported.name : 'Recette importée',
    servingsCount: imported.servings > 0 ? imported.servings.toDouble() : 2.0,
    isShared: true,
    sourceBanner: banner,
    ingredients: ingredients,
  );
}

String _normalizeMatchName(String input) {
  var s = input.toLowerCase().trim();
  const accents = {
    'à': 'a',
    'â': 'a',
    'ä': 'a',
    'á': 'a',
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'ë': 'e',
    'î': 'i',
    'ï': 'i',
    'í': 'i',
    'ô': 'o',
    'ö': 'o',
    'ó': 'o',
    'ù': 'u',
    'û': 'u',
    'ü': 'u',
    'ú': 'u',
    'ç': 'c',
    'œ': 'oe',
    'æ': 'ae',
  };
  final buffer = StringBuffer();
  for (final codeUnit in s.runes) {
    final ch = String.fromCharCode(codeUnit);
    final mapped = accents[ch] ?? ch;
    if (RegExp(r'[a-z0-9]').hasMatch(mapped)) {
      buffer.write(mapped);
    } else {
      buffer.write(' ');
    }
  }
  return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

int _findIngredientIndexByName(
  List<RecipeDraftIngredient> items,
  String? targetName,
) {
  if (targetName == null || targetName.trim().isEmpty) return -1;
  final normTarget = _normalizeMatchName(targetName);
  if (normTarget.isEmpty) return -1;

  // 1) Exact match
  for (var i = 0; i < items.length; i++) {
    if (_normalizeMatchName(items[i].displayName) == normTarget) {
      return i;
    }
  }
  // 2) Substring containment
  for (var i = 0; i < items.length; i++) {
    final normItem = _normalizeMatchName(items[i].displayName);
    if (normItem.contains(normTarget) || normTarget.contains(normItem)) {
      return i;
    }
  }
  // 3) Best token overlap (>= 50%)
  final targetTokens = normTarget
      .split(' ')
      .where((t) => t.length >= 2)
      .toSet();
  if (targetTokens.isEmpty) return -1;

  var bestIdx = -1;
  var bestScore = 0.0;
  for (var i = 0; i < items.length; i++) {
    final itemTokens = _normalizeMatchName(items[i].displayName)
        .split(' ')
        .where((t) => t.length >= 2)
        .toSet();
    if (itemTokens.isEmpty) continue;
    final overlap = targetTokens.intersection(itemTokens).length;
    final score = overlap / targetTokens.length;
    if (score >= 0.5 && score > bestScore) {
      bestScore = score;
      bestIdx = i;
    }
  }
  return bestIdx;
}

RecipeEditorDraft applyOptimizeSwapsToDraft(
  RecipeDetailModel recipe,
  RecipeOptimizeResponseModel result,
) {
  final draftList = recipe.ingredients
      .map(
        (ing) => RecipeDraftIngredient(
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
      )
      .toList();

  for (final swap in result.swaps) {
    final action = swap.action.toLowerCase().trim();
    final qty = swap.suggestedQuantityG > 0 ? swap.suggestedQuantityG : 100.0;

    if (action == 'replace') {
      final idx = _findIngredientIndexByName(draftList, swap.originalIngredient);
      final replacement = RecipeDraftIngredient(
        food: swap.matchedFood,
        quantityG: qty,
        rawName: swap.suggestedIngredient,
        searchQuery: swap.suggestedIngredient,
        matchSource: swap.matchSource ?? swap.matchedFood?.source,
      );
      if (idx >= 0) {
        draftList[idx] = replacement;
      } else {
        draftList.add(replacement);
      }
    } else if (action == 'adjust') {
      final target = (swap.originalIngredient?.trim().isNotEmpty == true)
          ? swap.originalIngredient
          : swap.suggestedIngredient;
      final idx = _findIngredientIndexByName(draftList, target);
      if (idx >= 0) {
        if (swap.suggestedQuantityG <= 0) {
          draftList.removeAt(idx);
        } else {
          draftList[idx].quantityG = swap.suggestedQuantityG;
        }
      } else if (swap.suggestedQuantityG > 0) {
        draftList.add(
          RecipeDraftIngredient(
            food: swap.matchedFood,
            quantityG: qty,
            rawName: swap.suggestedIngredient,
            searchQuery: swap.suggestedIngredient,
            matchSource: swap.matchSource ?? swap.matchedFood?.source,
          ),
        );
      }
    } else {
      // 'add'
      draftList.add(
        RecipeDraftIngredient(
          food: swap.matchedFood,
          quantityG: qty,
          rawName: swap.suggestedIngredient,
          searchQuery: swap.suggestedIngredient,
          matchSource: swap.matchSource ?? swap.matchedFood?.source,
        ),
      );
    }
  }

  final trimmedName = recipe.name.trim();
  final variantName = trimmedName.toLowerCase().contains('(optimisée)')
      ? trimmedName
      : '$trimmedName (Optimisée)';

  final goalLabel = result.goal == 'more_protein'
      ? '+ de protéines'
      : '- de calories';

  return RecipeEditorDraft(
    name: variantName,
    description: result.summary.isNotEmpty ? result.summary : recipe.description,
    servingsCount: recipe.servingsCount > 0 ? recipe.servingsCount : 1.0,
    isShared: recipe.isShared,
    sourceBanner: 'Variante optimisée IA · $goalLabel',
    ingredients: draftList,
  );
}
