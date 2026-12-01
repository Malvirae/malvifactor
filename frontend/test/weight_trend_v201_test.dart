import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:malvifactor/core/config/chart_preferences_provider.dart';
import 'package:malvifactor/features/analytics/presentation/widgets/weight_trend_view.dart';
import 'package:malvifactor/features/analytics/providers/analytics_provider.dart';
import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/more/presentation/widgets/weight_trend_algorithm_card.dart';
import 'package:malvifactor/features/profile/data/profile_repository.dart';

class _RecordingProfileRepository extends ProfileRepository {
  _RecordingProfileRepository() : super(Dio());

  final List<({String mode, bool useGoal})> savedCalls = [];

  @override
  Future<UserProfileModel> updateWeightTrendSettings({
    required String mode,
    required bool useGoal,
  }) async {
    savedCalls.add((mode: mode, useGoal: useGoal));
    return _sampleProfile(mode: mode, useGoal: useGoal);
  }
}

UserProfileModel _sampleProfile({
  String mode = 'v2',
  bool useGoal = false,
}) {
  return UserProfileModel(
    userId: 'user-1',
    sex: 'M',
    birthDate: DateTime(1994, 5, 10),
    heightCm: 178,
    activityLevel: 'moderate',
    goalType: 'lose',
    targetRateKgPerWeek: -0.5,
    proteinPreference: 'high',
    dietStyle: 'balanced',
    checkinDay: 0,
    initialTdeeKcal: 2400,
    currentTdeeKcal: 2450,
    currentCalorieTarget: 1900,
    currentProteinG: 155,
    currentFatG: 63,
    currentCarbsG: 178,
    onboardingCompleted: true,
    weightTrendMode: mode,
    weightTrendUseGoal: useGoal,
    updatedAt: DateTime(2026, 12, 1),
  );
}

