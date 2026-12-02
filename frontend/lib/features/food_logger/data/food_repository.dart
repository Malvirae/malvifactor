import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:malvifactor/core/network/dio_client.dart';
import 'package:malvifactor/features/food_logger/data/nutrition_label_parser.dart';

class FoodModel {
  const FoodModel({
    required this.id,
    required this.source,
    this.category,
    this.externalId,
    required this.name,
    this.brand,
    this.stores,
    this.servingSizeG,
    this.servingLabel,
    required this.kcalPer100g,
    required this.proteinPer100g,
    required this.fatPer100g,
    required this.carbsPer100g,
    required this.fiberPer100g,
    this.lastQuantityG,
    this.servings,
    this.totalWeightG,
    this.servingWeightG,
    this.kcalPerServing,
    this.proteinPerServing,
    this.fatPerServing,
    this.carbsPerServing,
  });

  final String id;
  final String source;
  final String? category;
  final String? externalId;
  final String name;
  final String? brand;
  final String? stores;
  final double? servingSizeG;
  final String? servingLabel;
  final double kcalPer100g;
  final double proteinPer100g;
  final double fatPer100g;
  final double carbsPer100g;
  final double fiberPer100g;
  final double? lastQuantityG;
  final double? servings;
  final double? totalWeightG;
  final double? servingWeightG;
  final double? kcalPerServing;
  final double? proteinPerServing;
  final double? fatPerServing;
  final double? carbsPerServing;

  bool get isRecipe => source == 'recipe';
  bool get hasServing => servingSizeG != null && servingSizeG! > 0;
  double? get effectiveServingWeightG =>
      isRecipe ? servingWeightG : (hasServing ? servingSizeG : null);

  double get defaultQuantityG => (lastQuantityG != null && lastQuantityG! > 0)
      ? lastQuantityG!
      : ((servingWeightG != null && servingWeightG! > 0)
          ? servingWeightG!
          : (hasServing ? servingSizeG! : 100.0));

  FoodModel copyWithServing({
    required double? servingSizeG,
    required String? servingLabel,
  }) {
    return FoodModel(
      id: id,
      source: source,
      category: category,
      externalId: externalId,
      name: name,
      brand: brand,
      stores: stores,
      servingSizeG: servingSizeG,
      servingLabel: servingLabel,
      kcalPer100g: kcalPer100g,
      proteinPer100g: proteinPer100g,
      fatPer100g: fatPer100g,
      carbsPer100g: carbsPer100g,
      fiberPer100g: fiberPer100g,
      lastQuantityG: lastQuantityG,
      servings: servings,
      totalWeightG: totalWeightG,
      servingWeightG: servingWeightG,
      kcalPerServing: kcalPerServing,
      proteinPerServing: proteinPerServing,
      fatPerServing: fatPerServing,
      carbsPerServing: carbsPerServing,
    );
  }

  factory FoodModel.fromJson(Map<String, dynamic> json) {
    return FoodModel(
      id: json['id'] as String,
      source: json['source'] as String,
      category: json['category'] as String?,
      externalId: json['external_id'] as String?,
      name: json['name'] as String,
      brand: json['brand'] as String?,
      stores: json['stores'] as String?,
      servingSizeG: (json['serving_size_g'] as num?)?.toDouble(),
      servingLabel: json['serving_label'] as String?,
      kcalPer100g: (json['kcal_per_100g'] as num).toDouble(),
      proteinPer100g: (json['protein_per_100g'] as num).toDouble(),
      fatPer100g: (json['fat_per_100g'] as num).toDouble(),
      carbsPer100g: (json['carbs_per_100g'] as num).toDouble(),
      fiberPer100g: (json['fiber_per_100g'] as num).toDouble(),
      lastQuantityG: (json['last_quantity_g'] as num?)?.toDouble(),
      servings: (json['servings'] as num?)?.toDouble(),
      totalWeightG: (json['total_weight_g'] as num?)?.toDouble(),
      servingWeightG: (json['serving_weight_g'] as num?)?.toDouble(),
      kcalPerServing: (json['kcal_per_serving'] as num?)?.toDouble(),
      proteinPerServing: (json['protein_per_serving'] as num?)?.toDouble(),
      fatPerServing: (json['fat_per_serving'] as num?)?.toDouble(),
      carbsPerServing: (json['carbs_per_serving'] as num?)?.toDouble(),
    );
  }
}

