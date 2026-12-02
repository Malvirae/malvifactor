import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/food_logger/data/food_repository.dart';
import 'package:malvifactor/features/food_logger/presentation/food_logger_sheet.dart';
import 'package:malvifactor/features/food_logger/presentation/quantity_bottom_sheet.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/household_share_pill.dart';
import 'package:malvifactor/features/food_logger/providers/food_basket_provider.dart';
import 'package:malvifactor/features/journal/data/journal_repository.dart';
import 'package:malvifactor/features/journal/presentation/journal_screen.dart';
import 'package:malvifactor/features/profile/data/profile_repository.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';

UserProfileModel _profile({
  required int membersCount,
  List<HouseholdMemberModel> others = const [],
}) {
  return UserProfileModel(
    userId: 'user-axel',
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
    currentTdeeKcal: 2560,
    currentCalorieTarget: 2160,
    currentProteinG: 160,
    currentFatG: 65,
    currentCarbsG: 235,
    onboardingCompleted: true,
    householdId: 1,
    householdName: 'Foyer Principal',
    householdMembersCount: membersCount,
    otherHouseholdMembers: others,
    updatedAt: DateTime(2026, 12, 2),
  );
}

const _eloise = HouseholdMemberModel(
  id: 'user-eloise',
  displayName: 'Éloïse',
  username: 'eloise',
);

FoodModel _sampleFood() {
  return const FoodModel(
    id: 'food-1',
    source: 'ciqual',
    name: 'Poulet grillé',
    kcalPer100g: 165,
    proteinPer100g: 31,
    fatPer100g: 3.6,
    carbsPer100g: 0,
    fiberPer100g: 0,
  );
}

FoodLogItemModel _sampleLog({String? addedByName}) {
  return FoodLogItemModel(
    id: 'log-123',
    loggedDate: '2026-12-02',
    loggedTime: '12:15:00',
    foodId: 'food-1',
    displayName: 'Poulet grillé',
    source: 'ciqual',
    quantityG: 150,
    kcal: 247.5,
    proteinG: 46.5,
    fatG: 5.4,
    carbsG: 0,
    addedByName: addedByName,
  );
}

class _RecordingFoodRepository extends FoodRepository {
  _RecordingFoodRepository() : super(Dio());

  final List<({String foodId, bool shareWithHousehold})> loggedFoods = [];

  @override
  Future<List<String>> logFood({
    required DateTime loggedDate,
    required TimeOfDay loggedTime,
    required String foodId,
    required double quantityG,
    bool shareWithHousehold = false,
  }) async {
    loggedFoods.add((foodId: foodId, shareWithHousehold: shareWithHousehold));
    return shareWithHousehold ? const ['Éloïse'] : const [];
  }
}

class _RecordingJournalRepository extends JournalRepository {
  _RecordingJournalRepository() : super(Dio());

  final List<String> sharedLogIds = [];

