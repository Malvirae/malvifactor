import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/dashboard/presentation/dashboard_screen.dart';
import 'package:malvifactor/features/journal/presentation/journal_screen.dart';
import 'package:malvifactor/shared/widgets/main_shell.dart';

void main() {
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

      await tester.tap(find.text('Rechercher un aliment...'));
      expect(searchTapped, isTrue);

      await tester.tap(find.byIcon(Icons.qr_code_scanner_rounded));
      expect(scannerTapped, isTrue);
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
}