class FoodSuggestionItemModel {
  const FoodSuggestionItemModel({
    required this.id,
    required this.itemType,
    required this.source,
    this.category,
    required this.name,
    this.brand,
    this.stores,
    this.servingSizeG,
    this.servingLabel,
    required this.kcalPer100g,
    required this.proteinPer100g,
    required this.fatPer100g,
    required this.carbsPer100g,
    required this.fiberPer100g,
    required this.lastQuantityG,
    this.lastServingLabel,
    required this.previewKcal,
    required this.previewProteinG,
    required this.previewFatG,
    required this.previewCarbsG,
    required this.lastLoggedAt,
    required this.timesLoggedAtHour,
    this.servings,
    this.totalWeightG,
    this.servingWeightG,
    this.kcalPerServing,
    this.proteinPerServing,
    this.fatPerServing,
    this.carbsPerServing,
  });

  final String id;
  final String itemType; // 'standard' | 'custom' | 'recipe' | 'quick_add'
  final String source; // 'ciqual' | 'off' | 'custom' | 'recipe' | 'quick_add'
  final String? category;
  final String name;
  final String? brand;
  final String? stores;
  final double? servingSizeG;
  final String? servingLabel;
  final double kcalPer100g;
  final double proteinPer100g;
  final double fatPer100g;
  final double carbsPer100g;
  final double fiberPer100g;
  final double lastQuantityG;
  final String? lastServingLabel;
  final double previewKcal;
  final double previewProteinG;
  final double previewFatG;
  final double previewCarbsG;
  final DateTime lastLoggedAt;
  final int timesLoggedAtHour;
  final double? servings;
  final double? totalWeightG;
  final double? servingWeightG;
  final double? kcalPerServing;
  final double? proteinPerServing;
  final double? fatPerServing;
  final double? carbsPerServing;

  bool get isRecipe => itemType == 'recipe';
  bool get isQuickAdd => itemType == 'quick_add';

  FoodModel toFoodModel() => FoodModel(
        id: id,
        source: source,
        category: category,
        name: name,
        brand: brand,
        stores: stores,
        servingSizeG: servingSizeG,
        servingLabel: servingLabel,
        kcalPer100g: kcalPer100g,
        proteinPer100g: proteinPer100g,
        fatPer100g: fatPer100g,
        carbsPer100g: carbsPer100g,
        fiberPer100g: fiberPer100g,
        lastQuantityG: lastQuantityG,
        servings: servings,
        totalWeightG: totalWeightG,
        servingWeightG: servingWeightG,
        kcalPerServing: kcalPerServing,
        proteinPerServing: proteinPerServing,
        fatPerServing: fatPerServing,
        carbsPerServing: carbsPerServing,
      );

  factory FoodSuggestionItemModel.fromJson(Map<String, dynamic> json) {
    return FoodSuggestionItemModel(
      id: json['id'] as String,
      itemType: json['item_type'] as String,
      source: json['source'] as String,
      category: json['category'] as String?,
      name: json['name'] as String,
      brand: json['brand'] as String?,
      stores: json['stores'] as String?,
      servingSizeG: (json['serving_size_g'] as num?)?.toDouble(),
      servingLabel: json['serving_label'] as String?,
      kcalPer100g: (json['kcal_per_100g'] as num).toDouble(),
      proteinPer100g: (json['protein_per_100g'] as num).toDouble(),
      fatPer100g: (json['fat_per_100g'] as num).toDouble(),
      carbsPer100g: (json['carbs_per_100g'] as num).toDouble(),
      fiberPer100g: (json['fiber_per_100g'] as num?)?.toDouble() ?? 0.0,
      lastQuantityG: (json['last_quantity_g'] as num).toDouble(),
      lastServingLabel: json['last_serving_label'] as String?,
      previewKcal: (json['preview_kcal'] as num).toDouble(),
      previewProteinG: (json['preview_protein_g'] as num).toDouble(),
      previewFatG: (json['preview_fat_g'] as num).toDouble(),
      previewCarbsG: (json['preview_carbs_g'] as num).toDouble(),
      lastLoggedAt: DateTime.parse(json['last_logged_at'] as String),
      timesLoggedAtHour: (json['times_logged_at_hour'] as num?)?.toInt() ?? 0,
      servings: (json['servings'] as num?)?.toDouble(),
      totalWeightG: (json['total_weight_g'] as num?)?.toDouble(),
      servingWeightG: (json['serving_weight_g'] as num?)?.toDouble(),
      kcalPerServing: (json['kcal_per_serving'] as num?)?.toDouble(),
      proteinPerServing: (json['protein_per_serving'] as num?)?.toDouble(),
      fatPerServing: (json['fat_per_serving'] as num?)?.toDouble(),
      carbsPerServing: (json['carbs_per_serving'] as num?)?.toDouble(),
    );
  }
}

