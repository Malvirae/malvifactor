import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:malvifactor/features/auth/data/auth_repository.dart';
import 'package:malvifactor/features/auth/providers/auth_provider.dart';
import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/more/presentation/health_sync_screen.dart';
import 'package:malvifactor/features/more/presentation/more_screen.dart';
import 'package:malvifactor/features/more/presentation/widgets/weight_trend_algorithm_card.dart';
import 'package:malvifactor/features/profile/data/profile_repository.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';
import 'package:malvifactor/features/strategy/data/strategy_repository.dart';
import 'package:malvifactor/features/strategy/presentation/strategy_screen.dart';

class _FakeAuthNotifier extends AuthNotifier {
  _FakeAuthNotifier(super.ref, super.repo) {
    state = AuthState.authenticated(
      UserModel(
        id: 'user-1',
        email: 'axel@malvifactor.app',
        username: 'axel',
        displayName: 'Axel',
        isAdmin: false,
        isActive: true,
        createdAt: DateTime(2026, 1, 1),
      ),
    );
  }

  @override
  Future<void> restoreSession() async {}
}

class _FakeStrategyRepository extends StrategyRepository {
  _FakeStrategyRepository({
    required this.onFetchById,
  }) : super(Dio());

  final Future<WeeklyRecapModel> Function(String checkinId) onFetchById;
  final List<String> requestedIds = [];

  @override
  Future<WeeklyRecapModel> fetchCheckinWeeklyRecap(String checkinId) {
    requestedIds.add(checkinId);
    return onFetchById(checkinId);
  }
}

UserProfileModel _sampleProfile() {
  return UserProfileModel(
    userId: 'user-1',
    sex: 'M',
    birthDate: DateTime(1994, 5, 10),
    heightCm: 178,
    activityLevel: 'moderate',
    goalType: 'lose',
    targetRateKgPerWeek: -0.4,
    proteinPreference: 'high',
    dietStyle: 'balanced',
    checkinDay: 0,
    initialTdeeKcal: 2500,
    currentTdeeKcal: 2565,
    currentCalorieTarget: 2165,
    currentProteinG: 160,
    currentFatG: 65,
    currentCarbsG: 235,
    onboardingCompleted: true,
    weightTrendMode: 'v2',
    weightTrendUseGoal: true,
    updatedAt: DateTime(2026, 12, 1),
  );
}

CheckinPreviewModel _samplePreview() {
  return CheckinPreviewModel(
    checkinDate: DateTime(2026, 12, 1),
    periodStart: DateTime(2026, 11, 10),
    periodEnd: DateTime(2026, 11, 30),
    avgIntakeKcal: 2140,
    daysLoggedCount: 19,
    startTrendWeightKg: 76.2,
    endTrendWeightKg: 75.4,
    previousTdeeKcal: 2530,
    calculatedTdeeKcal: 2565,
    tdeeDeltaKcal: 35,
    newCalorieTarget: 2165,
    newProteinG: 160,
    newFatG: 65,
    newCarbsG: 235,
    confidence: 'high',
    isDue: false,
  );
}

WeeklyCheckinModel _sampleCheckin({
  required String id,
  required DateTime date,
  required double targetKcal,
  required double tdee,
}) {
  return WeeklyCheckinModel(
    id: id,
    checkinDate: date,
    periodStart: date.subtract(const Duration(days: 21)),
    periodEnd: date.subtract(const Duration(days: 1)),
    avgIntakeKcal: 2120,
    daysLoggedCount: 18,
    startTrendWeightKg: 76.1,
    endTrendWeightKg: 75.5,
    calculatedTdeeKcal: tdee,
    newCalorieTarget: targetKcal,
    newProteinG: 160,
    newFatG: 65,
    newCarbsG: 235,
    accepted: true,
  );
}

