import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:malvifactor/features/ai/data/ai_repository.dart';
import 'package:malvifactor/features/ai/presentation/diagnostic_30d_sheet.dart';
import 'package:malvifactor/features/dashboard/providers/dashboard_provider.dart';
import 'package:malvifactor/features/food_logger/data/food_repository.dart';
import 'package:malvifactor/features/food_logger/presentation/meal_ai_estimate_sheet.dart';
import 'package:malvifactor/features/recipes/data/recipe_repository.dart';
import 'package:malvifactor/features/recipes/domain/recipe_editor_draft.dart';
import 'package:malvifactor/features/recipes/presentation/recipe_editor_screen.dart';

FoodModel _sampleFood({
  required String id,
  required String name,
  String source = 'ciqual',
  double kcal = 165,
  double p = 31,
  double f = 3.6,
  double c = 0,
}) {
  return FoodModel(
    id: id,
    source: source,
    name: name,
    kcalPer100g: kcal,
    proteinPer100g: p,
    fatPer100g: f,
    carbsPer100g: c,
    fiberPer100g: 0,
  );
}

void main() {
  group('extractAiToolErrorMessage', () {
    DioException makeError(int statusCode, dynamic data) {
      return DioException(
        requestOptions: RequestOptions(path: '/api/v1/ai/test'),
        response: Response(
          requestOptions: RequestOptions(path: '/api/v1/ai/test'),
          statusCode: statusCode,
          data: data,
        ),
        type: DioExceptionType.badResponse,
      );
    }

    test('surfaces structured 429 quota message cleanly', () {
      final err = makeError(429, {
        'detail': {
          'code': 'ai_quota_exceeded',
          'message': 'Quota IA journalier atteint (15/15). Retour à minuit.',
        },
      });
      expect(
        extractAiToolErrorMessage(err),
        contains('Quota IA journalier atteint'),
      );
    });

    test('surfaces 503 admin kill-switch without offline phrasing', () {
      final err = makeError(503, {
        'detail': {
          'code': 'ai_disabled',
          'message': 'Fonctions IA suspendues par l’administrateur.',
        },
      });
      final msg = extractAiToolErrorMessage(err);
      expect(msg, contains('suspendues'));
      expect(msg.toLowerCase(), isNot(contains('connexion')));
    });

    test('surfaces 400 validation detail for diagnostic < 7 days', () {
      final err = makeError(400, {
        'detail': 'Au moins 7 jours loggés sont requis sur les 30 derniers jours.',
      });
      expect(extractAiToolErrorMessage(err), contains('7 jours'));
    });

    test('handles timeout/connection errors with friendly message', () {
      final err = DioException(
        requestOptions: RequestOptions(path: '/api/v1/ai/menu-scan'),
        type: DioExceptionType.receiveTimeout,
      );
      expect(extractAiToolErrorMessage(err), contains('connexion'));
    });
  });

  group('Recipe AI draft helpers', () {
    test('recipeImportToEditorDraft preserves matched and unmatched rows', () {
      final chicken = _sampleFood(
        id: 'food-chicken',
        name: 'Poulet, blanc, cru',
        source: 'ciqual',
      );
      final imported = RecipeImportResponseModel(
        name: 'Bowl Poulet Teriyaki',
        servings: 2,
        matchedCount: 1,
        unmatchedCount: 1,
        ingredients: [
          ImportedRecipeIngredientModel(
            rawName: '300g blanc de poulet',
            searchQuery: 'blanc de poulet',
            quantityG: 300,
            unmatched: false,
            matchSource: 'ciqual',
            matchedFood: chicken,
          ),
          const ImportedRecipeIngredientModel(
            rawName: '2 c.à.s sauce mirin maison',
            searchQuery: 'sauce mirin',
            quantityG: 30,
            unmatched: true,
            fallbackKcal100g: 220,
            fallbackProtein100g: 1.5,
            fallbackFat100g: 0.2,
            fallbackCarbs100g: 52,
          ),
        ],
      );

      final draft = recipeImportToEditorDraft(imported);
      expect(draft.name, 'Bowl Poulet Teriyaki');
      expect(draft.servingsCount, 2.0);
      expect(draft.sourceBanner, contains('1 à vérifier'));
      expect(draft.ingredients, hasLength(2));
      expect(draft.ingredients[0].isUnmatched, isFalse);
      expect(draft.ingredients[0].food?.id, 'food-chicken');
      expect(draft.ingredients[1].isUnmatched, isTrue);
      expect(draft.ingredients[1].effectiveKcal100g, 220);
      expect(draft.ingredients[1].initialSearchQuery, 'sauce mirin');
    });

    test('applyOptimizeSwapsToDraft applies replace, adjust, and add cleanly', () {
      final baseRecipe = RecipeDetailModel(
        id: 'rec-1',
        name: 'Pâtes à la crème',
        description: 'Recette classique',
        totalWeightG: 400,
        servingsCount: 2,
        kcalPer100g: 240,
        proteinPer100g: 8,
        fatPer100g: 10,
        carbsPer100g: 28,
        isShared: true,
        ingredients: const [
          RecipeIngredientDetailModel(
            id: 'ri-1',
            foodId: 'f-cream',
            foodName: 'Crème fraîche entière 30%',
            source: 'ciqual',
            kcalPer100g: 292,
            proteinPer100g: 2.3,
            fatPer100g: 30,
            carbsPer100g: 3.1,
            quantityG: 150,
            kcal: 438,
            proteinG: 3.5,
            fatG: 45,
            carbsG: 4.7,
          ),
          RecipeIngredientDetailModel(
            id: 'ri-2',
            foodId: 'f-pasta',
            foodName: 'Pâtes sèches',
            source: 'ciqual',
            kcalPer100g: 355,
            proteinPer100g: 12,
            fatPer100g: 1.5,
            carbsPer100g: 72,
            quantityG: 200,
            kcal: 710,
            proteinG: 24,
            fatG: 3,
            carbsG: 144,
          ),
        ],
      );

      final skyr = _sampleFood(
        id: 'f-skyr',
        name: 'Skyr nature 0%',
        source: 'custom',
        kcal: 62,
        p: 10,
        f: 0.2,
        c: 4,
      );
      final chicken = _sampleFood(
        id: 'f-chicken',
        name: 'Blanc de poulet',
        source: 'ciqual',
      );

      final response = RecipeOptimizeResponseModel(
        recipeId: 'rec-1',
        recipeName: 'Pâtes à la crème',
        goal: 'more_protein',
        summary: 'Remplace la crème par du skyr et ajoute du poulet.',
        currentPerServing: const RecipePerServingMacrosModel(
          kcal: 574,
          proteinG: 14,
          fatG: 24,
          carbsG: 74,
        ),
        estimatedNewPerServing: const RecipePerServingMacrosModel(
          kcal: 470,
          proteinG: 42,
          fatG: 4,
          carbsG: 62,
        ),
        swaps: [
          RecipeOptimizeSwapModel(
            action: 'replace',
            originalIngredient: 'Creme fraiche entiere',
            suggestedIngredient: 'Skyr nature 0%',
            suggestedQuantityG: 150,
            reason: 'Moins gras et 4x plus protéiné.',
            matchSource: 'custom',
            matchedFood: skyr,
          ),
          const RecipeOptimizeSwapModel(
            action: 'adjust',
            originalIngredient: 'Pates seches',
            suggestedIngredient: 'Pâtes sèches',
            suggestedQuantityG: 160,
            reason: 'Équilibre les glucides.',
          ),
          RecipeOptimizeSwapModel(
            action: 'add',
            suggestedIngredient: 'Blanc de poulet',
            suggestedQuantityG: 180,
            reason: 'Ajoute 55 g de protéines maigres.',
            matchSource: 'ciqual',
            matchedFood: chicken,
          ),
        ],
      );

      final draft = applyOptimizeSwapsToDraft(baseRecipe, response);
      expect(draft.name, 'Pâtes à la crème (Optimisée)');
      expect(draft.sourceBanner, contains('+ de protéines'));
      expect(draft.ingredients, hasLength(3));
      expect(draft.ingredients[0].food?.id, 'f-skyr');
      expect(draft.ingredients[1].quantityG, 160);
      expect(draft.ingredients[2].food?.id, 'f-chicken');
      expect(draft.ingredients[2].quantityG, 180);
    });
  });

  group('AI Tools v2.0.0 Widgets', () {
    testWidgets('MealAiEstimateSheet toggles to Scanner un menu mode',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dashboardProvider.overrideWith((ref) async {
              throw Exception('no network in unit test');
            }),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const Scaffold(
              body: SingleChildScrollView(child: MealAiEstimateSheet()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Estimer un plat'), findsOneWidget);
      expect(find.text('Scanner un menu 🍽️'), findsOneWidget);

      await tester.tap(find.text('Scanner un menu 🍽️'));
      await tester.pumpAndSettle();

      expect(find.text('Photo de la carte'), findsOneWidget);
      expect(find.text('Trouver le Top 3 de la carte'), findsOneWidget);
    });

    testWidgets('Diagnostic30dSheet displays cached metrics, patterns & plan',
        (tester) async {
      final diag = Diagnostic30dModel(
        id: 'diag-1',
        periodStart: DateTime(2026, 11, 1),
        periodEnd: DateTime(2026, 11, 30),
        createdAt: DateTime(2026, 11, 30, 18, 30),
        canRefresh: false,
        hoursUntilRefresh: 19,
        metrics: const {
          'days_logged': 26,
          'total_days': 30,
          'kcal_adherence_pct': 84.5,
          'protein_adherence_pct': 91.0,
          'weekday_avg': {'kcal': 2080},
          'weekend_avg': {'kcal': 2520},
        },
        headline: 'Excellente constance en semaine, dérive le week-end',
        overview: 'Tes apports protéines sont très solides sur les 30 jours.',
        patterns: const [
          DiagnosticPatternModel(
            emoji: '📅',
            title: 'Écart week-end (+440 kcal)',
            detail: 'Les samedis et dimanches dépassent souvent ta cible.',
          ),
        ],
        actionPlan: const [
          'Planifie un petit-déjeuner protéiné le samedi matin.',
          'Garde 300 kcal de marge le vendredi soir.',
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showDiagnostic30dSheet(
                  context,
                  diagnostic: diag,
                ),
                child: const Text('Ouvrir'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Ouvrir'));
      await tester.pumpAndSettle();

      expect(
        find.text('Excellente constance en semaine, dérive le week-end'),
        findsOneWidget,
      );
      expect(find.text('Écart week-end (+440 kcal)'), findsOneWidget);
      expect(
        find.text('Planifie un petit-déjeuner protéiné le samedi matin.'),
        findsOneWidget,
      );
    });

    testWidgets('RecipeEditorScreen renders AI draft with À vérifier actions',
        (tester) async {
      final draft = RecipeEditorDraft(
        name: 'Curry Express',
        servingsCount: 2,
        sourceBanner: 'Importé par l’IA · 1 associé, 1 à vérifier',
        ingredients: [
          RecipeDraftIngredient(
            food: _sampleFood(
              id: 'f-1',
              name: 'Poulet, blanc, cru',
              source: 'ciqual',
            ),
            quantityG: 200,
            matchSource: 'ciqual',
          ),
          RecipeDraftIngredient(
            quantityG: 50,
            rawName: 'Pâte de curry vert',
            searchQuery: 'pate curry vert',
            fallbackKcal100g: 140,
            fallbackProtein100g: 3,
            fallbackFat100g: 6,
            fallbackCarbs100g: 18,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: RecipeEditorScreen(initialDraft: draft),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Curry Express'), findsOneWidget);

      final verticalScrollable = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      await tester.scrollUntilVisible(
        find.text('Créer perso'),
        220,
        scrollable: verticalScrollable.first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Poulet, blanc, cru'), findsOneWidget);
      expect(find.text('Pâte de curry vert'), findsOneWidget);
      expect(find.text('À vérifier'), findsOneWidget);
      expect(find.text('Remplacer'), findsOneWidget);
      expect(find.text('Créer perso'), findsOneWidget);
    });
  });
}
