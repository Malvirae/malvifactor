import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:malvifactor/features/analytics/providers/analytics_provider.dart';
import 'package:malvifactor/features/dashboard/providers/dashboard_provider.dart';
import 'package:malvifactor/features/food_logger/data/food_repository.dart';
import 'package:malvifactor/features/journal/presentation/journal_screen.dart';
import 'package:malvifactor/features/recipes/data/recipe_repository.dart';

final foodSuggestionsProvider =
    FutureProvider.family<FoodSuggestionsResponseModel, int>(
  (ref, targetHour) async {
    return ref
        .watch(foodRepositoryProvider)
        .fetchSuggestions(targetHour: targetHour, limitPicks: 5);
  },
);

class BasketItem {
  const BasketItem({
    required this.localId,
    required this.itemType,
    this.source,
    this.category,
    this.foodId,
    this.recipeId,
    this.customName,
    required this.name,
    this.brand,
    required this.quantityG,
    required this.kcalPer100g,
    required this.proteinPer100g,
    required this.fatPer100g,
    required this.carbsPer100g,
    required this.kcal,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    this.servingSizeG,
    this.servingLabel,
    this.recipeServings,
    this.recipeTotalWeightG,
    this.recipeServingWeightG,
  });

  final String localId;
  final String itemType; // 'standard' | 'custom' | 'recipe' | 'quick'
  final String? source;
  final String? category;
  final String? foodId;
  final String? recipeId;
  final String? customName;
  final String name;
  final String? brand;
  final double quantityG;
  final double kcalPer100g;
  final double proteinPer100g;
  final double fatPer100g;
  final double carbsPer100g;
  final double kcal;
  final double proteinG;
  final double fatG;
  final double carbsG;
  final double? servingSizeG;
  final String? servingLabel;
  final double? recipeServings;
  final double? recipeTotalWeightG;
  final double? recipeServingWeightG;

  bool get isQuickAdd => itemType == 'quick';
  bool get isRecipe => itemType == 'recipe';
  double? get effectiveServingWeightG =>
      isRecipe ? recipeServingWeightG : servingSizeG;

  BasketItem withServing({
    required double? servingSizeG,
    required String? servingLabel,
  }) {
    return BasketItem(
      localId: localId,
      itemType: itemType,
      source: source,
      category: category,
      foodId: foodId,
      recipeId: recipeId,
      customName: customName,
      name: name,
      brand: brand,
      quantityG: quantityG,
      kcalPer100g: kcalPer100g,
      proteinPer100g: proteinPer100g,
      fatPer100g: fatPer100g,
      carbsPer100g: carbsPer100g,
      kcal: kcal,
      proteinG: proteinG,
      fatG: fatG,
      carbsG: carbsG,
      servingSizeG: servingSizeG,
      servingLabel: servingLabel,
      recipeServings: recipeServings,
      recipeTotalWeightG: recipeTotalWeightG,
      recipeServingWeightG: recipeServingWeightG,
    );
  }

