import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:malvifactor/core/network/dio_client.dart';
import 'package:malvifactor/features/food_logger/data/food_repository.dart';

class RemainingMacroBudgetModel {
  const RemainingMacroBudgetModel({
    required this.targetKcal,
    required this.consumedKcal,
    required this.remainingKcal,
    required this.remainingProteinG,
    required this.remainingFatG,
    required this.remainingCarbsG,
  });

  final double targetKcal;
  final double consumedKcal;
  final double remainingKcal;
  final double remainingProteinG;
  final double remainingFatG;
  final double remainingCarbsG;

  factory RemainingMacroBudgetModel.fromJson(Map<String, dynamic> json) {
    return RemainingMacroBudgetModel(
      targetKcal: (json['target_kcal'] as num?)?.toDouble() ?? 0.0,
      consumedKcal: (json['consumed_kcal'] as num?)?.toDouble() ?? 0.0,
      remainingKcal: (json['remaining_kcal'] as num?)?.toDouble() ?? 0.0,
      remainingProteinG:
          (json['remaining_protein_g'] as num?)?.toDouble() ?? 0.0,
      remainingFatG: (json['remaining_fat_g'] as num?)?.toDouble() ?? 0.0,
      remainingCarbsG: (json['remaining_carbs_g'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class MenuRecommendationModel {
  const MenuRecommendationModel({
    required this.dishName,
    required this.rank,
    required this.fitBadge,
    required this.estimatedKcal,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    required this.reason,
    required this.tip,
  });

  final String dishName;
  final int rank;
  final String fitBadge; // 'Idéal' | 'Très bon choix' | 'Option plaisir'
  final double estimatedKcal;
  final double proteinG;
  final double fatG;
  final double carbsG;
  final String reason;
  final String tip;

  factory MenuRecommendationModel.fromJson(Map<String, dynamic> json) {
    return MenuRecommendationModel(
      dishName: (json['dish_name'] as String? ?? '').trim(),
      rank: (json['rank'] as num?)?.toInt() ?? 1,
      fitBadge: (json['fit_badge'] as String? ?? 'Très bon choix').trim(),
      estimatedKcal: (json['estimated_kcal'] as num?)?.toDouble() ?? 0.0,
      proteinG: (json['protein_g'] as num?)?.toDouble() ?? 0.0,
      fatG: (json['fat_g'] as num?)?.toDouble() ?? 0.0,
      carbsG: (json['carbs_g'] as num?)?.toDouble() ?? 0.0,
      reason: (json['reason'] as String? ?? '').trim(),
      tip: (json['tip'] as String? ?? '').trim(),
    );
  }
}

class MenuScanResponseModel {
  const MenuScanResponseModel({
    required this.summary,
    required this.remainingBudget,
    required this.recommendations,
  });

  final String summary;
  final RemainingMacroBudgetModel remainingBudget;
  final List<MenuRecommendationModel> recommendations;

  factory MenuScanResponseModel.fromJson(Map<String, dynamic> json) {
    return MenuScanResponseModel(
      summary: (json['summary'] as String? ?? '').trim(),
      remainingBudget: RemainingMacroBudgetModel.fromJson(
        (json['remaining_budget'] as Map<String, dynamic>?) ?? const {},
      ),
      recommendations: (json['recommendations'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(MenuRecommendationModel.fromJson)
          .toList(),
    );
  }
}

class DiagnosticPatternModel {
  const DiagnosticPatternModel({
    required this.emoji,
    required this.title,
    required this.detail,
  });

  final String emoji;
  final String title;
  final String detail;

  factory DiagnosticPatternModel.fromJson(Map<String, dynamic> json) {
    return DiagnosticPatternModel(
      emoji: (json['emoji'] as String? ?? '📊').trim(),
      title: (json['title'] as String? ?? '').trim(),
      detail: (json['detail'] as String? ?? '').trim(),
    );
  }
}

class Diagnostic30dModel {
  const Diagnostic30dModel({
    required this.id,
    required this.periodStart,
    required this.periodEnd,
    required this.createdAt,
    required this.canRefresh,
    required this.hoursUntilRefresh,
    required this.metrics,
    required this.headline,
    required this.overview,
    required this.patterns,
    required this.actionPlan,
  });

  final String id;
  final DateTime periodStart;
  final DateTime periodEnd;
  final DateTime createdAt;
  final bool canRefresh;
  final int hoursUntilRefresh;
  final Map<String, dynamic> metrics;
  final String headline;
  final String overview;
  final List<DiagnosticPatternModel> patterns;
  final List<String> actionPlan;

  factory Diagnostic30dModel.fromJson(Map<String, dynamic> json) {
    return Diagnostic30dModel(
      id: json['id'] as String,
      periodStart: DateTime.parse(json['period_start'] as String),
      periodEnd: DateTime.parse(json['period_end'] as String),
      createdAt: DateTime.parse(json['created_at'] as String),
      canRefresh: (json['can_refresh'] as bool?) ?? false,
      hoursUntilRefresh: (json['hours_until_refresh'] as num?)?.toInt() ?? 0,
      metrics: (json['metrics'] as Map<String, dynamic>?) ?? const {},
      headline: (json['headline'] as String? ?? '').trim(),
      overview: (json['overview'] as String? ?? '').trim(),
      patterns: (json['patterns'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(DiagnosticPatternModel.fromJson)
          .toList(),
      actionPlan: (json['action_plan'] as List<dynamic>? ?? const [])
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList(),
    );
  }
}

class DiagnosticLatestModel {
  const DiagnosticLatestModel({
    required this.hasDiagnostic,
    required this.canRefresh,
    required this.hoursUntilRefresh,
    this.diagnostic,
  });

  static const empty = DiagnosticLatestModel(
    hasDiagnostic: false,
    canRefresh: true,
    hoursUntilRefresh: 0,
  );

  final bool hasDiagnostic;
  final bool canRefresh;
  final int hoursUntilRefresh;
  final Diagnostic30dModel? diagnostic;

  factory DiagnosticLatestModel.fromJson(Map<String, dynamic> json) {
    final diagJson = json['diagnostic'] as Map<String, dynamic>?;
    return DiagnosticLatestModel(
      hasDiagnostic: (json['has_diagnostic'] as bool?) ?? (diagJson != null),
      canRefresh: (json['can_refresh'] as bool?) ?? true,
      hoursUntilRefresh: (json['hours_until_refresh'] as num?)?.toInt() ?? 0,
      diagnostic:
          diagJson != null ? Diagnostic30dModel.fromJson(diagJson) : null,
    );
  }
}

class ImportedRecipeIngredientModel {
  const ImportedRecipeIngredientModel({
    required this.rawName,
    required this.searchQuery,
    required this.quantityG,
    required this.unmatched,
    this.matchSource,
    this.matchedFood,
    this.fallbackKcal100g = 0.0,
    this.fallbackProtein100g = 0.0,
    this.fallbackFat100g = 0.0,
    this.fallbackCarbs100g = 0.0,
  });

  final String rawName;
  final String searchQuery;
  final double quantityG;
  final bool unmatched;
  final String? matchSource; // 'custom' | 'ciqual' | 'off'
  final FoodModel? matchedFood;
  final double fallbackKcal100g;
  final double fallbackProtein100g;
  final double fallbackFat100g;
  final double fallbackCarbs100g;

  factory ImportedRecipeIngredientModel.fromJson(Map<String, dynamic> json) {
    final foodJson = json['matched_food'] as Map<String, dynamic>?;
    return ImportedRecipeIngredientModel(
      rawName: (json['raw_name'] as String? ?? '').trim(),
      searchQuery: (json['search_query'] as String? ?? '').trim(),
      quantityG: (json['quantity_g'] as num?)?.toDouble() ?? 50.0,
      unmatched: (json['unmatched'] as bool?) ?? (foodJson == null),
      matchSource: json['match_source'] as String?,
      matchedFood: foodJson != null ? FoodModel.fromJson(foodJson) : null,
      fallbackKcal100g: (json['fallback_kcal_100g'] as num?)?.toDouble() ?? 0.0,
      fallbackProtein100g:
          (json['fallback_protein_100g'] as num?)?.toDouble() ?? 0.0,
      fallbackFat100g: (json['fallback_fat_100g'] as num?)?.toDouble() ?? 0.0,
      fallbackCarbs100g:
          (json['fallback_carbs_100g'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class RecipeImportResponseModel {
  const RecipeImportResponseModel({
    required this.name,
    required this.servings,
    required this.matchedCount,
    required this.unmatchedCount,
    required this.ingredients,
  });

  final String name;
  final int servings;
  final int matchedCount;
  final int unmatchedCount;
  final List<ImportedRecipeIngredientModel> ingredients;

  factory RecipeImportResponseModel.fromJson(Map<String, dynamic> json) {
    return RecipeImportResponseModel(
      name: (json['name'] as String? ?? 'Recette importée').trim(),
      servings: (json['servings'] as num?)?.toInt() ?? 2,
      matchedCount: (json['matched_count'] as num?)?.toInt() ?? 0,
      unmatchedCount: (json['unmatched_count'] as num?)?.toInt() ?? 0,
      ingredients: (json['ingredients'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ImportedRecipeIngredientModel.fromJson)
          .toList(),
    );
  }
}

class RecipePerServingMacrosModel {
  const RecipePerServingMacrosModel({
    required this.kcal,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
  });

  final double kcal;
  final double proteinG;
  final double fatG;
  final double carbsG;

  factory RecipePerServingMacrosModel.fromJson(Map<String, dynamic> json) {
    return RecipePerServingMacrosModel(
      kcal: (json['kcal'] as num?)?.toDouble() ?? 0.0,
      proteinG: (json['protein_g'] as num?)?.toDouble() ?? 0.0,
      fatG: (json['fat_g'] as num?)?.toDouble() ?? 0.0,
      carbsG: (json['carbs_g'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class RecipeOptimizeSwapModel {
  const RecipeOptimizeSwapModel({
    required this.action,
    this.originalIngredient,
    required this.suggestedIngredient,
    required this.suggestedQuantityG,
    required this.reason,
    this.matchSource,
    this.matchedFood,
  });

  final String action; // 'replace' | 'adjust' | 'add'
  final String? originalIngredient;
  final String suggestedIngredient;
  final double suggestedQuantityG;
  final String reason;
  final String? matchSource;
  final FoodModel? matchedFood;

  factory RecipeOptimizeSwapModel.fromJson(Map<String, dynamic> json) {
    final foodJson = json['matched_food'] as Map<String, dynamic>?;
    return RecipeOptimizeSwapModel(
      action: (json['action'] as String? ?? 'replace').trim(),
      originalIngredient: json['original_ingredient'] as String?,
      suggestedIngredient:
          (json['suggested_ingredient'] as String? ?? '').trim(),
      suggestedQuantityG:
          (json['suggested_quantity_g'] as num?)?.toDouble() ?? 100.0,
      reason: (json['reason'] as String? ?? '').trim(),
      matchSource: json['match_source'] as String?,
      matchedFood: foodJson != null ? FoodModel.fromJson(foodJson) : null,
    );
  }
}

class RecipeOptimizeResponseModel {
  const RecipeOptimizeResponseModel({
    required this.recipeId,
    required this.recipeName,
    required this.goal,
    required this.summary,
    required this.currentPerServing,
    required this.estimatedNewPerServing,
    required this.swaps,
  });

  final String recipeId;
  final String recipeName;
  final String goal; // 'more_protein' | 'fewer_calories'
  final String summary;
  final RecipePerServingMacrosModel currentPerServing;
  final RecipePerServingMacrosModel estimatedNewPerServing;
  final List<RecipeOptimizeSwapModel> swaps;

  factory RecipeOptimizeResponseModel.fromJson(Map<String, dynamic> json) {
    return RecipeOptimizeResponseModel(
      recipeId: json['recipe_id'] as String,
      recipeName: (json['recipe_name'] as String? ?? '').trim(),
      goal: (json['goal'] as String? ?? 'more_protein').trim(),
      summary: (json['summary'] as String? ?? '').trim(),
      currentPerServing: RecipePerServingMacrosModel.fromJson(
        (json['current_per_serving'] as Map<String, dynamic>?) ?? const {},
      ),
      estimatedNewPerServing: RecipePerServingMacrosModel.fromJson(
        (json['estimated_new_per_serving'] as Map<String, dynamic>?) ??
            const {},
      ),
      swaps: (json['swaps'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(RecipeOptimizeSwapModel.fromJson)
          .toList(),
    );
  }
}

/// Extract a clear user-facing French message for all AI endpoints, including
/// HTTP 429 quota limits and HTTP 503 admin kill-switch / unconfigured errors.
String extractAiToolErrorMessage(Object error) {
  if (error is DioException) {
    final status = error.response?.statusCode;
    final data = error.response?.data;

    String? detailMessage;
    String? detailCode;
    if (data is Map) {
      final detail = data['detail'];
      if (detail is String && detail.trim().isNotEmpty) {
        detailMessage = detail.trim();
      } else if (detail is Map) {
        detailCode = detail['code']?.toString();
        final msg = detail['message']?.toString();
        if (msg != null && msg.trim().isNotEmpty) {
          detailMessage = msg.trim();
        }
      }
    }

    if (status == 429) {
      return detailMessage ??
          'Quota IA journalier atteint. Remise à zéro à minuit (00h00).';
    }
    if (status == 503 ||
        detailCode == 'ai_disabled' ||
        detailCode == 'ai_not_configured') {
      return detailMessage ??
          'Les fonctions IA sont temporairement désactivées ou non configurées.';
    }
    if (status == 400 || status == 413 || status == 403 || status == 404) {
      return detailMessage ?? 'Requête invalide pour l’assistant IA.';
    }
    if (status == 502) {
      return detailMessage ??
          'L’assistant IA n’a pas pu interpréter cette demande. Réessaie dans un instant.';
    }
    if (error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout) {
      return 'Serveur inaccessible ou délai dépassé. Vérifie ta connexion internet.';
    }
    if (detailMessage != null) return detailMessage;
  }
  return 'Erreur lors de l’appel IA ($error).';
}

class AiRepository {
  AiRepository(this._dio);

  final Dio _dio;

  Future<MenuScanResponseModel> scanRestaurantMenu({
    required Uint8List imageBytes,
    String filename = 'menu.jpg',
    String? note,
    CancelToken? cancelToken,
  }) async {
    final fields = <String, dynamic>{
      'image': MultipartFile.fromBytes(imageBytes, filename: filename),
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    };
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/ai/menu-scan',
      data: FormData.fromMap(fields),
      cancelToken: cancelToken,
      options: Options(
        sendTimeout: const Duration(seconds: 25),
        receiveTimeout: const Duration(seconds: 40),
      ),
    );
    return MenuScanResponseModel.fromJson(res.data!);
  }

  Future<DiagnosticLatestModel> fetchLatestDiagnostic30d() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/v1/ai/diagnostic-30d/latest',
    );
    return DiagnosticLatestModel.fromJson(res.data ?? const {});
  }

  Future<Diagnostic30dModel> generateDiagnostic30d({
    CancelToken? cancelToken,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/ai/diagnostic-30d',
      cancelToken: cancelToken,
      options: Options(
        receiveTimeout: const Duration(seconds: 40),
      ),
    );
    return Diagnostic30dModel.fromJson(res.data!);
  }

  Future<RecipeImportResponseModel> importRecipe({
    String? text,
    Uint8List? imageBytes,
    String filename = 'recipe.jpg',
    CancelToken? cancelToken,
  }) async {
    final fields = <String, dynamic>{
      if (text != null && text.trim().isNotEmpty) 'text': text.trim(),
      if (imageBytes != null && imageBytes.isNotEmpty)
        'image': MultipartFile.fromBytes(imageBytes, filename: filename),
    };
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/ai/recipe-import',
      data: FormData.fromMap(fields),
      cancelToken: cancelToken,
      options: Options(
        sendTimeout: const Duration(seconds: 25),
        receiveTimeout: const Duration(seconds: 40),
      ),
    );
    return RecipeImportResponseModel.fromJson(res.data!);
  }

  Future<RecipeOptimizeResponseModel> optimizeRecipe({
    required String recipeId,
    required String goal,
    CancelToken? cancelToken,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/ai/recipe-optimize',
      data: {
        'recipe_id': recipeId,
        'goal': goal,
      },
      cancelToken: cancelToken,
      options: Options(
        receiveTimeout: const Duration(seconds: 40),
      ),
    );
    return RecipeOptimizeResponseModel.fromJson(res.data!);
  }
}

final aiRepositoryProvider = Provider<AiRepository>(
  (ref) => AiRepository(ref.watch(dioProvider)),
);

final latestDiagnostic30dProvider =
    FutureProvider<DiagnosticLatestModel>((ref) async {
  try {
    return await ref.watch(aiRepositoryProvider).fetchLatestDiagnostic30d();
  } catch (_) {
    return DiagnosticLatestModel.empty;
  }
});
