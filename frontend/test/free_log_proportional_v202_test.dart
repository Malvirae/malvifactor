import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/food_logger/providers/food_basket_provider.dart';
import 'package:malvifactor/features/journal/data/journal_repository.dart';
import 'package:malvifactor/features/journal/presentation/journal_screen.dart';

class _CapturedLogUpdate {
  const _CapturedLogUpdate({
    required this.logId,
    this.quantityG,
    this.kcal,
    this.proteinG,
    this.fatG,
    this.carbsG,
  });

  final String logId;
  final double? quantityG;
  final double? kcal;
  final double? proteinG;
  final double? fatG;
  final double? carbsG;
}

class _FakeJournalRepository extends JournalRepository {
  _FakeJournalRepository() : super(Dio());

  final List<_CapturedLogUpdate> updates = [];

  @override
  Future<void> updateLog({
    required String logId,
    double? quantityG,
    TimeOfDay? loggedTime,
    String? foodId,
    String? customName,
    double? kcal,
    double? proteinG,
    double? fatG,
    double? carbsG,
  }) async {
    updates.add(
      _CapturedLogUpdate(
        logId: logId,
        quantityG: quantityG,
        kcal: kcal,
        proteinG: proteinG,
        fatG: fatG,
        carbsG: carbsG,
      ),
    );
  }
}

FoodLogItemModel _freeLog({
  required double quantityG,
  double kcal = 500,
  double proteinG = 35,
  double fatG = 15,
  double carbsG = 55,
}) {
  return FoodLogItemModel(
    id: 'log-free-1',
    loggedDate: '2026-12-01',
    loggedTime: '12:30:00',
    foodId: null,
    recipeId: null,
    customName: 'Bol poulet IA',
    displayName: 'Bol poulet IA',
    source: 'quick_add',
    quantityG: quantityG,
    kcal: kcal,
    proteinG: proteinG,
    fatG: fatG,
    carbsG: carbsG,
  );
}

TextField _findTextFieldByLabel(WidgetTester tester, String label) {
  final finder = find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == label,
  );
  return tester.widget<TextField>(finder);
}

Finder _finderByLabel(String label) {
  return find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == label,
  );
}

