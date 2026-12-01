import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/dashboard/presentation/dashboard_screen.dart';
import 'package:malvifactor/features/journal/presentation/journal_screen.dart';
import 'package:malvifactor/shared/widgets/habit_day_detail_sheet.dart';
import 'package:malvifactor/shared/widgets/main_shell.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
  });
  group('Dashboard living header helpers', () {
    test('formatFrenchDashboardDate formats local dates in French', () {
      expect(
        formatFrenchDashboardDate(DateTime(2026, 11, 30)),
        equals('Lundi 30 nov.'),
      );
      expect(
        formatFrenchDashboardDate(DateTime(2026, 5, 1)),
        equals('Vendredi 1 mai'),
      );
      expect(
        formatFrenchDashboardDate(DateTime(2026, 1, 4)),
        equals('Dimanche 4 janv.'),
      );
    });

    test('formatDashboardGreeting adapts to hour and displayName cleanly', () {
      expect(
        formatDashboardGreeting(
          now: DateTime(2026, 11, 30, 9, 15),
          displayName: 'Axel',
        ),
        equals('Bonjour Axel'),
      );
      expect(
        formatDashboardGreeting(
          now: DateTime(2026, 11, 30, 21, 30),
          displayName: 'Axel Dupont',
        ),
        equals('Bonsoir Axel'),
      );
      expect(
        formatDashboardGreeting(
          now: DateTime(2026, 11, 30, 14, 0),
          displayName: 'malvira',
        ),
        equals('Bonjour Malvira'),
      );
      expect(
        formatDashboardGreeting(
          now: DateTime(2026, 11, 30, 10, 0),
          displayName: null,
        ),
        equals('Bonjour'),
      );
      expect(
        formatDashboardGreeting(
          now: DateTime(2026, 11, 30, 22, 0),
          displayName: 'Mode hors-ligne',
        ),
        equals('Bonsoir'),
      );
    });

    test('computeDaysUntilCheckin handles due, early, and countdown days', () {
      // Monday 2026-11-30 (weekday == 1 -> index 0)
      final monday = DateTime(2026, 11, 30, 10, 0);
      expect(
        computeDaysUntilCheckin(
          checkinDay: 0,
          isDue: true,
          isEarlyAvailable: false,
          now: monday,
        ),
        equals(0),
      );
      expect(
        computeDaysUntilCheckin(
          checkinDay: 0,
          isDue: false,
          isEarlyAvailable: true,
          now: DateTime(2026, 11, 29, 10, 0),
        ),
        equals(1),
      );
      // Same day already checked in -> next check-in in 7 days
      expect(
        computeDaysUntilCheckin(
          checkinDay: 0,
          isDue: false,
          isEarlyAvailable: false,
          now: monday,
        ),
        equals(7),
      );
      // Tuesday waiting for Monday (checkinDay = 0) -> J-6
      expect(
        computeDaysUntilCheckin(
          checkinDay: 0,
          isDue: false,
          isEarlyAvailable: false,
          now: DateTime(2026, 12, 1, 10, 0),
        ),
        equals(6),
      );
    });
  });

  group('MainShell cut-off dome & frosted glass search bar', () {
    testWidgets('FloatingGlassSearchBar uses BackdropFilter + ClipRRect and fires callbacks',
        (tester) async {
      var searchTapped = false;
      var scannerTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: FloatingGlassSearchBar(
                  onTapSearch: () => searchTapped = true,
                  onTapScanner: () => scannerTapped = true,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(find.byType(ClipRRect), findsOneWidget);
      expect(find.text('Rechercher un aliment...'), findsOneWidget);

      final glassSurfaceFinder = find.descendant(
        of: find.byType(FloatingGlassSearchBar),
        matching: find.byWidgetPredicate(
          (w) => w is Material && w.color == const Color(0x66121622),
        ),
      );
      expect(glassSurfaceFinder, findsOneWidget);

      await tester.tap(find.text('Rechercher un aliment...'));
      expect(searchTapped, isTrue);

      await tester.tap(find.byIcon(Icons.qr_code_scanner_rounded));
      expect(scannerTapped, isTrue);
    });

    testWidgets(
        'CentralDomeRadialAnchor cancels cleanly when released outside any bubble and triggers action when released on a bubble',
        (tester) async {
      var shortTapCount = 0;
      final triggeredActions = <DomeRadialAction>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: CentralDomeRadialAnchor(
                visibleHeight: 71,
                onShortTap: () => shortTapCount++,
                onRadialAction: triggeredActions.add,
              ),
            ),
          ),
        ),
      );

      final plusFinder = find.byIcon(Icons.add_rounded);
      final domeCenter = tester.getCenter(plusFinder);

      // 1. Short tap triggers onShortTap only.
      await tester.tapAt(domeCenter);
      await tester.pumpAndSettle();
      expect(shortTapCount, equals(1));
      expect(triggeredActions, isEmpty);
      expect(find.text('Scanner'), findsNothing);

      // 2. Long press & release in place on '+' -> opens radial menu then cancels
      //    immediately on release without firing any action or residual short tap.
      final g1 = await tester.startGesture(domeCenter);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Scanner'), findsOneWidget);
      expect(find.text('IA ✨'), findsOneWidget);
      expect(find.text('Pesée'), findsOneWidget);

      await g1.up();
      await tester.pumpAndSettle();
      expect(find.text('Scanner'), findsNothing);
      expect(triggeredActions, isEmpty);
      expect(shortTapCount, equals(1));

      // 3. Long press -> hover onto IA -> move back to void -> release => cancels cleanly.
      final g2 = await tester.startGesture(domeCenter);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 350));
      final aiCenter = Offset(domeCenter.dx, domeCenter.dy - kRadialArcRadius);
      await g2.moveTo(aiCenter);
      await tester.pump(const Duration(milliseconds: 120));
      await g2.moveTo(domeCenter);
      await tester.pump(const Duration(milliseconds: 120));
      await g2.up();
      await tester.pumpAndSettle();
      expect(find.text('IA ✨'), findsNothing);
      expect(triggeredActions, isEmpty);
      expect(shortTapCount, equals(1));

      // 4. Long press -> slide onto IA -> release => closes menu and fires aiEstimate!
      final g3 = await tester.startGesture(domeCenter);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 350));
      await g3.moveTo(aiCenter);
      await tester.pump(const Duration(milliseconds: 120));
      await g3.up();
      await tester.pumpAndSettle();
      expect(find.text('IA ✨'), findsNothing);
      expect(triggeredActions, equals([DomeRadialAction.aiEstimate]));
      expect(shortTapCount, equals(1));
    });

    testWidgets('CentralDomePlusButton handles short tap and long press cleanly',
        (tester) async {
      var tapped = false;
      var longPressed = false;
      final controller = AnimationController(
        vsync: const TestVSync(),
        duration: const Duration(milliseconds: 250),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: CentralDomePlusButton(
                visibleHeight: 71,
                openProgress: controller,
                onTap: () => tapped = true,
                onLongPressStart: (_) => longPressed = true,
              ),
            ),
          ),
        ),
      );

      expect(find.byType(ClipRect), findsOneWidget);
      expect(find.byIcon(Icons.add_rounded), findsOneWidget);

      await tester.tap(find.byIcon(Icons.add_rounded));
      await tester.pump();
      expect(tapped, isTrue);

      await tester.longPress(find.byIcon(Icons.add_rounded));
      await tester.pump();
      expect(longPressed, isTrue);
    });
  });

  group('JournalHourlyTimelineList visual timeline & current hour marker', () {
    const sampleEntry = FoodLogItemModel(
      id: 'log-1',
      loggedDate: '2026-11-30',
      loggedTime: '12:30:00',
      displayName: 'Poulet rôti',
      quantityG: 180,
      kcal: 310,
      proteinG: 48,
      fatG: 11,
      carbsG: 0,
    );

    testWidgets(
        'highlights current hour with Maintenant badge on today and respects reduced motion',
        (tester) async {
      int? addedHour;
      final fixedNow = DateTime(2026, 11, 30, 12, 42);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: Scaffold(
              body: JournalHourlyTimelineList(
                selectedDate: DateTime(2026, 11, 30),
                nowOverride: fixedNow,
                entries: const [sampleEntry],
                selectedIds: const {},
                pendingAction: null,
                onAddAtHour: (h) => addedHour = h,
                onToggleSelect: (_) {},
                onEditItem: (_) {},
                onDeleteItem: (_) async {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('Maintenant'), findsOneWidget);
      expect(find.text('12:00'), findsOneWidget);
      expect(find.text('Poulet rôti'), findsOneWidget);

      // Tap the '+' button on the 12:00 row
      final row12 = find.byKey(const ValueKey<int>(12));
      expect(row12, findsOneWidget);
      await tester.tap(
        find.descendant(of: row12, matching: find.byIcon(Icons.edit)).first,
      );
      await tester.pump();

      final addButtonsIn12 = find.descendant(
        of: row12,
        matching: find.byType(GestureDetector),
      );
      expect(addButtonsIn12, findsWidgets);
      // Verify callback works on hour 07 (first visible empty hour)
      final row7 = find.byKey(const ValueKey<int>(7));
      final row7Add = find.descendant(
        of: row7,
        matching: find.byType(GestureDetector),
      );
      await tester.tap(row7Add.first);
      await tester.pump();
      expect(addedHour, equals(7));
    });

    testWidgets('does NOT show Maintenant badge on past days', (tester) async {
      final fixedNow = DateTime(2026, 11, 30, 12, 42);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: Scaffold(
              body: JournalHourlyTimelineList(
                selectedDate: DateTime(2026, 11, 29), // Yesterday
                nowOverride: fixedNow,
                entries: const [sampleEntry],
                selectedIds: const {},
                pendingAction: null,
                onAddAtHour: (_) {},
                onToggleSelect: (_) {},
                onEditItem: (_) {},
                onDeleteItem: (_) async {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('Maintenant'), findsNothing);
      expect(find.text('Poulet rôti'), findsOneWidget);
    });
  });

  group('Root navigator modal z-order over shell chrome', () {
    testWidgets(
        'showWeightHabitDetailSheet opened from nested branch Navigator renders above floating search bar & dome',
        (tester) async {
      var floatingSearchTapped = false;
      final sampleWeight = WeightEntryModel(
        id: 'w-1',
        measuredAt: DateTime(2026, 12, 1, 8, 0),
        weightKg: 72.4,
        trendWeightKg: 72.2,
        source: 'manual',
      );

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            viewPadding: EdgeInsets.only(bottom: 24),
          ),
          child: MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  // Simulated nested StatefulShellBranch Navigator
                  Positioned.fill(
                    child: Navigator(
                      onGenerateRoute: (_) => MaterialPageRoute<void>(
                        builder: (branchCtx) => Center(
                          child: ElevatedButton(
                            onPressed: () => showWeightHabitDetailSheet(
                              branchCtx,
                              date: DateTime(2026, 12, 1),
                              entry: sampleWeight,
                            ),
                            child: const Text('Ouvrir détail pesée'),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Simulated MainShell floating search bar sitting over the branch Navigator
                  Positioned(
                    left: 14,
                    right: 14,
                    bottom: 106,
                    child: FloatingGlassSearchBar(
                      onTapSearch: () => floatingSearchTapped = true,
                      onTapScanner: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Ouvrir détail pesée'));
      await tester.pumpAndSettle();

      // Sheet content is rendered above the floating search bar on the root Navigator.
      expect(find.text('Pesée enregistrée'), findsOneWidget);
      expect(find.text('72.4 kg'), findsOneWidget);

      // Tapping at the coordinates where the floating search bar sits underneath
      // MUST NOT reach the floating search bar (blocked by root-navigator sheet).
      final searchBarCenter =
          tester.getCenter(find.byType(FloatingGlassSearchBar));
      await tester.tapAt(searchBarCenter);
      await tester.pumpAndSettle();
      expect(floatingSearchTapped, isFalse);
    });
  });
}