  BasketItem withQuantity(double newQtyG) {
    if (isQuickAdd) {
      if (quantityG > 0 && newQtyG > 0) {
        final factor = newQtyG / 100.0;
        return BasketItem(
          localId: localId,
          itemType: itemType,
          source: source,
          category: category,
          foodId: foodId,
          recipeId: recipeId,
          customName: customName,
          name: name,
          brand: brand,
          quantityG: newQtyG,
          kcalPer100g: kcalPer100g,
          proteinPer100g: proteinPer100g,
          fatPer100g: fatPer100g,
          carbsPer100g: carbsPer100g,
          kcal: double.parse((kcalPer100g * factor).toStringAsFixed(1)),
          proteinG: double.parse((proteinPer100g * factor).toStringAsFixed(1)),
          fatG: double.parse((fatPer100g * factor).toStringAsFixed(1)),
          carbsG: double.parse((carbsPer100g * factor).toStringAsFixed(1)),
          servingSizeG: servingSizeG,
          servingLabel: servingLabel,
          recipeServings: recipeServings,
          recipeTotalWeightG: recipeTotalWeightG,
          recipeServingWeightG: recipeServingWeightG,
        );
      }
      final newScale100 = newQtyG > 0 ? 100.0 / newQtyG : 1.0;
      return BasketItem(
        localId: localId,
        itemType: itemType,
        source: source,
        category: category,
        foodId: foodId,
        recipeId: recipeId,
        customName: customName,
        name: name,
        brand: brand,
        quantityG: newQtyG,
        kcalPer100g: kcal * newScale100,
        proteinPer100g: proteinG * newScale100,
        fatPer100g: fatG * newScale100,
        carbsPer100g: carbsG * newScale100,
        kcal: kcal,
        proteinG: proteinG,
        fatG: fatG,
        carbsG: carbsG,
        servingSizeG: servingSizeG,
        servingLabel: servingLabel,
        recipeServings: recipeServings,
        recipeTotalWeightG: recipeTotalWeightG,
        recipeServingWeightG: recipeServingWeightG,
      );
    }
    final factor = newQtyG / 100.0;
    return BasketItem(
      localId: localId,
      itemType: itemType,
      source: source,
      category: category,
      foodId: foodId,
      recipeId: recipeId,
      customName: customName,
      name: name,
      brand: brand,
      quantityG: newQtyG,
      kcalPer100g: kcalPer100g,
      proteinPer100g: proteinPer100g,
      fatPer100g: fatPer100g,
      carbsPer100g: carbsPer100g,
      kcal: kcalPer100g * factor,
      proteinG: proteinPer100g * factor,
      fatG: fatPer100g * factor,
      carbsG: carbsPer100g * factor,
      servingSizeG: servingSizeG,
      servingLabel: servingLabel,
      recipeServings: recipeServings,
      recipeTotalWeightG: recipeTotalWeightG,
      recipeServingWeightG: recipeServingWeightG,
    );
  }

  Map<String, dynamic> toBatchPayloadItem() {
    if (foodId != null) {
      return {
        'food_id': foodId,
        'quantity_g': quantityG,
      };
    }
    if (recipeId != null) {
      return {
        'recipe_id': recipeId,
        'quantity_g': quantityG,
      };
    }
    return {
      'custom_name': customName ?? name,
      if (quantityG > 0) 'quantity_g': quantityG,
      'kcal': kcal,
      'protein_g': proteinG,
      'fat_g': fatG,
      'carbs_g': carbsG,
    };
  }
}

class BasketSubmitResult {
  const BasketSubmitResult({
    this.error,
    this.sharedWithNames = const [],
  });

  final String? error;
  final List<String> sharedWithNames;

  bool get isSuccess => error == null;
}

class FoodBasketState {
  const FoodBasketState({
    required this.targetDate,
    required this.targetHour,
    this.items = const [],
    this.isSubmitting = false,
    this.shareWithHousehold = false,
  });

  final DateTime targetDate;
  final int targetHour;
  final List<BasketItem> items;
  final bool isSubmitting;
  final bool shareWithHousehold;

  double get totalKcal => items.fold(0.0, (sum, i) => sum + i.kcal);
  double get totalProteinG => items.fold(0.0, (sum, i) => sum + i.proteinG);
  double get totalFatG => items.fold(0.0, (sum, i) => sum + i.fatG);
  double get totalCarbsG => items.fold(0.0, (sum, i) => sum + i.carbsG);
  int get itemCount => items.length;

  int countFor({String? foodId, String? recipeId, String? quickName}) {
    if (foodId != null) {
      return items.where((i) => i.foodId == foodId).length;
    }
    if (recipeId != null) {
      return items.where((i) => i.recipeId == recipeId).length;
    }
    if (quickName != null) {
      final norm = quickName.trim().toLowerCase();
      return items
          .where((i) => i.isQuickAdd && i.name.trim().toLowerCase() == norm)
          .length;
    }
    return 0;
  }

  FoodBasketState copyWith({
    DateTime? targetDate,
    int? targetHour,
    List<BasketItem>? items,
    bool? isSubmitting,
    bool? shareWithHousehold,
  }) {
    return FoodBasketState(
      targetDate: targetDate ?? this.targetDate,
      targetHour: targetHour ?? this.targetHour,
      items: items ?? this.items,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      shareWithHousehold: shareWithHousehold ?? this.shareWithHousehold,
    );
  }
}