void main() {
  group('JournalEditLogSheet proportional free-log scaling', () {
    testWidgets(
      'clears weight safely without resetting baseline, scales 150 -> 120 -> 300 with zero drift, and re-anchors manual macro edits',
      (tester) async {
        final fakeRepo = _FakeJournalRepository();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              journalRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: Scaffold(
                body: JournalEditLogSheet(item: _freeLog(quantityG: 150.0)),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(_findTextFieldByLabel(tester, 'Quantité (g)').controller?.text, '150');
        expect(_findTextFieldByLabel(tester, 'Kcal').controller?.text, '500');
        expect(_findTextFieldByLabel(tester, 'Prot (g)').controller?.text, '35');
        expect(_findTextFieldByLabel(tester, 'Lip (g)').controller?.text, '15');
        expect(_findTextFieldByLabel(tester, 'Glu (g)').controller?.text, '55');

        // 1. Temporarily clear the weight field -> must NOT zero out macros or destroy baseline!
        await tester.enterText(_finderByLabel('Quantité (g)'), '');
        await tester.pumpAndSettle();
        expect(_findTextFieldByLabel(tester, 'Kcal').controller?.text, '500');
        expect(_findTextFieldByLabel(tester, 'Prot (g)').controller?.text, '35');

        // 2. Type 120 g -> exact 80% of 150 g baseline
        await tester.enterText(_finderByLabel('Quantité (g)'), '120');
        await tester.pumpAndSettle();
        expect(_findTextFieldByLabel(tester, 'Kcal').controller?.text, '400');
        expect(_findTextFieldByLabel(tester, 'Prot (g)').controller?.text, '28');
        expect(_findTextFieldByLabel(tester, 'Lip (g)').controller?.text, '12');
        expect(_findTextFieldByLabel(tester, 'Glu (g)').controller?.text, '44');

        // 3. Edit repeatedly to 300 g -> exact 200% of original 150 g baseline (zero rounding drift)
        await tester.enterText(_finderByLabel('Quantité (g)'), '300');
        await tester.pumpAndSettle();
        expect(_findTextFieldByLabel(tester, 'Kcal').controller?.text, '1000');
        expect(_findTextFieldByLabel(tester, 'Prot (g)').controller?.text, '70');
        expect(_findTextFieldByLabel(tester, 'Lip (g)').controller?.text, '30');
        expect(_findTextFieldByLabel(tester, 'Glu (g)').controller?.text, '110');

        // 4. Back to 120 g, then manually override Prot (g) from 28 -> 36, then double weight to 240 g
        await tester.enterText(_finderByLabel('Quantité (g)'), '120');
        await tester.pumpAndSettle();
        await tester.enterText(_finderByLabel('Prot (g)'), '36');
        await tester.pumpAndSettle();
        await tester.enterText(_finderByLabel('Quantité (g)'), '240');
        await tester.pumpAndSettle();

        expect(_findTextFieldByLabel(tester, 'Kcal').controller?.text, '800');
        expect(_findTextFieldByLabel(tester, 'Prot (g)').controller?.text, '72');
        expect(_findTextFieldByLabel(tester, 'Lip (g)').controller?.text, '24');
        expect(_findTextFieldByLabel(tester, 'Glu (g)').controller?.text, '88');

        // 5. Submit and verify payload sent to JournalRepository
        await tester.tap(find.text('Mettre à jour'));
        await tester.pumpAndSettle();
        expect(fakeRepo.updates, hasLength(1));
        expect(fakeRepo.updates.first.quantityG, 240.0);
        expect(fakeRepo.updates.first.kcal, 800.0);
        expect(fakeRepo.updates.first.proteinG, 72.0);
        expect(fakeRepo.updates.first.fatG, 24.0);
        expect(fakeRepo.updates.first.carbsG, 88.0);
      },
    );

    testWidgets(
      'weightless free entry (quantityG == 0) keeps macros intact when informative weight is typed',
      (tester) async {
        final fakeRepo = _FakeJournalRepository();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              journalRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: Scaffold(
                body: JournalEditLogSheet(
                  item: _freeLog(
                    quantityG: 0.0,
                    kcal: 650,
                    proteinG: 40,
                    fatG: 20,
                    carbsG: 75,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(_findTextFieldByLabel(tester, 'Quantité (g)').controller?.text, '');
        expect(_findTextFieldByLabel(tester, 'Kcal').controller?.text, '650');

        // Enter informative weight 250 g -> macros must stay 650 / 40 / 20 / 75 (not zeroed!)
        await tester.enterText(_finderByLabel('Quantité (g)'), '250');
        await tester.pumpAndSettle();
        expect(_findTextFieldByLabel(tester, 'Kcal').controller?.text, '650');
        expect(_findTextFieldByLabel(tester, 'Prot (g)').controller?.text, '40');
        expect(_findTextFieldByLabel(tester, 'Lip (g)').controller?.text, '20');
        expect(_findTextFieldByLabel(tester, 'Glu (g)').controller?.text, '75');

        await tester.tap(find.text('Mettre à jour'));
        await tester.pumpAndSettle();
        expect(fakeRepo.updates, hasLength(1));
        expect(fakeRepo.updates.first.quantityG, 250.0);
        expect(fakeRepo.updates.first.kcal, 650.0);
      },
    );
  });

  group('BasketItem quick-add proportional scaling', () {
    test('scales quick-add basket item proportionally when weight changes', () {
      const item = BasketItem(
        localId: 'b-1',
        itemType: 'quick',
        source: 'quick_add',
        customName: 'Plat IA',
        name: 'Plat IA',
        quantityG: 150.0,
        kcalPer100g: 500.0 * 100.0 / 150.0,
        proteinPer100g: 35.0 * 100.0 / 150.0,
        fatPer100g: 15.0 * 100.0 / 150.0,
        carbsPer100g: 55.0 * 100.0 / 150.0,
        kcal: 500.0,
        proteinG: 35.0,
        fatG: 15.0,
        carbsG: 55.0,
      );

      final scaled = item.withQuantity(120.0);
      expect(scaled.quantityG, 120.0);
      expect(scaled.kcal, 400.0);
      expect(scaled.proteinG, 28.0);
      expect(scaled.fatG, 12.0);
      expect(scaled.carbsG, 44.0);
      expect(scaled.toBatchPayloadItem()['quantity_g'], 120.0);
    });
  });
}
