import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/food_search_widgets.dart';

void main() {
  group('WeeklyRecapModel & CoachNarrativeModel parsing', () {
    test('parses coach_narrative with highlights cleanly', () {
      final recap = WeeklyRecapModel.fromJson({
        'period_start': '2026-11-23',
        'period_end': '2026-11-29',
        'logged_days': 6,
        'days_on_target': 5,
        'avg_kcal': 2140.0,
        'avg_protein_g': 146.0,
        'avg_fat_g': 68.0,
        'avg_carbs_g': 225.0,
        'target_kcal': 2150.0,
        'target_protein_g': 150.0,
        'trend_weight_start_kg': 72.18,
        'trend_weight_end_kg': 72.10,
        'trend_weight_delta_kg': -0.08,
        'tdee_start_kcal': 2150.0,
        'tdee_end_kcal': 2165.0,
        'tdee_delta_kcal': 15.0,
        'daily_status': [
          {
            'date': '2026-11-23',
            'day_letter': 'L',
            'kcal': 2120.0,
            'target_kcal': 2150.0,
            'status': 'on_target',
          },
        ],
        'coach_narrative': {
          'headline': 'Belle semaine bien carrée !',
          'summary': 'Tu as suivi 6 jours sur 7.',
          'tdee_explanation': 'Ta dépense estimée prend +15 kcal cette semaine.',
          'highlights': [
            {'emoji': '🔥', 'text': 'Régularité au top : 6/7 jours suivis'},
            {'emoji': '🥩', 'text': 'Objectif protéines largement tenu (146 g/j)'},
          ],
        },
      });

      expect(recap.coachNarrative, isNotNull);
      expect(recap.coachNarrative!.headline, equals('Belle semaine bien carrée !'));
      expect(recap.coachNarrative!.highlights.length, equals(2));
      expect(recap.coachNarrative!.highlights.first.emoji, equals('🔥'));
    });
  });

  group('Motion widgets respect disableAnimations', () {
    testWidgets('AnimatedNumberText, FadeSlideIn, ShimmerBox, PressableScale render cleanly with reduced motion',
        (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  FadeSlideIn(
                    delayMs: 120,
                    child: AnimatedNumberText(
                      begin: 2000,
                      value: 2150,
                      formatter: (v) => '${v.round()} kcal',
                    ),
                  ),
                  const ShimmerBox(width: 120, height: 24),
                  PressableScale(
                    onTap: () => tapped = true,
                    child: const Text('Tap me'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('2150 kcal'), findsOneWidget);
      await tester.tap(find.text('Tap me'));
      expect(tapped, isTrue);
    });

    testWidgets('SlidingSegmentedControl switches segments smoothly and respects reduced motion',
        (tester) async {
      var selected = 0;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => Center(
                  child: SizedBox(
                    width: 280,
                    child: SlidingSegmentedControl(
                      labels: const ['Recherche', 'Recettes', 'Ajout libre'],
                      selectedIndex: selected,
                      onChanged: (idx) => setState(() => selected = idx),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      expect(selected, equals(0));
      await tester.tap(find.text('Recettes'));
      await tester.pumpAndSettle();
      expect(selected, equals(1));

      await tester.tap(find.text('Ajout libre'));
      await tester.pumpAndSettle();
      expect(selected, equals(2));
    });
  });

  group('computeEdgeToEdgeBottomPadding', () {
    testWidgets('clears Android gesture bar when keyboard is closed',
        (tester) async {
      double? result;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            viewPadding: EdgeInsets.only(bottom: 24),
            viewInsets: EdgeInsets.zero,
          ),
          child: Builder(
            builder: (context) {
              result = computeEdgeToEdgeBottomPadding(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(result, equals(38.0));
    });

    testWidgets('applies minimum closed padding when viewPadding is zero',
        (tester) async {
      double? result;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            viewPadding: EdgeInsets.zero,
            viewInsets: EdgeInsets.zero,
          ),
          child: Builder(
            builder: (context) {
              result = computeEdgeToEdgeBottomPadding(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(result, equals(24.0));
    });

    testWidgets('uses viewInsets without double-stacking viewPadding when keyboard is open',
        (tester) async {
      double? result;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            viewPadding: EdgeInsets.only(bottom: 24),
            viewInsets: EdgeInsets.only(bottom: 320),
          ),
          child: Builder(
            builder: (context) {
              result = computeEdgeToEdgeBottomPadding(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(result, equals(330.0));
    });
  });

  group('FoodSearchResultRow quick-add badge clipping & morph', () {
    testWidgets(
        'renders basket badge unclipped inside Stack(clipBehavior: Clip.none) and hides during checkmark morph',
        (tester) async {
      var count = 2;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Material(
                child: FoodSearchResultRow(
                  name: 'Skyr nature',
                  brand: null,
                  source: 'custom',
                  quantityG: 150,
                  kcal: 95,
                  proteinG: 15,
                  fatG: 0.3,
                  carbsG: 6,
                  basketCount: count,
                  onTapRow: () {},
                  onQuickAdd: () => setState(() => count++),
                ),
              ),
            ),
          ),
        ),
      );

      final badgeText = find.text('2');
      expect(badgeText, findsOneWidget);

      // Ensure no ClipRRect or ClipOval sits between the badge and FoodSearchResultRow.
      final clippingRRect = find.descendant(
        of: find.byType(FoodSearchResultRow),
        matching: find.ancestor(
          of: badgeText,
          matching: find.byType(ClipRRect),
        ),
      );
      final clippingOval = find.descendant(
        of: find.byType(FoodSearchResultRow),
        matching: find.ancestor(
          of: badgeText,
          matching: find.byType(ClipOval),
        ),
      );
      expect(clippingRRect, findsNothing);
      expect(clippingOval, findsNothing);

      final stackFinder = find.ancestor(
        of: badgeText,
        matching: find.byWidgetPredicate(
          (w) => w is Stack && w.clipBehavior == Clip.none,
        ),
      );
      expect(stackFinder, findsOneWidget);

      // Tap quick-add: checkmark appears and badge hides during the 500ms morph.
      await tester.tap(find.byType(PressableScale));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      expect(find.text('3'), findsNothing);

      // After 500ms + switch transition, badge returns cleanly with updated count '3'.
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_rounded), findsNothing);
      expect(find.text('3'), findsOneWidget);
    });
  });
}
