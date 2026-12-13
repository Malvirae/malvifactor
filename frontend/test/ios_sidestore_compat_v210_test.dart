import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:malvifactor/core/services/ota_update_service.dart';
import 'package:malvifactor/core/utils/number_parsing.dart';
import 'package:malvifactor/core/widgets/ios_numeric_keyboard_accessory.dart';
import 'package:malvifactor/features/more/presentation/about_updates_screen.dart';
import 'package:malvifactor/features/more/presentation/health_sync_screen.dart';
import 'package:malvifactor/features/profile/data/profile_repository.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';

UserProfileModel _sampleProfile() {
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
    currentTdeeKcal: 2550,
    currentCalorieTarget: 2150,
    currentProteinG: 160,
    currentFatG: 65,
    currentCarbsG: 230,
    onboardingCompleted: true,
    weightTrendMode: 'v2',
    weightTrendUseGoal: false,
    updatedAt: DateTime(2026, 12, 13),
  );
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
  });

  group('French decimal / numeric normalization', () {
    test('parseFrDouble & parseFrInt accept commas, dots and French spaces', () {
      expect(parseFrDouble('72,4'), 72.4);
      expect(parseFrDouble('72.4'), 72.4);
      expect(parseFrDouble('1\u00A0250,5'), 1250.5);
      expect(parseFrDouble(' 1 250,75 '), 1250.75);
      expect(parseFrDouble('   '), isNull);
      expect(parseFrDouble('abc'), isNull);

      expect(parseFrInt('2 450'), 2450);
      expect(parseFrInt(''), isNull);
    });

    test('isNumericTextInputType matches both int and decimal numeric modes', () {
      expect(isNumericTextInputType(TextInputType.number), isTrue);
      expect(
        isNumericTextInputType(
          const TextInputType.numberWithOptions(decimal: true),
        ),
        isTrue,
      );
      expect(
        isNumericTextInputType(
          const TextInputType.numberWithOptions(signed: true, decimal: true),
        ),
        isTrue,
      );
      expect(isNumericTextInputType(TextInputType.text), isFalse);
      expect(isNumericTextInputType(TextInputType.emailAddress), isFalse);
    });
  });

  group('IosNumericKeyboardAccessory', () {
    testWidgets(
      'shows OLED OK bar when numeric TextField is focused on iOS and dismisses focus on OK tap, while staying hidden on text fields or non-iOS',
      (tester) async {
        final numFocus = FocusNode();
        final textFocus = FocusNode();
        addTearDown(() {
          numFocus.dispose();
          textFocus.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            builder: (context, child) => IosNumericKeyboardAccessory(
              enabledOverride: true,
              keyboardHeightOverride: 280,
              child: child!,
            ),
            home: Scaffold(
              body: Column(
                children: [
                  TextField(
                    key: const ValueKey<String>('num_field'),
                    focusNode: numFocus,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                  ),
                  TextField(
                    key: const ValueKey<String>('text_field'),
                    focusNode: textFocus,
                    keyboardType: TextInputType.text,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initially unfocused -> hidden.
        expect(
          find.byKey(const ValueKey<String>('ios_numeric_keyboard_bar')),
          findsNothing,
        );

        // Focus text field -> bar remains hidden.
        await tester.tap(find.byKey(const ValueKey<String>('text_field')));
        await tester.pumpAndSettle();
        expect(textFocus.hasFocus, isTrue);
        expect(
          find.byKey(const ValueKey<String>('ios_numeric_keyboard_bar')),
          findsNothing,
        );

        // Focus decimal numeric field -> OLED OK bar appears.
        await tester.tap(find.byKey(const ValueKey<String>('num_field')));
        await tester.pumpAndSettle();
        expect(numFocus.hasFocus, isTrue);
        expect(
          find.byKey(const ValueKey<String>('ios_numeric_keyboard_bar')),
          findsOneWidget,
        );
        expect(find.text('OK'), findsOneWidget);

        // Tap OK -> dismisses focus and hides bar.
        await tester.tap(
          find.byKey(const ValueKey<String>('ios_numeric_keyboard_done_button')),
        );
        await tester.pumpAndSettle();
        expect(numFocus.hasFocus, isFalse);
        expect(
          find.byKey(const ValueKey<String>('ios_numeric_keyboard_bar')),
          findsNothing,
        );

        // When disabled (Android/Web) -> never shown even when focused.
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            builder: (context, child) => IosNumericKeyboardAccessory(
              enabledOverride: false,
              keyboardHeightOverride: 280,
              child: child!,
            ),
            home: Scaffold(
              body: TextField(
                key: const ValueKey<String>('num_field_android'),
                focusNode: numFocus,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
              ),
            ),
          ),
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('num_field_android')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('ios_numeric_keyboard_bar')),
          findsNothing,
        );
      },
    );
  });

  group('iOS vs Android/Web UI adaptations', () {
    testWidgets(
      'HealthSyncScreen hides Google Health Connect on iOS while keeping WeightTrendAlgorithmCard & manual weight, and keeps Health Connect on Android',
      (tester) async {
        // iOS mode
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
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
              home: const HealthSyncScreen(isIosOverride: true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Google Health Connect'), findsNothing);
        expect(find.text('Synchroniser maintenant'), findsNothing);
        expect(find.text('Algorithme Tendance de poids'), findsOneWidget);
        expect(find.text('Saisir une pesée manuelle'), findsOneWidget);

        // Non-iOS mode (Android preserved identically)
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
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
              home: const HealthSyncScreen(isIosOverride: false),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Google Health Connect'), findsOneWidget);
        expect(find.text('Synchroniser maintenant'), findsOneWidget);
        expect(find.text('Algorithme Tendance de poids'), findsOneWidget);
      },
    );

    testWidgets(
      'AboutUpdatesScreen replaces APK update check with SideStore source copy on iOS and preserves APK updater on Android',
      (tester) async {
        String? copiedClipboardText;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedClipboardText =
                  (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
        });

        // iOS mode
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: const AboutUpdatesScreen(isIosOverride: true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Vérifier les mises à jour'), findsNothing);
        expect(find.textContaining('iOS'), findsWidgets);
        expect(find.text('Copier la source SideStore'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey<String>('copy_sidestore_source_button')),
        );
        await tester.pumpAndSettle();

        expect(copiedClipboardText, kSideStoreSourceUrl);
        expect(find.text('URL de la source SideStore copiée.'), findsOneWidget);

        // Non-iOS mode (Android APK updater preserved)
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: const AboutUpdatesScreen(isIosOverride: false),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Vérifier les mises à jour'), findsOneWidget);
        expect(find.text('Copier la source SideStore'), findsNothing);
      },
    );
  });
}
