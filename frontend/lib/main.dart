import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:malvifactor/core/config/chart_preferences_provider.dart';
import 'package:malvifactor/core/router/app_router.dart';
import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/ios_numeric_keyboard_accessory.dart';
import 'package:malvifactor/shared/widgets/signature_splash_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('fr_FR');
  final prefs = await SharedPreferences.getInstance();
  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
      child: const MalviFactorApp(),
    ),
  );
}

class MalviFactorApp extends ConsumerWidget {
  const MalviFactorApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: 'MalviFactor',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      routerConfig: router,
      builder: (context, child) {
        return IosNumericKeyboardAccessory(
          child: MalviFactorSplashOverlay(
            child: child ?? const ColoredBox(color: kSplashOledBackground),
          ),
        );
      },
      locale: const Locale('fr', 'FR'),
      supportedLocales: const [Locale('fr', 'FR'), Locale('en', 'US')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
    );
  }
}