  @override
  Future<HouseholdShareResult> shareLogWithHousehold(String logId) async {
    sharedLogIds.add(logId);
    return const HouseholdShareResult(
      copiedCount: 1,
      sharedWithNames: ['Éloïse'],
    );
  }
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
  });

  group('Household share formatters & pill', () {
    test('formats French SnackBar confirmation strings naturally', () {
      expect(
        formatHouseholdAddedMessage(['Éloïse']),
        'Ajouté pour toi et Éloïse',
      );
      expect(
        formatHouseholdAddedMessage(['Éloïse', 'Léo']),
        'Ajouté pour toi, Éloïse et Léo',
      );
      expect(
        formatHouseholdCopiedMessage(['Éloïse']),
        'Copié pour Éloïse',
      );
      expect(
        formatHouseholdCopiedMessage(['Éloïse'], sourceItemCount: 3),
        '3 aliments copiés pour Éloïse',
      );
    });

    testWidgets('HouseholdSharePill is completely hidden for solo users', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            profileProvider.overrideWith(
              (ref) => ProfileNotifier(
                ref,
                ProfileRepository(Dio()),
                autoLoad: false,
              )..setProfile(_profile(membersCount: 1)),
            ),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: Scaffold(
              body: HouseholdSharePill(
                shareWithHousehold: false,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Moi'), findsNothing);
      expect(find.byIcon(Icons.person_outline_rounded), findsNothing);
    });

    testWidgets(
      'HouseholdSharePill toggles strictly Moi <-> Foyer with fixed 76 px width and peer Tooltip',
      (tester) async {
        var share = false;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              profileProvider.overrideWith(
                (ref) => ProfileNotifier(
                  ref,
                  ProfileRepository(Dio()),
                  autoLoad: false,
                )..setProfile(_profile(membersCount: 2, others: const [_eloise])),
              ),
            ],
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: Scaffold(
                body: Center(
                  child: StatefulBuilder(
                    builder: (ctx, setState) => HouseholdSharePill(
                      shareWithHousehold: share,
                      onChanged: (val) => setState(() => share = val),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Moi'), findsOneWidget);
        expect(find.textContaining('Éloïse'), findsNothing);
        final moiWidth =
            tester.getSize(find.byType(HouseholdSharePill)).width;
        expect(moiWidth, kHouseholdSharePillWidth);

        await tester.tap(find.text('Moi'));
        await tester.pumpAndSettle();

        expect(share, isTrue);
        expect(find.text('Foyer'), findsOneWidget);
        expect(find.textContaining('Éloïse'), findsNothing);
        final foyerWidth =
            tester.getSize(find.byType(HouseholdSharePill)).width;
        expect(foyerWidth, kHouseholdSharePillWidth);
        expect(foyerWidth, moiWidth);

        final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
        expect(tooltip.message, 'Partagé avec Éloïse');
      },
    );

    testWidgets(
      'FoodLoggerHeaderBar keeps calorie gauge width strictly invariant across Moi/Foyer and 0..15 plate items',
      (tester) async {
        late ProviderContainer container;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              profileProvider.overrideWith(
                (ref) => ProfileNotifier(
                  ref,
                  ProfileRepository(Dio()),
                  autoLoad: false,
                )..setProfile(_profile(membersCount: 2, others: const [_eloise])),
              ),
            ],
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(360, 800),
                  disableAnimations: true,
                ),
                child: Scaffold(
                  body: SizedBox(
                    width: 360,
                    child: Consumer(
                      builder: (ctx, ref, _) {
                        container = ProviderScope.containerOf(ctx);
                        return FoodLoggerHeaderBar(
                          alreadyLoggedKcal: 2075,
                          dayCalorieTarget: 2165,
                          basketExpanded: false,
                          onClose: () {},
                          onPickTargetHour: (_) {},
                          onToggleBasketExpanded: () {},
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        container
            .read(foodBasketProvider.notifier)
            .initSession(DateTime(2026, 12, 2), 21);
        await tester.pumpAndSettle();

        final gaugeFinder =
            find.byKey(const ValueKey<String>('food_logger_calorie_gauge'));
        final plateFinder =
            find.byKey(const ValueKey<String>('food_logger_plate_button'));
        final pillFinder = find.byType(HouseholdSharePill);

        expect(find.text('21:00'), findsOneWidget);
        expect(find.text('Moi'), findsOneWidget);
        expect(find.text('2075 / 2165 kcal'), findsOneWidget);

        final baseGaugeRect = tester.getRect(gaugeFinder);
        final basePlateWidth = tester.getSize(plateFinder).width;
        final basePillWidth = tester.getSize(pillFinder).width;

        expect(basePillWidth, kHouseholdSharePillWidth);
        expect(basePlateWidth, kFoodLoggerPlateButtonWidth);
        // Under Flutter's wide square Ahem test font ('21:00' = 60 px vs ~33 px on device),
        // the gauge still keeps > 60 px on a 360 px screen (~93 px on real 360 px devices).
        expect(baseGaugeRect.width, greaterThanOrEqualTo(60.0));

        // 1) Switch Moi -> Foyer: ZERO horizontal layout shift
        await tester.tap(find.text('Moi'));
        await tester.pumpAndSettle();
        expect(find.text('Foyer'), findsOneWidget);
        expect(tester.getSize(pillFinder).width, kHouseholdSharePillWidth);
        expect(tester.getRect(gaugeFinder), baseGaugeRect);

        // 2) Add 1 item to plate: floating badge '1' appears, plate width & gauge rect stay identical
        container
            .read(foodBasketProvider.notifier)
            .addFood(_sampleFood(), quantityG: 100);
        await tester.pumpAndSettle();
        expect(find.text('1'), findsOneWidget);
        expect(tester.getSize(plateFinder).width, kFoodLoggerPlateButtonWidth);
        expect(tester.getRect(gaugeFinder), baseGaugeRect);

        // 3) Add 14 more items (total 15): floating badge '15' appears, ZERO layout shift!
        for (var i = 0; i < 14; i++) {
          container
              .read(foodBasketProvider.notifier)
              .addFood(_sampleFood(), quantityG: 50);
        }
        await tester.pumpAndSettle();
        expect(find.text('15'), findsOneWidget);
        expect(tester.getSize(plateFinder).width, kFoodLoggerPlateButtonWidth);
        expect(tester.getRect(gaugeFinder), baseGaugeRect);
      },
    );
  });

  group('QuantityBottomSheet household toggle & auto-reset', () {
    testWidgets(
      'shares food when Foyer is toggled and displays SnackBar confirmation',
      (tester) async {
        final fakeFoodRepo = _RecordingFoodRepository();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              foodRepositoryProvider.overrideWithValue(fakeFoodRepo),
              profileProvider.overrideWith(
                (ref) => ProfileNotifier(
                  ref,
                  ProfileRepository(Dio()),
                  autoLoad: false,
                )..setProfile(
                    _profile(membersCount: 2, others: const [_eloise]),
                  ),
              ),
            ],
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => Center(
                    child: ElevatedButton(
                      onPressed: () {
                        showModalBottomSheet<void>(
                          context: ctx,
                          isScrollControlled: true,
                          builder: (_) => QuantityBottomSheet(
                            targetDate: DateTime(2026, 12, 2),
                            initialTime: const TimeOfDay(hour: 12, minute: 0),
                            food: _sampleFood(),
                          ),
                        );
                      },
                      child: const Text('OPEN_SHEET'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('OPEN_SHEET'));
        await tester.pumpAndSettle();

        expect(find.text('Moi'), findsOneWidget);
        await tester.tap(find.text('Moi'));
        await tester.pumpAndSettle();
        expect(find.text('Foyer'), findsOneWidget);
        expect(find.textContaining('Éloïse'), findsNothing);

        await tester.tap(find.text('Logger seul'));
        await tester.pumpAndSettle();

        expect(fakeFoodRepo.loggedFoods.length, 1);
        expect(fakeFoodRepo.loggedFoods.first.shareWithHousehold, isTrue);
        expect(find.text('Ajouté pour toi et Éloïse'), findsOneWidget);

        // Re-opening the sheet MUST start cleanly back on 'Moi' (anti-mistake reset)
        await tester.tap(find.text('OPEN_SHEET'));
        await tester.pumpAndSettle();
        expect(find.text('Moi'), findsOneWidget);
        expect(find.text('Foyer'), findsNothing);
      },
    );
  });

  group('Journal author badge & catch-up sharing UI', () {
    testWidgets(
      'JournalHourlyTimelineList shows Ajouté par badge and slot share icon only when household > 1',
      (tester) async {
        int? sharedHour;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(420, 860),
                disableAnimations: true,
              ),
              child: Scaffold(
                body: JournalHourlyTimelineList(
                  selectedDate: DateTime(2026, 12, 2),
                  entries: [_sampleLog(addedByName: 'Axel')],
                  selectedIds: const {},
                  pendingAction: null,
                  canShareHousehold: true,
                  nowOverride: DateTime(2026, 12, 2, 12, 30),
                  onAddAtHour: (_) {},
                  onToggleSelect: (_) {},
                  onEditItem: (_) {},
                  onShareSlotToHousehold: (hour, _) async {
                    sharedHour = hour;
                  },
                  onDeleteItem: (_) async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final scrollable = find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        );
        await tester.scrollUntilVisible(
          find.byIcon(Icons.group_add_outlined),
          120,
          scrollable: scrollable.first,
        );
        await tester.pumpAndSettle();

        expect(find.text('Ajouté par Axel'), findsOneWidget);
        expect(find.byIcon(Icons.group_add_outlined), findsOneWidget);

        await tester.ensureVisible(find.byIcon(Icons.group_add_outlined));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.group_add_outlined));
        await tester.pumpAndSettle();
        expect(sharedHour, 12);
      },
    );

    testWidgets(
      'JournalEditLogSheet hides Copier vers le foyer for solo user and wires it for household',
      (tester) async {
        final fakeJournalRepo = _RecordingJournalRepository();

        // 1) Solo user -> button hidden
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              journalRepositoryProvider.overrideWithValue(fakeJournalRepo),
              profileProvider.overrideWith(
                (ref) => ProfileNotifier(
                  ref,
                  ProfileRepository(Dio()),
                  autoLoad: false,
                )..setProfile(_profile(membersCount: 1)),
              ),
            ],
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: Scaffold(
                body: JournalEditLogSheet(item: _sampleLog()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Copier vers le foyer'), findsNothing);

        // 2) Household user -> button shown and triggers shareLogWithHousehold
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              journalRepositoryProvider.overrideWithValue(fakeJournalRepo),
              profileProvider.overrideWith(
                (ref) => ProfileNotifier(
                  ref,
                  ProfileRepository(Dio()),
                  autoLoad: false,
                )..setProfile(
                    _profile(membersCount: 2, others: const [_eloise]),
                  ),
              ),
            ],
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: Scaffold(
                body: JournalEditLogSheet(item: _sampleLog()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final scrollable = find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        );
        await tester.scrollUntilVisible(
          find.text('Copier vers le foyer'),
          200,
          scrollable: scrollable.first,
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Copier vers le foyer'));
        await tester.pumpAndSettle();

        expect(fakeJournalRepo.sharedLogIds, ['log-123']);
        expect(find.text('Copié pour Éloïse'), findsOneWidget);
      },
    );
  });
}