class FoodSuggestionsResponseModel {
  const FoodSuggestionsResponseModel({
    required this.targetHour,
    required this.timePicks,
    required this.recentFoods,
  });

  final int targetHour;
  final List<FoodSuggestionItemModel> timePicks;
  final List<FoodSuggestionItemModel> recentFoods;

  factory FoodSuggestionsResponseModel.fromJson(Map<String, dynamic> json) {
    return FoodSuggestionsResponseModel(
      targetHour: (json['target_hour'] as num).toInt(),
      timePicks: (json['time_picks'] as List<dynamic>? ?? const [])
          .map((e) =>
              FoodSuggestionItemModel.fromJson(e as Map<String, dynamic>))
          .toList(),
      recentFoods: (json['recent_foods'] as List<dynamic>? ?? const [])
          .map((e) =>
              FoodSuggestionItemModel.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

class GroupedFoodItemModel {
  const GroupedFoodItemModel({
    required this.id,
    required this.itemType,
    required this.source,
    this.category,
    required this.name,
    this.brand,
    this.stores,
    this.servingSizeG,
    this.servingLabel,
    required this.kcalPer100g,
    required this.proteinPer100g,
    required this.fatPer100g,
    required this.carbsPer100g,
    required this.fiberPer100g,
    this.lastQuantityG,
    this.servings,
    this.totalWeightG,
    this.servingWeightG,
    this.kcalPerServing,
    this.proteinPerServing,
    this.fatPerServing,
    this.carbsPerServing,
    required this.previewKcal,
    required this.previewProteinG,
    required this.previewFatG,
    required this.previewCarbsG,
    this.timesLogged = 0,
  });

  final String id;
  final String itemType; // 'standard' | 'custom' | 'recipe' | 'quick_add'
  final String source;
  final String? category;
  final String name;
  final String? brand;
  final String? stores;
  final double? servingSizeG;
  final String? servingLabel;
  final double kcalPer100g;
  final double proteinPer100g;
  final double fatPer100g;
  final double carbsPer100g;
  final double fiberPer100g;
  final double? lastQuantityG;
  final double? servings;
  final double? totalWeightG;
  final double? servingWeightG;
  final double? kcalPerServing;
  final double? proteinPerServing;
  final double? fatPerServing;
  final double? carbsPerServing;
  final double previewKcal;
  final double previewProteinG;
  final double previewFatG;
  final double previewCarbsG;
  final int timesLogged;

  bool get isRecipe => itemType == 'recipe';
  bool get isQuickAdd => itemType == 'quick_add';

  bool get hasServing => servingSizeG != null && servingSizeG! > 0;

  double get defaultQuantityG => (lastQuantityG != null && lastQuantityG! > 0)
      ? lastQuantityG!
      : ((servingWeightG != null && servingWeightG! > 0)
          ? servingWeightG!
          : (hasServing ? servingSizeG! : 100.0));

  FoodModel toFoodModel() => FoodModel(
        id: id,
        source: source,
        category: category,
        name: name,
        brand: brand,
        stores: stores,
        servingSizeG: servingSizeG,
        servingLabel: servingLabel,
        kcalPer100g: kcalPer100g,
        proteinPer100g: proteinPer100g,
        fatPer100g: fatPer100g,
        carbsPer100g: carbsPer100g,
        fiberPer100g: fiberPer100g,
        lastQuantityG: lastQuantityG,
        servings: servings,
        totalWeightG: totalWeightG,
        servingWeightG: servingWeightG,
        kcalPerServing: kcalPerServing,
        proteinPerServing: proteinPerServing,
        fatPerServing: fatPerServing,
        carbsPerServing: carbsPerServing,
      );

  factory GroupedFoodItemModel.fromJson(Map<String, dynamic> json) {
    return GroupedFoodItemModel(
      id: json['id'] as String,
      itemType: json['item_type'] as String,
      source: json['source'] as String,
      category: json['category'] as String?,
      name: json['name'] as String,
      brand: json['brand'] as String?,
      stores: json['stores'] as String?,
      servingSizeG: (json['serving_size_g'] as num?)?.toDouble(),
      servingLabel: json['serving_label'] as String?,
      kcalPer100g: (json['kcal_per_100g'] as num).toDouble(),
      proteinPer100g: (json['protein_per_100g'] as num).toDouble(),
      fatPer100g: (json['fat_per_100g'] as num).toDouble(),
      carbsPer100g: (json['carbs_per_100g'] as num).toDouble(),
      fiberPer100g: (json['fiber_per_100g'] as num?)?.toDouble() ?? 0.0,
      lastQuantityG: (json['last_quantity_g'] as num?)?.toDouble(),
      servings: (json['servings'] as num?)?.toDouble(),
      totalWeightG: (json['total_weight_g'] as num?)?.toDouble(),
      servingWeightG: (json['serving_weight_g'] as num?)?.toDouble(),
      kcalPerServing: (json['kcal_per_serving'] as num?)?.toDouble(),
      proteinPerServing: (json['protein_per_serving'] as num?)?.toDouble(),
      fatPerServing: (json['fat_per_serving'] as num?)?.toDouble(),
      carbsPerServing: (json['carbs_per_serving'] as num?)?.toDouble(),
      previewKcal: (json['preview_kcal'] as num).toDouble(),
      previewProteinG: (json['preview_protein_g'] as num).toDouble(),
      previewFatG: (json['preview_fat_g'] as num).toDouble(),
      previewCarbsG: (json['preview_carbs_g'] as num).toDouble(),
      timesLogged: (json['times_logged'] as num?)?.toInt() ?? 0,
    );
  }
}

class GroupedFoodSectionModel {
  const GroupedFoodSectionModel({
    required this.total,
    required this.items,
  });

  final int total;
  final List<GroupedFoodItemModel> items;

  static const empty = GroupedFoodSectionModel(total: 0, items: []);

  factory GroupedFoodSectionModel.fromJson(Map<String, dynamic> json) {
    return GroupedFoodSectionModel(
      total: (json['total'] as num?)?.toInt() ?? 0,
      items: (json['items'] as List<dynamic>? ?? const [])
          .map((e) => GroupedFoodItemModel.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

class GroupedFoodSearchResponseModel {
  const GroupedFoodSearchResponseModel({
    required this.query,
    required this.scope,
    this.history,
    this.custom,
    this.common,
    this.openfoodfacts,
  });

  final String query;
  final String scope;
  final GroupedFoodSectionModel? history;
  final GroupedFoodSectionModel? custom;
  final GroupedFoodSectionModel? common;
  final GroupedFoodSectionModel? openfoodfacts;

  factory GroupedFoodSearchResponseModel.fromJson(Map<String, dynamic> json) {
    return GroupedFoodSearchResponseModel(
      query: (json['query'] as String?) ?? '',
      scope: (json['scope'] as String?) ?? 'all',
      history: json['history'] != null
          ? GroupedFoodSectionModel.fromJson(
              json['history'] as Map<String, dynamic>,
            )
          : null,
      custom: json['custom'] != null
          ? GroupedFoodSectionModel.fromJson(
              json['custom'] as Map<String, dynamic>,
            )
          : null,
      common: json['common'] != null
          ? GroupedFoodSectionModel.fromJson(
              json['common'] as Map<String, dynamic>,
            )
          : null,
      openfoodfacts: json['openfoodfacts'] != null
          ? GroupedFoodSectionModel.fromJson(
              json['openfoodfacts'] as Map<String, dynamic>,
            )
          : null,
    );
  }
}

class MealAiBreakdownItemModel {
  const MealAiBreakdownItemModel({
    required this.item,
    required this.weightG,
    required this.kcal,
  });

  final String item;
  final double weightG;
  final double kcal;

  factory MealAiBreakdownItemModel.fromJson(Map<String, dynamic> json) {
    return MealAiBreakdownItemModel(
      item: (json['item'] as String? ?? '').trim(),
      weightG: (json['weight_g'] as num?)?.toDouble() ?? 0.0,
      kcal: (json['kcal'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class MealAiEstimateModel {
  const MealAiEstimateModel({
    required this.name,
    required this.estimatedWeightG,
    required this.kcal,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    this.fiberG = 0.0,
    this.confidence = 'medium',
    this.notes = '',
    this.breakdown = const [],
    this.warnings = const [],
  });

  final String name;
  final double estimatedWeightG;
  final double kcal;
  final double proteinG;
  final double fatG;
  final double carbsG;
  final double fiberG;
  final String confidence; // 'high' | 'medium' | 'low'
  final String notes;
  final List<MealAiBreakdownItemModel> breakdown;
  final List<String> warnings;

  factory MealAiEstimateModel.fromJson(Map<String, dynamic> json) {
    return MealAiEstimateModel(
      name: (json['name'] as String? ?? 'Repas estimé (IA)').trim(),
      estimatedWeightG:
          (json['estimated_weight_g'] as num?)?.toDouble() ?? 100.0,
      kcal: (json['kcal'] as num?)?.toDouble() ?? 0.0,
      proteinG: (json['protein_g'] as num?)?.toDouble() ?? 0.0,
      fatG: (json['fat_g'] as num?)?.toDouble() ?? 0.0,
      carbsG: (json['carbs_g'] as num?)?.toDouble() ?? 0.0,
      fiberG: (json['fiber_g'] as num?)?.toDouble() ?? 0.0,
      confidence: (json['confidence'] as String? ?? 'medium').toLowerCase(),
      notes: (json['notes'] as String? ?? '').trim(),
      breakdown: (json['breakdown'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(MealAiBreakdownItemModel.fromJson)
          .where((b) => b.item.isNotEmpty)
          .toList(),
      warnings: (json['warnings'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList(),
    );
  }
}

class FoodRepository {
  FoodRepository(this._dio);

  final Dio _dio;

  String _formatTime(TimeOfDay t) {
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '$hh:$mm:00';
  }

  Future<FoodSuggestionsResponseModel> fetchSuggestions({
    required int targetHour,
    int limitPicks = 5,
    int limitRecent = 30,
  }) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/v1/foods/suggestions',
      queryParameters: {
        'target_hour': targetHour,
        'limit_picks': limitPicks,
        'limit_recent': limitRecent,
      },
    );
    return FoodSuggestionsResponseModel.fromJson(res.data!);
  }

  Future<List<FoodModel>> searchFoods(String query, {int limit = 30}) async {
    final res = await _dio.get<List<dynamic>>(
      '/api/v1/foods/search',
      queryParameters: {'q': query, 'limit': limit},
    );
    return (res.data ?? const [])
        .map((e) => FoodModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<GroupedFoodSearchResponseModel> searchFoodsGrouped(
    String query, {
    String scope = 'all',
    int limitPerGroup = 25,
  }) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/v1/foods/search/grouped',
      queryParameters: {
        'q': query,
        'scope': scope,
        'limit_per_group': limitPerGroup,
      },
    );
    return GroupedFoodSearchResponseModel.fromJson(res.data!);
  }

  Future<FoodModel> getFoodByBarcode(String barcode) async {
    final clean = barcode.trim();
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/v1/foods/barcode/$clean',
    );
    return FoodModel.fromJson(res.data!);
  }

  Future<ParsedNutritionLabel> parseNutritionLabelImage({
    required Uint8List imageBytes,
    String filename = 'label.jpg',
    CancelToken? cancelToken,
  }) async {
    final formData = FormData.fromMap({
      'file': MultipartFile.fromBytes(
        imageBytes,
        filename: filename,
      ),
    });
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/foods/parse-label',
      data: formData,
      cancelToken: cancelToken,
      options: Options(
        sendTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 30),
      ),
    );
    return ParsedNutritionLabel.fromJson(res.data!);
  }

  Future<MealAiEstimateModel> estimateMealWithAi({
    String? description,
    Uint8List? imageBytes,
    String filename = 'meal.jpg',
    CancelToken? cancelToken,
  }) async {
    final cleanDesc = description?.trim();
    final fields = <String, dynamic>{};
    if (cleanDesc != null && cleanDesc.isNotEmpty) {
      fields['description'] = cleanDesc;
    }
    if (imageBytes != null && imageBytes.isNotEmpty) {
      fields['image'] = MultipartFile.fromBytes(
        imageBytes,
        filename: filename,
      );
    }
    final formData = FormData.fromMap(fields);
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/foods/estimate-ai',
      data: formData,
      cancelToken: cancelToken,
      options: Options(
        sendTimeout: const Duration(seconds: 25),
        receiveTimeout: const Duration(seconds: 35),
      ),
    );
    return MealAiEstimateModel.fromJson(res.data!);
  }

  Future<FoodModel> updateFoodServing({
    required String foodId,
    required double? servingSizeG,
    String? servingLabel,
  }) async {
    final res = await _dio.patch<Map<String, dynamic>>(
      '/api/v1/foods/$foodId/serving',
      data: {
        'serving_size_g': servingSizeG,
        'serving_label':
            servingSizeG == null ? null : (servingLabel?.trim().isNotEmpty == true ? servingLabel!.trim() : null),
      },
    );
    return FoodModel.fromJson(res.data!);
  }

  Future<FoodModel> createCustomFood({
    required String name,
    String? brand,
    String? externalId,
    double? servingSizeG,
    String? servingLabel,
    required double kcalPer100g,
    required double proteinPer100g,
    required double fatPer100g,
    required double carbsPer100g,
    double fiberPer100g = 0.0,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/foods',
      data: {
        'name': name,
        if (brand != null && brand.trim().isNotEmpty) 'brand': brand.trim(),
        if (externalId != null && externalId.trim().isNotEmpty)
          'external_id': externalId.trim(),
        if (servingSizeG != null && servingSizeG > 0)
          'serving_size_g': servingSizeG,
        if (servingSizeG != null &&
            servingSizeG > 0 &&
            servingLabel != null &&
            servingLabel.trim().isNotEmpty)
          'serving_label': servingLabel.trim(),
        'kcal_per_100g': kcalPer100g,
        'protein_per_100g': proteinPer100g,
        'fat_per_100g': fatPer100g,
        'carbs_per_100g': carbsPer100g,
        'fiber_per_100g': fiberPer100g,
      },
    );
    return FoodModel.fromJson(res.data!);
  }

  Future<List<FoodModel>> listCustomFoods() async {
    final res = await _dio.get<List<dynamic>>('/api/v1/foods/custom');
    return (res.data ?? const [])
        .map((e) => FoodModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<FoodModel> updateCustomFood({
    required String foodId,
    required String name,
    String? brand,
    String? externalId,
    bool updateExternalId = false,
    double? servingSizeG,
    String? servingLabel,
    bool updateServing = true,
    required double kcalPer100g,
    required double proteinPer100g,
    required double fatPer100g,
    required double carbsPer100g,
    required double fiberPer100g,
  }) async {
    final res = await _dio.put<Map<String, dynamic>>(
      '/api/v1/foods/$foodId',
      data: {
        'name': name.trim(),
        'brand': brand?.trim() ?? '',
        if (updateExternalId) 'external_id': externalId?.trim() ?? '',
        if (updateServing) 'serving_size_g': servingSizeG,
        if (updateServing)
          'serving_label': servingSizeG == null
              ? null
              : (servingLabel?.trim().isNotEmpty == true
                  ? servingLabel!.trim()
                  : null),
        'kcal_per_100g': kcalPer100g,
        'protein_per_100g': proteinPer100g,
        'fat_per_100g': fatPer100g,
        'carbs_per_100g': carbsPer100g,
        'fiber_per_100g': fiberPer100g,
      },
    );
    return FoodModel.fromJson(res.data!);
  }

  Future<void> deleteCustomFood(String foodId) async {
    await _dio.delete<void>('/api/v1/foods/$foodId');
  }

  Future<FoodModel> customizeFood({
    required String foodId,
    required String name,
    String? brand,
    double? servingSizeG,
    String? servingLabel,
    bool updateServing = false,
    required double kcalPer100g,
    required double proteinPer100g,
    required double fatPer100g,
    required double carbsPer100g,
    double? fiberPer100g,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/foods/$foodId/customize',
      data: {
        'name': name.trim(),
        if (brand != null) 'brand': brand.trim(),
        if (updateServing) 'serving_size_g': servingSizeG,
        if (updateServing)
          'serving_label': servingSizeG == null
              ? null
              : (servingLabel?.trim().isNotEmpty == true
                  ? servingLabel!.trim()
                  : null),
        'kcal_per_100g': kcalPer100g,
        'protein_per_100g': proteinPer100g,
        'fat_per_100g': fatPer100g,
        'carbs_per_100g': carbsPer100g,
        if (fiberPer100g != null) 'fiber_per_100g': fiberPer100g,
      },
    );
    return FoodModel.fromJson(res.data!);
  }

  List<String> _parseSharedWithNames(Map<String, dynamic>? data) {
    final raw = data?['shared_with_names'];
    if (raw is! List) return const [];
    return raw
        .map((e) => e.toString().trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  Future<List<String>> logFood({
    required DateTime loggedDate,
    required TimeOfDay loggedTime,
    required String foodId,
    required double quantityG,
    bool shareWithHousehold = false,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/logs',
      data: {
        'logged_date': DateFormat('yyyy-MM-dd').format(loggedDate),
        'logged_time': _formatTime(loggedTime),
        'food_id': foodId,
        'quantity_g': quantityG,
        if (shareWithHousehold) 'share_with_household': true,
      },
    );
    return _parseSharedWithNames(res.data);
  }

  Future<List<String>> logRecipe({
    required DateTime loggedDate,
    required TimeOfDay loggedTime,
    required String recipeId,
    required double quantityG,
    bool shareWithHousehold = false,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/logs',
      data: {
        'logged_date': DateFormat('yyyy-MM-dd').format(loggedDate),
        'logged_time': _formatTime(loggedTime),
        'recipe_id': recipeId,
        'quantity_g': quantityG,
        if (shareWithHousehold) 'share_with_household': true,
      },
    );
    return _parseSharedWithNames(res.data);
  }

  Future<List<String>> logQuickAdd({
    required DateTime loggedDate,
    required TimeOfDay loggedTime,
    required String customName,
    double? quantityG,
    required double kcal,
    required double proteinG,
    required double fatG,
    required double carbsG,
    bool shareWithHousehold = false,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/logs',
      data: {
        'logged_date': DateFormat('yyyy-MM-dd').format(loggedDate),
        'logged_time': _formatTime(loggedTime),
        'custom_name': customName,
        if (quantityG != null && quantityG > 0) 'quantity_g': quantityG,
        'kcal': kcal,
        'protein_g': proteinG,
        'fat_g': fatG,
        'carbs_g': carbsG,
        if (shareWithHousehold) 'share_with_household': true,
      },
    );
    return _parseSharedWithNames(res.data);
  }

  Future<List<String>> batchCreateLogs({
    required DateTime loggedDate,
    required TimeOfDay loggedTime,
    required List<Map<String, dynamic>> items,
    bool shareWithHousehold = false,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/logs/batch',
      data: {
        'logged_date': DateFormat('yyyy-MM-dd').format(loggedDate),
        'logged_time': _formatTime(loggedTime),
        'items': items,
        if (shareWithHousehold) 'share_with_household': true,
      },
    );
    return _parseSharedWithNames(res.data);
  }
}

final foodRepositoryProvider = Provider<FoodRepository>(
  (ref) => FoodRepository(ref.watch(dioProvider)),
);

final customFoodsProvider = FutureProvider<List<FoodModel>>((ref) {
  return ref.watch(foodRepositoryProvider).listCustomFoods();
});