CheckinPreviewModel _samplePreview() {
  return CheckinPreviewModel(
    checkinDate: DateTime(2026, 12, 1),
    periodStart: DateTime(2026, 11, 10),
    periodEnd: DateTime(2026, 11, 30),
    avgIntakeKcal: 1920,
    daysLoggedCount: 18,
    startTrendWeightKg: 74.2,
    endTrendWeightKg: 72.18,
    previousTdeeKcal: 2420,
    calculatedTdeeKcal: 2450,
    tdeeDeltaKcal: 30,
    newCalorieTarget: 1900,
    newProteinG: 155,
    newFatG: 63,
    newCarbsG: 178,
    confidence: 'high',
    isDue: false,
  );
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
  });

  group('Weight Trend V2.0.1 models', () {
    test('AnalyticsBundleModel parses scale_weight_kg, daily_slope_kg & mode', () {
      final bundle = AnalyticsBundleModel.fromDynamic({
        'points': [
          {
            'date': '2026-11-28',
            'intake_kcal': 2000,
            'target_kcal': 1900,
            'weight_kg': 72.6,
            'scale_weight_kg': 72.6,
            'trend_weight_kg': 72.24,
            'daily_slope_kg': -0.06,
            'estimated_tdee_kcal': 2450,
          },
          {
            'date': '2026-11-29',
            'intake_kcal': 1950,
            'target_kcal': 1900,
            'weight_kg': null,
            'scale_weight_kg': null,
            'trend_weight_kg': 72.18,
            'daily_slope_kg': -0.06,
            'estimated_tdee_kcal': 2450,
          },
        ],
        'tdee_deltas': {'7': 15},
        'weight_trend_deltas': {'7': -0.42},
        'algorithm_status': 'calibrated',
        'valid_nutrition_days_21d': 18,
        'window_days': 21,
        'weights_in_window_count': 12,
        'weight_trend_mode': 'v2',
        'weight_trend_use_goal': true,
      });

      expect(bundle.weightTrendMode, 'v2');
      expect(bundle.weightTrendUseGoal, isTrue);
      expect(bundle.points, hasLength(2));
      expect(bundle.points[0].scaleWeightKg, 72.6);
      expect(bundle.points[0].trendWeightKg, 72.24);
      expect(bundle.points[0].dailySlopeKg, -0.06);
      expect(bundle.points[1].scaleWeightKg, isNull);
      expect(bundle.points[1].trendWeightKg, 72.18);
    });

    test('UserProfileModel round-trips weight_trend_mode and weight_trend_use_goal', () {
      final profile = _sampleProfile(mode: 'v1', useGoal: true);
      final restored = UserProfileModel.fromJson(profile.toJson());
      expect(restored.weightTrendMode, 'v1');
      expect(restored.weightTrendUseGoal, isTrue);
    });
  });

  group('Weight Trend V2.0.1 widgets', () {
    testWidgets(
      'WeightTrendAlgorithmCard switches V2/V1 and toggles goal integration',
      (tester) async {
        final fakeRepo = _RecordingProfileRepository();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              profileRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(16),
                  child: WeightTrendAlgorithmCard(
                    profile: _sampleProfile(mode: 'v2', useGoal: false),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Algorithme Tendance de poids'), findsOneWidget);
        expect(find.text('V2 (Recommandé)'), findsOneWidget);
        expect(find.text('V1 (Classique)'), findsOneWidget);
        expect(find.text('Intégrer mon objectif au lissage'), findsOneWidget);

        // Toggle goal integration on in V2
        await tester.tap(find.text('Intégrer mon objectif au lissage'));
        await tester.pumpAndSettle();
        expect(fakeRepo.savedCalls.length, 1);
        expect(fakeRepo.savedCalls.last.mode, 'v2');
        expect(fakeRepo.savedCalls.last.useGoal, isTrue);

        // Switch to V1 -> hides goal prior toggle and saves mode='v1'
        await tester.tap(find.text('V1 (Classique)'));
        await tester.pumpAndSettle();
        expect(fakeRepo.savedCalls.length, 2);
        expect(fakeRepo.savedCalls.last.mode, 'v1');
        expect(find.text('Intégrer mon objectif au lissage'), findsNothing);
      },
    );

    testWidgets(
      'WeightTrendDetailView renders smooth Kalman curve badge, scale legend & rate',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();

        final d0 = DateTime(2026, 11, 20);
        final points = List.generate(10, (i) {
          final isGap = i == 4 || i == 5;
          return AnalyticsPointModel(
            date: d0.add(Duration(days: i)),
            intakeKcal: 1950,
            targetKcal: 1900,
            weightKg: isGap ? null : 73.0 - 0.08 * i + (i.isEven ? 0.25 : -0.2),
            scaleWeightKg:
                isGap ? null : 73.0 - 0.08 * i + (i.isEven ? 0.25 : -0.2),
            trendWeightKg: double.parse((73.0 - 0.08 * i).toStringAsFixed(2)),
            dailySlopeKg: -0.06,
            estimatedTdeeKcal: 2450,
          );
        });

        final ctx = FullMetricContext(
          points: points,
          allWeights: const [],
          profile: _sampleProfile(mode: 'v2', useGoal: false),
          preview: _samplePreview(),
          weightTrendDeltas: const {3: -0.24, 7: -0.56},
          weightTrendMode: 'v2',
          weightTrendUseGoal: false,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
            ],
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: Scaffold(
                body: WeightTrendDetailView(ctx: ctx),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('V2 · Kalman + RTS'), findsOneWidget);
        expect(find.text('Pesées balance'), findsOneWidget);

        final scrollable = find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        );
        await tester.scrollUntilVisible(
          find.text('Variation hebdomadaire'),
          240,
          scrollable: scrollable.first,
        );
        await tester.pumpAndSettle();

        // -0.06 kg/day * 7 = -0.42 kg/sem
        expect(find.text('-0,42 kg / sem.'), findsOneWidget);
      },
    );
  });
}
