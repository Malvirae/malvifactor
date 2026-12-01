import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:malvifactor/core/network/network_error_utils.dart';
import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/features/admin/data/admin_repository.dart';
import 'package:malvifactor/features/admin/presentation/admin_console_screen.dart';
import 'package:malvifactor/features/admin/presentation/admin_formatters.dart';
import 'package:malvifactor/features/auth/data/auth_repository.dart';
import 'package:malvifactor/features/auth/providers/auth_provider.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
  });

  group('Admin pure formatters', () {
    test('formats byte sizes in French units', () {
      expect(formatBytesFr(512), '512 o');
      expect(formatBytesFr(15360), '15,0 Ko');
      expect(formatBytesFr(14889779), '14,2 Mo');
      expect(formatBytesFr(2147483648), '2,00 Go');
    });

    test('formats uptime cleanly across seconds, minutes, hours, days', () {
      expect(formatUptimeFr(42), '42 s');
      expect(formatUptimeFr(720), '12 min');
      expect(formatUptimeFr(3 * 3600 + 5 * 60), '3h 05m');
      expect(formatUptimeFr(2 * 86400 + 6 * 3600), '2j 6h');
    });

    test('formats relative user activity and quota chips', () {
      final now = DateTime.utc(2026, 12, 1, 18, 0);
      expect(
        formatRelativeActivityFr(
          now.subtract(const Duration(seconds: 20)),
          null,
          now: now,
        ),
        'Actif à l’instant',
      );
      expect(
        formatRelativeActivityFr(
          now.subtract(const Duration(minutes: 12)),
          null,
          now: now,
        ),
        'Actif il y a 12 min',
      );
      expect(
        formatRelativeActivityFr(
          now.subtract(const Duration(hours: 4)),
          null,
          now: now,
        ),
        'Actif il y a 4 h',
      );
      expect(
        formatUserAiQuotaSummary(
          usedToday: 3,
          overrideLimit: null,
          defaultLimit: 15,
        ),
        '3/15',
      );
      expect(
        formatUserAiQuotaSummary(
          usedToday: 7,
          overrideLimit: 0,
          defaultLimit: 15,
        ),
        '7/∞',
      );
      expect(
        formatUserAiQuotaSummary(
          usedToday: 2,
          overrideLimit: 5,
          defaultLimit: 15,
        ),
        '2/5',
      );
    });
  });

  group('AI 503 kill-switch does not falsely trigger offline mode', () {
    test('structured ai_disabled 503 is not classified as connectivity error', () {
      final req = RequestOptions(path: '/api/v1/foods/estimate-ai');
      final errAiDisabled = DioException(
        requestOptions: req,
        type: DioExceptionType.badResponse,
        response: Response<dynamic>(
          requestOptions: req,
          statusCode: 503,
          data: {
            'detail': {
              'code': 'ai_disabled',
              'message':
                  "Les fonctions IA sont temporairement désactivées par l'administrateur.",
            },
          },
        ),
      );
      expect(isTransientConnectivityError(errAiDisabled), isFalse);
      expect(shouldForceLogoutOnError(errAiDisabled), isFalse);
    });
  });

  group('AdminConsoleScreen OLED 4-tab layout & MaintenanceBannerPreview', () {
    final sampleOverview = AdminOverviewModel(
      system: const AdminSystemHealthModel(
        dbStatus: 'ok',
        dbLatencyMs: 3.2,
        dbSizeBytes: 14889779,
        uptimeSeconds: 93600,
        pythonVersion: '3.12.8',
        fastapiVersion: '0.115.6',
        geminiConfigured: true,
        geminiModel: 'gemini-3.5-flash-lite',
      ),
      counts: const AdminVolumetryCountsModel(
        usersTotal: 3,
        usersActive: 2,
        householdsTotal: 2,
        foodsCiqual: 3185,
        foodsOff: 420,
        foodsCustom: 27,
        recipesTotal: 14,
        foodLogsTotal: 1240,
        weighInsTotal: 85,
      ),
      aiTelemetry: const AdminAiTelemetryModel(
        aiEnabled: true,
        callsToday: 9,
        calls7d: 44,
        calls30d: 132,
        errors7d: 1,
        quotaBlocked7d: 2,
        errorRate7d: 2.2,
        tokens7d: 48200,
        promptTokens7d: 31000,
        responseTokens7d: 17200,
        globalDailyLimit: 150,
        globalRemainingToday: 141,
        byFeature: [
          AdminAiFeatureStatModel(
            feature: 'food_estimate',
            callsToday: 7,
            calls7d: 32,
            calls30d: 98,
            errors7d: 1,
            avgLatencyMs: 1450,
          ),
          AdminAiFeatureStatModel(
            feature: 'label_scan',
            callsToday: 2,
            calls7d: 12,
            calls30d: 34,
            errors7d: 0,
            avgLatencyMs: 1820,
          ),
        ],
      ),
      settings: const AdminSettingsModel(
        allowPublicRegistration: false,
        aiEnabled: true,
        aiDailyLimitDefault: 15,
        aiGlobalDailyLimit: 150,
        maintenanceBanner: 'Maintenance planifiée à 23h',
      ),
      households: [
        AdminHouseholdModel(
          id: 1,
          name: 'Foyer Principal',
          createdAt: DateTime.utc(2026, 1, 1),
          membersCount: 2,
          recipesCount: 10,
          customFoodsCount: 20,
        ),
        AdminHouseholdModel(
          id: 2,
          name: 'Foyer Vide',
          createdAt: DateTime.utc(2026, 6, 1),
          membersCount: 0,
          recipesCount: 0,
          customFoodsCount: 0,
        ),
      ],
      users: [
        AdminUserModel(
          id: 'u-admin',
          username: 'malvira',
          email: 'axel@example.com',
          displayName: 'Axel',
          isAdmin: true,
          isActive: true,
          householdId: 1,
          householdName: 'Foyer Principal',
          createdAt: DateTime.utc(2026, 1, 1),
          onboardingCompleted: true,
          lastActiveAt: DateTime.now().subtract(const Duration(minutes: 12)),
          aiCallsToday: 3,
          aiCalls7d: 18,
          foodLogsCount: 840,
          tokenVersion: 1,
        ),
        AdminUserModel(
          id: 'u-guest',
          username: 'maman',
          email: 'maman@example.com',
          displayName: 'Maman',
          isAdmin: false,
          isActive: false,
          householdId: 1,
          householdName: 'Foyer Principal',
          createdAt: DateTime.utc(2026, 2, 1),
          onboardingCompleted: true,
          aiCallsToday: 0,
          aiCalls7d: 2,
          aiDailyLimitOverride: 0,
          foodLogsCount: 120,
          tokenVersion: 2,
        ),
      ],
    );

    testWidgets('renders 4 tabs (Cockpit, Utilisateurs, Foyers, Système) with KPIs',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            adminOverviewProvider.overrideWith((ref) async => sampleOverview),
            authProvider.overrideWith((ref) {
              final notifier = AuthNotifier(
                ref,
                _DummyAuthRepo(),
              );
              return notifier;
            }),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const MediaQuery(
              data: MediaQueryData(disableAnimations: true),
              child: AdminConsoleScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify all 4 tab titles
      expect(find.text('Cockpit'), findsOneWidget);
      expect(find.text('Utilisateurs'), findsOneWidget);
      expect(find.text('Foyers'), findsOneWidget);
      expect(find.text('Système'), findsOneWidget);

      final verticalScrollable = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );

      // Tab 1 Cockpit KPIs & telemetry
      expect(find.text('14,2 Mo · 3,2 ms'), findsOneWidget);
      expect(find.text('9 / 150'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Voir le journal IA'),
        200,
        scrollable: verticalScrollable,
      );
      expect(find.text('Voir le journal IA'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Volumétrie BDD'),
        200,
        scrollable: verticalScrollable,
      );
      expect(find.text('Volumétrie BDD'), findsOneWidget);

      // Tab 2 Utilisateurs
      await tester.tap(find.text('Utilisateurs'));
      await tester.pumpAndSettle();
      expect(find.text('@malvira'), findsOneWidget);
      expect(find.text('3/15'), findsOneWidget);
      expect(find.text('Suspendu'), findsOneWidget);
      expect(find.text('0/∞'), findsOneWidget);

      // Tab 3 Foyers
      await tester.tap(find.text('Foyers'));
      await tester.pumpAndSettle();
      expect(find.text('Foyer Principal'), findsOneWidget);
      expect(find.text('Foyer Vide'), findsOneWidget);

      // Tab 4 Système
      await tester.tap(find.text('Système'));
      await tester.pumpAndSettle();
      expect(find.text('Fonctions IA actives'), findsOneWidget);
      expect(find.text('Maintenance planifiée à 23h'), findsWidgets);
      await tester.scrollUntilVisible(
        find.text('Purger les logs IA (> 30 j)'),
        250,
        scrollable: verticalScrollable.first,
      );
      expect(find.text('Télécharger Backup (.json.gz)'), findsOneWidget);
      expect(find.text('Purger les logs IA (> 30 j)'), findsOneWidget);
    });

    testWidgets('MaintenanceBannerPreview triggers dismiss callback',
        (tester) async {
      var dismissed = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: MaintenanceBannerPreview(
              message: 'Redémarrage à 23h00',
              onDismiss: () => dismissed = true,
            ),
          ),
        ),
      );

      expect(find.text('Redémarrage à 23h00'), findsOneWidget);
      await tester.tap(find.byType(InkWell));
      await tester.pump();
      expect(dismissed, isTrue);
    });
  });
}

class _DummyAuthRepo extends AuthRepository {
  _DummyAuthRepo()
      : super(
          dio: Dio(),
          storage: _NoopStorage(),
        );

  @override
  Future<bool> hasStoredAccessToken() async => false;
}

class _NoopStorage extends Fake implements FlutterSecureStorage {
  _NoopStorage();
}
