import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/journal/data/journal_repository.dart';
import 'package:malvifactor/features/journal/presentation/journal_screen.dart';
import 'package:malvifactor/features/journal/presentation/widgets/swipe_to_reveal_delete_card.dart';
import 'package:malvifactor/features/profile/data/profile_repository.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';

FoodLogItemModel _classicLog({
  String id = 'log-cookie',
  String name = 'Cookie Té Salé',
  String time = '12:15:00',
  double qty = 100,
  double kcal = 470,
}) {
  return FoodLogItemModel(
    id: id,
    loggedDate: '2026-12-02',
    loggedTime: time,
    foodId: 'food-cookie-1',
    displayName: name,
    source: 'openfoodfacts',
    quantityG: qty,
    kcal: kcal,
    proteinG: 6.5,
    fatG: 22.0,
    carbsG: 61.5,
  );
}

FoodLogItemModel _recipeLog() {
  return const FoodLogItemModel(
    id: 'log-recipe',
    loggedDate: '2026-12-02',
    loggedTime: '12:30:00',
    recipeId: 'recipe-gratin-1',
    displayName: 'Gratin de pâtes',
    source: 'recipe',
    quantityG: 320,
    recipeServings: 4,
    recipeTotalWeightG: 1280,
    recipeServingWeightG: 320,
    kcal: 512,
    proteinG: 28,
    fatG: 16,
    carbsG: 64,
  );
}

FoodLogItemModel _freeLog({double quantityG = 250}) {
  return FoodLogItemModel(
    id: 'log-free',
    loggedDate: '2026-12-02',
    loggedTime: '19:45:00',
    customName: 'Ramen maison',
    displayName: 'Ramen maison',
    source: 'quick_add',
    quantityG: quantityG,
    kcal: 640,
    proteinG: 32,
    fatG: 21,
    carbsG: 78,
  );
}

class _InMemoryDashboardRepository extends DashboardRepository {
  _InMemoryDashboardRepository(this.entriesByDate) : super(Dio());

  final Map<String, List<FoodLogItemModel>> entriesByDate;

  @override
  Future<DayLogsModel> fetchDayLogs(DateTime date) async {
    final key = journalDateKey(date);
    final list = List<FoodLogItemModel>.from(entriesByDate[key] ?? const []);
    final totals = MacroSummaryModel(
      kcal: list.fold<double>(0, (s, e) => s + e.kcal),
      proteinG: list.fold<double>(0, (s, e) => s + e.proteinG),
      fatG: list.fold<double>(0, (s, e) => s + e.fatG),
      carbsG: list.fold<double>(0, (s, e) => s + e.carbsG),
    );
    const targets = MacroSummaryModel(
      kcal: 2200,
      proteinG: 160,
      fatG: 70,
      carbsG: 230,
    );
    return DayLogsModel(
      date: key,
      entries: list,
      totals: totals,
      targets: targets,
      remaining: MacroSummaryModel(
        kcal: targets.kcal - totals.kcal,
        proteinG: targets.proteinG - totals.proteinG,
        fatG: targets.fatG - totals.fatG,
        carbsG: targets.carbsG - totals.carbsG,
      ),
    );
  }

  @override
  Future<List<DaySummaryModel>> fetchLogsSummary(
    DateTime from,
    DateTime to,
  ) async {
    return const [];
  }
}

class _RecordingJournalRepo extends JournalRepository {
  _RecordingJournalRepo(this.dashboardRepo) : super(Dio());

  final _InMemoryDashboardRepository dashboardRepo;
  final List<String> deletedIds = [];
  final List<Map<String, dynamic>> restoredPayloads = [];
  int _restoreCounter = 0;

  @override
  Future<void> deleteLog(String logId) async {
    deletedIds.add(logId);
    for (final list in dashboardRepo.entriesByDate.values) {
      list.removeWhere((e) => e.id == logId);
    }
  }