class FoodBasketNotifier extends StateNotifier<FoodBasketState> {
  FoodBasketNotifier(this._ref)
      : super(
          FoodBasketState(
            targetDate: DateTime.now(),
            targetHour: DateTime.now().hour,
          ),
        );

  final Ref _ref;
  int _seq = 0;

  String _nextId() => 'basket_${DateTime.now().microsecondsSinceEpoch}_${_seq++}';

  void initSession(DateTime date, int hour) {
    state = FoodBasketState(
      targetDate: date,
      targetHour: hour.clamp(0, 23),
      items: const [],
      isSubmitting: false,
      shareWithHousehold: false,
    );
  }

  void setTargetHour(int hour) {
    state = state.copyWith(targetHour: hour.clamp(0, 23));
  }

  void setShareWithHousehold(bool share) {
    state = state.copyWith(shareWithHousehold: share);
  }

  void addItem(BasketItem item) {
    state = state.copyWith(items: [...state.items, item]);
  }

  void addFood(FoodModel food, {double? quantityG}) {
    final qty = (quantityG != null && quantityG > 0)
        ? quantityG
        : food.defaultQuantityG;
    final factor = qty / 100.0;
    final isRecipe = food.source == 'recipe';
    addItem(
      BasketItem(
        localId: _nextId(),
        itemType: isRecipe
            ? 'recipe'
            : (food.source == 'custom' ? 'custom' : 'standard'),
        source: food.source,
        category: food.category,
        foodId: isRecipe ? null : food.id,
        recipeId: isRecipe ? food.id : null,
        name: food.name,
        brand: food.brand,
        quantityG: qty,
        kcalPer100g: food.kcalPer100g,
        proteinPer100g: food.proteinPer100g,
        fatPer100g: food.fatPer100g,
        carbsPer100g: food.carbsPer100g,
        kcal: food.kcalPer100g * factor,
        proteinG: food.proteinPer100g * factor,
        fatG: food.fatPer100g * factor,
        carbsG: food.carbsPer100g * factor,
        servingSizeG: isRecipe ? null : food.servingSizeG,
        servingLabel: isRecipe ? null : food.servingLabel,
        recipeServings: isRecipe ? food.servings : null,
        recipeTotalWeightG: isRecipe ? food.totalWeightG : null,
        recipeServingWeightG: isRecipe ? food.servingWeightG : null,
      ),
    );
  }

  void addRecipe(RecipeSummaryModel recipe, {double? quantityG}) {
    final defaultPortionG = recipe.resolvedServingWeightG ?? 100.0;
    final qty = (quantityG != null && quantityG > 0) ? quantityG : defaultPortionG;
    final factor = qty / 100.0;
    addItem(
      BasketItem(
        localId: _nextId(),
        itemType: 'recipe',
        source: 'recipe',
        recipeId: recipe.id,
        name: recipe.name,
        quantityG: qty,
        kcalPer100g: recipe.kcalPer100g,
        proteinPer100g: recipe.proteinPer100g,
        fatPer100g: recipe.fatPer100g,
        carbsPer100g: recipe.carbsPer100g,
        kcal: recipe.kcalPer100g * factor,
        proteinG: recipe.proteinPer100g * factor,
        fatG: recipe.fatPer100g * factor,
        carbsG: recipe.carbsPer100g * factor,
        recipeServings: recipe.servingsCount,
        recipeTotalWeightG: recipe.totalWeightG,
        recipeServingWeightG: recipe.resolvedServingWeightG,
      ),
    );
  }