WeeklyRecapModel _sampleRecap({
  required DateTime start,
  required DateTime end,
}) {
  return WeeklyRecapModel(
    periodStart: start,
    periodEnd: end,
    loggedDays: 7,
    daysOnTarget: 6,
    avgKcal: 2135,
    avgProteinG: 162,
    avgFatG: 64,
    avgCarbsG: 228,
    targetKcal: 2165,
    targetProteinG: 160,
    trendWeightStartKg: 75.8,
    trendWeightEndKg: 75.4,
    trendWeightDeltaKg: -0.4,
    tdeeStartKcal: 2530,
    tdeeEndKcal: 2565,
    tdeeDeltaKcal: 35,
    dailyStatus: [
      for (var i = 0; i < 7; i++)
        WeeklyRecapDayModel(
          date: start.add(Duration(days: i)),
          dayLetter: const ['L', 'M', 'M', 'J', 'V', 'S', 'D'][i],
          kcal: 2135,
          targetKcal: 2165,
          status: 'on_target',
        ),
    ],
    coachNarrative: const CoachNarrativeModel(
      headline: 'Excellente régularité cette semaine',
      summary: 'Tu as suivi tes apports 7 jours sur 7.',
      tdeeExplanation: 'Ta dépense estimée a progressé de +35 kcal.',
      highlights: [
        CoachHighlightModel(emoji: '🎯', text: '6 jours sur cible'),
      ],
    ),
  );
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
  });

  testWidgets(
    'StrategyScreen removes algorithm card, ignores taps on row text, and opens read-only recap ONLY via dedicated icon button',
    (tester) async {
      final completer = Completer<WeeklyRecapModel>();
      final fakeRepo = _FakeStrategyRepository(
        onFetchById: (_) => completer.future,
      );

      final older = _sampleCheckin(
        id: 'checkin-nov23',
        date: DateTime(2026, 11, 23),
        targetKcal: 2100,
        tdee: 2510,
      );
      final newer = _sampleCheckin(
        id: 'checkin-nov30',
        date: DateTime(2026, 11, 30),
        targetKcal: 2165,
        tdee: 2565,
      );

      final data = StrategyData(
        profile: _sampleProfile(),
        preview: _samplePreview(),
        // Intentionally unsorted to verify defensive newest-to-oldest ordering
        history: [older, newer],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            strategyRepositoryProvider.overrideWithValue(fakeRepo),
            strategyProvider.overrideWith((ref) async => data),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const StrategyScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Algorithm card must no longer be in StrategyScreen
      expect(find.byType(WeightTrendAlgorithmCard), findsNothing);
      expect(find.text('Algorithme Tendance de poids'), findsNothing);

      // Scroll down to Historique des check-ins
      final scrollable = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      await tester.scrollUntilVisible(
        find.text('2100 kcal'),
        260,
        scrollable: scrollable.first,
      );
      await tester.pumpAndSettle();

      // Newest check-in (30 nov.) appears strictly above older check-in (23 nov.)
      final newerY = tester.getTopLeft(find.text('2165 kcal')).dy;
      final olderY = tester.getTopLeft(find.text('2100 kcal')).dy;
      expect(newerY, lessThan(olderY));

      // Tapping the date, TDEE text, or calorie target MUST NOT trigger recap fetch
      await tester.tap(find.text('2165 kcal'));
      await tester.pump();
      await tester.tap(find.text('TDEE 2565 kcal · 18 j loggés'));
      await tester.pump();
      expect(fakeRepo.requestedIds, isEmpty);

      // Every history row has its discrete 36x36 recap icon button with tooltip
      final iconButtons = find.byIcon(Icons.summarize_outlined);
      expect(iconButtons, findsNWidgets(2));
      expect(find.byTooltip('Bilan de la semaine'), findsNWidgets(2));

      // Tap ONLY the dedicated icon button on the first (newest) check-in
      await tester.tap(iconButtons.first);
      await tester.pump();

      expect(fakeRepo.requestedIds, ['checkin-nov30']);
      // Discrete loading spinner shown while fetching
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // Complete the API response and verify read-only modal opens
      completer.complete(
        _sampleRecap(
          start: DateTime(2026, 11, 23),
          end: DateTime(2026, 11, 29),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Bilan de ta semaine'), findsOneWidget);
      expect(find.text('Semaine du 23/11 au 29/11'), findsOneWidget);
      expect(find.text('Fermer'), findsOneWidget);
    },
  );

  testWidgets(
    'MoreScreen keeps list clean without WeightTrendAlgorithmCard, and HealthSyncScreen hosts it',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(
              (ref) => _FakeAuthNotifier(
                ref,
                AuthRepository(
                  dio: Dio(),
                  storage: const FlutterSecureStorage(),
                ),
              ),
            ),
            profileProvider.overrideWith(
              (ref) => ProfileNotifier(
                ref,
                ProfileRepository(Dio()),
                autoLoad: false,
              )..setProfile(_sampleProfile()),
            ),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const MoreScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(WeightTrendAlgorithmCard), findsNothing);
      expect(find.text('Algorithme Tendance de poids'), findsNothing);

      // Navigate into Santé & Synchronisation (Données & Synchronisation)
      await tester.tap(find.text('Santé & Synchronisation'));
      await tester.pumpAndSettle();

      expect(find.byType(HealthSyncScreen), findsOneWidget);
      expect(find.text('Données & Synchronisation'), findsOneWidget);

      final scrollable = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      await tester.scrollUntilVisible(
        find.text('Algorithme Tendance de poids'),
        220,
        scrollable: scrollable.first,
      );
      await tester.pumpAndSettle();

      expect(find.byType(WeightTrendAlgorithmCard), findsOneWidget);
      expect(find.text('V2 (Recommandé)'), findsOneWidget);
      expect(find.text('V1 (Classique)'), findsOneWidget);
      expect(find.text('Intégrer mon objectif au lissage'), findsOneWidget);
    },
  );
}