  @override
  Future<FoodLogItemModel> restoreLog(FoodLogItemModel item) async {
    final payload = buildRestoreLogPayload(item);
    restoredPayloads.add(payload);
    final recreated = FoodLogItemModel(
      id: 'restored-${++_restoreCounter}',
      loggedDate: item.loggedDate,
      loggedTime: item.loggedTime,
      foodId: item.foodId,
      recipeId: item.recipeId,
      customName: item.customName,
      displayName: item.displayName,
      brand: item.brand,
      stores: item.stores,
      source: item.source,
      category: item.category,
      quantityG: item.quantityG,
      kcal: item.kcal,
      proteinG: item.proteinG,
      fatG: item.fatG,
      carbsG: item.carbsG,
      servingSizeG: item.servingSizeG,
      servingLabel: item.servingLabel,
      recipeServings: item.recipeServings,
      recipeTotalWeightG: item.recipeTotalWeightG,
      recipeServingWeightG: item.recipeServingWeightG,
    );
    dashboardRepo.entriesByDate
        .putIfAbsent(item.loggedDate, () => [])
        .add(recreated);
    return recreated;
  }
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
  });

  group('Restore payload & Undo SnackBar formatter', () {
    test('builds exact restore payloads without household re-sharing', () {
      final classicPayload = buildRestoreLogPayload(_classicLog());
      expect(classicPayload, {
        'logged_date': '2026-12-02',
        'logged_time': '12:15:00',
        'food_id': 'food-cookie-1',
        'quantity_g': 100.0,
        'share_with_household': false,
      });

      final recipePayload = buildRestoreLogPayload(_recipeLog());
      expect(recipePayload, {
        'logged_date': '2026-12-02',
        'logged_time': '12:30:00',
        'recipe_id': 'recipe-gratin-1',
        'quantity_g': 320.0,
        'share_with_household': false,
      });

      final freeWeightedPayload = buildRestoreLogPayload(_freeLog(quantityG: 250));
      expect(freeWeightedPayload, {
        'logged_date': '2026-12-02',
        'logged_time': '19:45:00',
        'custom_name': 'Ramen maison',
        'quantity_g': 250.0,
        'kcal': 640.0,
        'protein_g': 32.0,
        'fat_g': 21.0,
        'carbs_g': 78.0,
        'share_with_household': false,
      });

      final freeNoWeightPayload = buildRestoreLogPayload(_freeLog(quantityG: 0));
      expect(freeNoWeightPayload.containsKey('quantity_g'), isFalse);
      expect(freeNoWeightPayload['share_with_household'], isFalse);

      expect(
        formatDeletedLogSnackBarText(_classicLog()),
        'Cookie Té Salé (470 kcal) supprimé',
      );
    });
  });

  group('SwipeToRevealDeleteCard — iOS-style zero auto-delete', () {
    testWidgets(
      'never auto-deletes on swipe or hard fling, deletes only on Supprimer tap, and supports right-swipe close',
      (tester) async {
        final deleted = <String>[];
        final toggled = <String>[];
        final entries = [
          _classicLog(id: 'log-1', name: 'Cookie Té Salé', time: '07:15:00'),
          _classicLog(id: 'log-2', name: 'Yaourt Grec', time: '07:30:00'),
        ];

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(400, 820),
                disableAnimations: true,
              ),
              child: Scaffold(
                body: JournalHourlyTimelineList(
                  selectedDate: DateTime(2026, 12, 2),
                  entries: entries,
                  selectedIds: const {},
                  pendingAction: null,
                  nowOverride: DateTime(2026, 12, 2, 7, 45),
                  onAddAtHour: (_) {},
                  onToggleSelect: (item) => toggled.add(item.id),
                  onEditItem: (_) {},
                  onDeleteItem: (item) async => deleted.add(item.id),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // No Dismissible remains in the Journal timeline.
        expect(find.byType(Dismissible), findsNothing);
        expect(find.byType(SwipeToRevealDeleteCard), findsNWidgets(2));
        expect(find.text('Supprimer'), findsNothing);

        // 1) Diagonal vertical scroll must NOT open the swipe row.
        await tester.drag(
          find.text('Cookie Té Salé'),
          const Offset(-18, -65),
        );
        await tester.pumpAndSettle();
        expect(find.text('Supprimer'), findsNothing);
        expect(deleted, isEmpty);

        // 2) Extreme hard fling to the left edge must NEVER auto-delete — settles on ~88 px.
        await tester.fling(
          find.text('Cookie Té Salé'),
          const Offset(-320, 0),
          2000,
        );
        await tester.pumpAndSettle();

        expect(deleted, isEmpty);
        expect(
          find.byKey(const ValueKey<String>('journal_swipe_delete_btn_log-1')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.delete_outline), findsOneWidget);
        expect(find.text('Supprimer'), findsOneWidget);

        final fgTransform = tester.widget<Transform>(
          find.byKey(const ValueKey<String>('journal_swipe_fg_log-1')),
        );
        expect(
          fgTransform.transform.getTranslation().x,
          closeTo(-kJournalSwipeRevealActionWidth, 0.5),
        );

        // 3) Opening row 2 automatically closes row 1 (single open row at a time).
        await tester.drag(find.text('Yaourt Grec'), const Offset(-110, 0));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('journal_swipe_delete_btn_log-1')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('journal_swipe_delete_btn_log-2')),
          findsOneWidget,
        );

        // 4) Tapping the open foreground card closes it without toggling selection.
        await tester.tap(
          find.byKey(
            const ValueKey<String>('journal_swipe_close_overlay_log-2'),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('journal_swipe_delete_btn_log-2')),
          findsNothing,
        );
        expect(toggled, isEmpty);

        // 5) Re-open row 1, then swipe right to close cleanly.
        await tester.drag(find.text('Cookie Té Salé'), const Offset(-110, 0));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('journal_swipe_delete_btn_log-1')),
          findsOneWidget,
        );
        await tester.drag(find.text('Cookie Té Salé'), const Offset(110, 0));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('journal_swipe_delete_btn_log-1')),
          findsNothing,
        );

        // 6) Re-open row 1, then vertical scroll closes it automatically.
        await tester.drag(find.text('Cookie Té Salé'), const Offset(-110, 0));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('journal_swipe_delete_btn_log-1')),
          findsOneWidget,
        );
        await tester.drag(find.byType(ListView), const Offset(0, -140));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('journal_swipe_delete_btn_log-1')),
          findsNothing,
        );
        // Scroll back to top so row 1 is visible again.
        await tester.drag(find.byType(ListView), const Offset(0, 140));
        await tester.pumpAndSettle();

        // 7) Explicit tap on revealed Supprimer triggers deletion.
        await tester.drag(find.text('Cookie Té Salé'), const Offset(-110, 0));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('journal_swipe_delete_btn_log-1')),
        );
        await tester.pumpAndSettle();
        expect(deleted, ['log-1']);
      },
    );
  });

  group('JournalScreen — 6s dark Undo SnackBar restores identical entry', () {
    testWidgets(
      'deleting via revealed Supprimer shows 6s Undo SnackBar and Annuler recreates exact log',
      (tester) async {
        final today = normalizeJournalDate(DateTime.now());
        final todayKey = journalDateKey(today);
        final cookie = FoodLogItemModel(
          id: 'log-cookie-undo',
          loggedDate: todayKey,
          loggedTime: '08:15:00',
          foodId: 'food-cookie-1',
          displayName: 'Cookie Té Salé',
          source: 'openfoodfacts',
          quantityG: 100,
          kcal: 470,
          proteinG: 6.5,
          fatG: 22.0,
          carbsG: 61.5,
        );

        final fakeDash = _InMemoryDashboardRepository({
          todayKey: [cookie],
        });
        final fakeJournal = _RecordingJournalRepo(fakeDash);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              dashboardRepositoryProvider.overrideWithValue(fakeDash),
              journalRepositoryProvider.overrideWithValue(fakeJournal),
              profileProvider.overrideWith(
                (ref) => ProfileNotifier(
                  ref,
                  ProfileRepository(Dio()),
                  autoLoad: false,
                ),
              ),
              journalDateProvider.overrideWith((ref) => today),
            ],
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(412, 860),
                  disableAnimations: true,
                ),
                child: const JournalScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Scroll to 08:00 if auto-scroll moved to current hour later in the day.
        final scrollable = find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        );
        await tester.scrollUntilVisible(
          find.text('Cookie Té Salé'),
          -200,
          scrollable: scrollable.first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Cookie Té Salé'), findsOneWidget);

        // Reveal Supprimer via swipe left -> NOT deleted yet.
        await tester.drag(find.text('Cookie Té Salé'), const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(fakeJournal.deletedIds, isEmpty);

        // Tap Supprimer -> deleted + dark 6-second Undo SnackBar shown.
        await tester.tap(
          find.byKey(
            const ValueKey<String>('journal_swipe_delete_btn_log-cookie-undo'),
          ),
        );
        await tester.pumpAndSettle();

        expect(fakeJournal.deletedIds, ['log-cookie-undo']);
        expect(find.text('Cookie Té Salé'), findsNothing);
        expect(
          find.text('Cookie Té Salé (470 kcal) supprimé'),
          findsOneWidget,
        );
        expect(find.text('Annuler'), findsOneWidget);

        final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(snackBar.duration, const Duration(seconds: 6));

        // Tap Annuler -> restores exact entry with share_with_household: false.
        await tester.tap(find.text('Annuler'));
        await tester.pumpAndSettle();

        expect(fakeJournal.restoredPayloads.length, 1);
        expect(fakeJournal.restoredPayloads.first, {
          'logged_date': todayKey,
          'logged_time': '08:15:00',
          'food_id': 'food-cookie-1',
          'quantity_g': 100.0,
          'share_with_household': false,
        });
        expect(find.text('Cookie Té Salé'), findsOneWidget);
      },
    );
  });
}