  void addSuggestion(FoodSuggestionItemModel suggestion, {double? quantityG}) {
    if (suggestion.isQuickAdd) {
      addQuickAdd(
        name: suggestion.name,
        kcal: suggestion.previewKcal,
        proteinG: suggestion.previewProteinG,
        fatG: suggestion.previewFatG,
        carbsG: suggestion.previewCarbsG,
        quantityG: suggestion.lastQuantityG,
      );
      return;
    }
    final qty = (quantityG != null && quantityG > 0)
        ? quantityG
        : suggestion.lastQuantityG;
    final factor = qty / 100.0;
    addItem(
      BasketItem(
        localId: _nextId(),
        itemType: suggestion.itemType,
        source: suggestion.source,
        category: suggestion.category,
        foodId: suggestion.isRecipe ? null : suggestion.id,
        recipeId: suggestion.isRecipe ? suggestion.id : null,
        name: suggestion.name,
        brand: suggestion.brand,
        quantityG: qty,
        kcalPer100g: suggestion.kcalPer100g,
        proteinPer100g: suggestion.proteinPer100g,
        fatPer100g: suggestion.fatPer100g,
        carbsPer100g: suggestion.carbsPer100g,
        kcal: suggestion.kcalPer100g * factor,
        proteinG: suggestion.proteinPer100g * factor,
        fatG: suggestion.fatPer100g * factor,
        carbsG: suggestion.carbsPer100g * factor,
        servingSizeG: suggestion.isRecipe ? null : suggestion.servingSizeG,
        servingLabel: suggestion.isRecipe ? null : suggestion.servingLabel,
        recipeServings: suggestion.isRecipe ? suggestion.servings : null,
        recipeTotalWeightG: suggestion.isRecipe ? suggestion.totalWeightG : null,
        recipeServingWeightG:
            suggestion.isRecipe ? suggestion.servingWeightG : null,
      ),
    );
  }

  void addQuickAdd({
    required String name,
    required double kcal,
    required double proteinG,
    required double fatG,
    required double carbsG,
    double quantityG = 0.0,
  }) {
    final safeQty = quantityG > 0 ? quantityG : 0.0;
    final per100Factor = safeQty > 0 ? 100.0 / safeQty : 1.0;
    addItem(
      BasketItem(
        localId: _nextId(),
        itemType: 'quick',
        source: 'quick_add',
        customName: name.trim(),
        name: name.trim(),
        quantityG: safeQty,
        kcalPer100g: kcal * per100Factor,
        proteinPer100g: proteinG * per100Factor,
        fatPer100g: fatG * per100Factor,
        carbsPer100g: carbsG * per100Factor,
        kcal: kcal,
        proteinG: proteinG,
        fatG: fatG,
        carbsG: carbsG,
      ),
    );
  }

  void updateItemQuantity(String localId, double newQtyG) {
    if (newQtyG <= 0) return;
    state = state.copyWith(
      items: [
        for (final item in state.items)
          if (item.localId == localId) item.withQuantity(newQtyG) else item,
      ],
    );
  }

  void updateFoodServingInBasket(
    String foodId, {
    required double? servingSizeG,
    required String? servingLabel,
  }) {
    state = state.copyWith(
      items: [
        for (final item in state.items)
          if (item.foodId == foodId)
            item.withServing(
              servingSizeG: servingSizeG,
              servingLabel: servingLabel,
            )
          else
            item,
      ],
    );
  }

  void removeItem(String localId) {
    state = state.copyWith(
      items: state.items.where((i) => i.localId != localId).toList(),
    );
  }

  void clearBasket() {
    state = state.copyWith(
      items: const [],
      isSubmitting: false,
      shareWithHousehold: false,
    );
  }

  Future<BasketSubmitResult> submitBasket() async {
    if (state.items.isEmpty || state.isSubmitting) {
      return const BasketSubmitResult();
    }
    final shouldShare = state.shareWithHousehold;
    state = state.copyWith(isSubmitting: true);
    try {
      final sharedNames = await _ref.read(foodRepositoryProvider).batchCreateLogs(
            loggedDate: state.targetDate,
            loggedTime: TimeOfDay(hour: state.targetHour, minute: 0),
            items: state.items.map((e) => e.toBatchPayloadItem()).toList(),
            shareWithHousehold: shouldShare,
          );
      _ref.invalidate(
        journalDayByDateProvider(journalDateKey(state.targetDate)),
      );
      _ref.invalidate(
        journalWeekLoggedDaysProvider(journalWeekKey(state.targetDate)),
      );
      _ref.invalidate(dashboardProvider);
      _ref.invalidate(fullMetricContextProvider);
      _ref.invalidate(foodSuggestionsProvider);
      clearBasket();
      return BasketSubmitResult(sharedWithNames: sharedNames);
    } catch (e) {
      state = state.copyWith(isSubmitting: false);
      return BasketSubmitResult(error: e.toString());
    }
  }
}

final foodBasketProvider =
    StateNotifierProvider<FoodBasketNotifier, FoodBasketState>(
  (ref) => FoodBasketNotifier(ref),
);
