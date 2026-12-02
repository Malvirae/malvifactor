import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/journal/data/journal_repository.dart';
import 'package:malvifactor/features/journal/presentation/journal_screen.dart';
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

      final freeWeightedPayload =
          buildRestoreLogPayload(_freeLog(quantityG: 250));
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

      final freeNoWeightPayload =
          buildRestoreLogPayload(_freeLog(quantityG: 0));
      expect(freeNoWeightPayload.containsKey('quantity_g'), isFalse);
      expect(freeNoWeightPayload['share_with_household'], isFalse);

      expect(
        formatDeletedLogSnackBarText(_classicLog()),
        'Cookie Té Salé (470 kcal) supprimé',
      );
    });
  });

  group('flutter_slidable Swipe-to-Reveal in JournalHourlyTimelineList', () {
    testWidgets(
      'drag(-200, 0) reveals Supprimer without auto-deleting, enforces single open row, and deletes strictly on tap',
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

        expect(find.byType(Dismissible), findsNothing);
        expect(find.byType(SlidableAutoCloseBehavior), findsOneWidget);
        expect(find.byType(Slidable), findsNWidgets(2));

        // 1) Drag first Slidable by (-200, 0): MUST NOT auto-delete; MUST reveal Supprimer.
        await tester.drag(find.byType(Slidable).first, const Offset(-200, 0));
        await tester.pumpAndSettle();

        expect(deleted, isEmpty);
        expect(find.text('Supprimer'), findsOneWidget);
        expect(find.byIcon(Icons.delete_outline), findsOneWidget);

        // 2) Dragging even harder (-320, 0 fling) MUST STILL NOT auto-delete.
        await tester.fling(
          find.byType(Slidable).first,
          const Offset(-320, 0),
          2000,
        );
        await tester.pumpAndSettle();
        expect(deleted, isEmpty);
        expect(find.text('Supprimer'), findsOneWidget);

        // 3) Opening second row automatically closes first row (SlidableAutoCloseBehavior).
        await tester.drag(find.byType(Slidable).at(1), const Offset(-200, 0));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('journal_slidable_delete_log-2')),
          findsOneWidget,
        );
        expect(find.text('Supprimer'), findsOneWidget);

        // 4) Tapping the visible part of the open foreground card closes it without toggling selection.
        await tester.tap(find.byType(Slidable).at(1));
        await tester.pumpAndSettle();
        expect(toggled, isEmpty);
        expect(find.text('Supprimer'), findsNothing);

        // 5) Re-open row 1 and explicitly tap Supprimer -> invokes delete callback.
        await tester.drag(find.byType(Slidable).first, const Offset(-200, 0));
        await tester.pumpAndSettle();
        expect(deleted, isEmpty);
        await tester.tap(find.text('Supprimer'));
        await tester.pumpAndSettle();
        expect(deleted, ['log-1']);
      },
    );
  });

  group('JournalScreen — Slidable inside PageView & Edit Sheet delete fallback',
      () {
    testWidgets(
      'Slidable drag works inside JournalScreen PageView, deletes on Supprimer tap, and Undo restores exact log',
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

        // Drag Slidable left inside real PageView -> NOT auto-deleted, Supprimer visible!
        await tester.drag(find.byType(Slidable), const Offset(-200, 0));
        await tester.pumpAndSettle();
        expect(fakeJournal.deletedIds, isEmpty);
        expect(find.text('Supprimer'), findsOneWidget);

        // Tap Supprimer -> deletes + shows dark 6s Undo SnackBar.
        await tester.tap(find.text('Supprimer'));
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

    testWidgets(
      'JournalEditLogSheet header trash icon asks confirmation, closes sheet, deletes log and shows 6s Undo SnackBar',
      (tester) async {
        final today = normalizeJournalDate(DateTime.now());
        final todayKey = journalDateKey(today);
        final cookie = FoodLogItemModel(
          id: 'log-cookie-sheet-del',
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

        final scrollable = find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        );
        await tester.scrollUntilVisible(
          find.text('Cookie Té Salé'),
          -200,
          scrollable: scrollable.first,
        );
        await tester.pumpAndSettle();

        // Open edit sheet via pencil icon.
        await tester.tap(find.byIcon(Icons.edit));
        await tester.pumpAndSettle();

        const deleteBtnKey = ValueKey<String>('journal_edit_delete_button');
        expect(find.byKey(deleteBtnKey), findsOneWidget);
        expect(tester.getSize(find.byKey(deleteBtnKey)), const Size(36, 36));
        final tooltip = tester.widget<Tooltip>(
          find.ancestor(
            of: find.byKey(deleteBtnKey),
            matching: find.byType(Tooltip),
          ),
        );
        expect(tooltip.message, 'Supprimer');

        // Tap trash icon -> confirmation dialog -> Annuler cancels cleanly.
        await tester.tap(find.byKey(deleteBtnKey));
        await tester.pumpAndSettle();
        expect(
          find.text('Supprimer « Cookie Té Salé » du journal ?'),
          findsOneWidget,
        );
        await tester.tap(find.text('Annuler'));
        await tester.pumpAndSettle();
        expect(fakeJournal.deletedIds, isEmpty);
        expect(find.byType(JournalEditLogSheet), findsOneWidget);

        // Tap trash icon again -> Supprimer closes sheet, deletes log, shows 6s Undo SnackBar.
        await tester.tap(find.byKey(deleteBtnKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Supprimer'));
        await tester.pumpAndSettle();

        expect(find.byType(JournalEditLogSheet), findsNothing);
        expect(fakeJournal.deletedIds, ['log-cookie-sheet-del']);
        expect(find.text('Cookie Té Salé'), findsNothing);
        expect(
          find.text('Cookie Té Salé (470 kcal) supprimé'),
          findsOneWidget,
        );
        expect(find.text('Annuler'), findsOneWidget);

        // Tap Annuler -> restores exact entry back into Journal!
        await tester.tap(find.text('Annuler'));
        await tester.pumpAndSettle();
        expect(fakeJournal.restoredPayloads.length, 1);
        expect(find.text('Cookie Té Salé'), findsOneWidget);
      },
    );
  });
}
