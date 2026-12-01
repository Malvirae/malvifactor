import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:malvifactor/shared/widgets/signature_splash_screen.dart';

void main() {
  group('SplashChoreographyValues 1.65s multi-stage timing', () {
    test('stage 1 (0% -> 40%): halo awakens and 4 arcs draw with orbital deceleration', () {
      final t0 = SplashChoreographyValues.evaluate(0.0);
      final t20 = SplashChoreographyValues.evaluate(0.20);
      final t40 = SplashChoreographyValues.evaluate(0.40);

      expect(t0.haloOpacity, 0.0);
      expect(t0.arcSweepProgress, 0.0);
      expect(t0.arcRotationRad, lessThan(-2.0));

      expect(t20.haloOpacity, greaterThan(0.3));
      expect(t20.arcSweepProgress, greaterThan(0.5));
      expect(t20.arcRotationRad, greaterThan(t0.arcRotationRad));
      expect(t20.arcRotationRad, lessThan(0.0));

      expect(t40.haloOpacity, closeTo(1.0, 1e-6));
      expect(t40.arcSweepProgress, closeTo(1.0, 1e-6));
      expect(t40.arcRotationRad, closeTo(0.0, 1e-6));
    });

    test('stage 2 (22% -> 58% + sheen 45% -> 72%): M bounces cleanly and catches diagonal sheen', () {
      final beforeM = SplashChoreographyValues.evaluate(0.20);
      final peakM = SplashChoreographyValues.evaluate(0.46);
      final settledM = SplashChoreographyValues.evaluate(0.58);
      final midSheen = SplashChoreographyValues.evaluate(0.58);
      final afterSheen = SplashChoreographyValues.evaluate(0.75);

      expect(beforeM.mOpacity, 0.0);
      expect(beforeM.mScale, closeTo(0.55, 1e-6));

      expect(peakM.mOpacity, closeTo(1.0, 1e-6));
      expect(peakM.mScale, greaterThan(1.02));

      expect(settledM.mScale, closeTo(1.0, 1e-6));
      expect(midSheen.sheenProgress, greaterThan(0.3));
      expect(midSheen.sheenProgress, lessThan(0.8));
      expect(afterSheen.sheenProgress, 0.0);
    });

    test('stage 3 (50% -> 78%): translucent ripple expands and MalviFactor tightens letterSpacing', () {
      final start = SplashChoreographyValues.evaluate(0.50);
      final mid = SplashChoreographyValues.evaluate(0.64);
      final end = SplashChoreographyValues.evaluate(0.78);

      expect(start.rippleScale, closeTo(1.0, 1e-6));
      expect(start.rippleOpacity, closeTo(0.35, 1e-6));
      expect(start.wordmarkOffsetY, closeTo(14.0, 1e-6));
      expect(start.wordmarkLetterSpacing, closeTo(6.0, 1e-6));

      expect(mid.rippleScale, greaterThan(1.2));
      expect(mid.rippleOpacity, lessThan(0.20));
      expect(mid.wordmarkOffsetY, lessThan(7.0));
      expect(mid.wordmarkLetterSpacing, lessThan(4.0));

      expect(end.rippleScale, closeTo(1.45, 1e-6));
      expect(end.rippleOpacity, closeTo(0.0, 1e-6));
      expect(end.wordmarkOffsetY, closeTo(0.0, 1e-6));
      expect(end.wordmarkLetterSpacing, closeTo(1.8, 1e-6));
    });

    test('stage 4 (82% -> 100%): rings expand to 1.18 while entire splash fades to 0', () {
      final beforeExit = SplashChoreographyValues.evaluate(0.82);
      final midExit = SplashChoreographyValues.evaluate(0.91);
      final done = SplashChoreographyValues.evaluate(1.0);

      expect(beforeExit.ringExitScale, closeTo(1.0, 1e-6));
      expect(beforeExit.overlayOpacity, closeTo(1.0, 1e-6));

      expect(midExit.ringExitScale, closeTo(1.09, 0.02));
      expect(midExit.overlayOpacity, closeTo(0.5, 0.05));

      expect(done.ringExitScale, closeTo(1.18, 1e-6));
      expect(done.overlayOpacity, closeTo(0.0, 1e-6));
    });

    test('reducedMotion skips orbital/bounce/ripple motion and keeps gentle exit fade', () {
      final start = SplashChoreographyValues.evaluate(0.0, reducedMotion: true);
      final end = SplashChoreographyValues.evaluate(1.0, reducedMotion: true);

      expect(start.arcSweepProgress, 1.0);
      expect(start.arcRotationRad, 0.0);
      expect(start.mScale, 1.0);
      expect(start.wordmarkOffsetY, 0.0);
      expect(start.wordmarkLetterSpacing, 1.8);
      expect(start.overlayOpacity, 1.0);
      expect(end.ringExitScale, 1.0);
      expect(end.overlayOpacity, 0.0);
    });
  });

  group('MalviFactorSplashOverlay lifecycle & Future.wait synchronization', () {
    testWidgets(
      'plays full ~1.65s choreography even when session init finishes immediately',
      (tester) async {
        var completed = false;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: MalviFactorSplashOverlay(
                initFuture: Future<void>.value(),
                onCompleted: () => completed = true,
                child: const Scaffold(body: Center(child: Text('LIVE_APP'))),
              ),
            ),
          ),
        );

        // Still playing cleanly at 400ms and 1200ms (zero 200ms flash cut!)
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(MalviFactorSplashCanvas), findsOneWidget);
        expect(completed, isFalse);

        await tester.pump(const Duration(milliseconds: 800));
        expect(find.byType(MalviFactorSplashCanvas), findsOneWidget);
        expect(completed, isFalse);

        // Reaches 1353ms intro end, enters exit dissolve, finishes by 1700ms
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump();

        expect(completed, isTrue);
        expect(find.byType(MalviFactorSplashCanvas), findsNothing);
        expect(find.text('LIVE_APP'), findsOneWidget);
      },
    );

    testWidgets(
      'holds gracefully at 82% if slow session init is still pending, then dissolves on ready',
      (tester) async {
        final slowInit = Completer<void>();
        var completed = false;

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: MalviFactorSplashOverlay(
                initFuture: slowInit.future,
                onCompleted: () => completed = true,
                child: const Scaffold(body: Center(child: Text('LIVE_APP'))),
              ),
            ),
          ),
        );

        // Advance past intro duration while init is still pending -> stays visible
        await tester.pump(const Duration(milliseconds: 1600));
        expect(find.byType(MalviFactorSplashCanvas), findsOneWidget);
        expect(completed, isFalse);

        // Now session resolves -> exit dissolve (~297ms) runs and finishes
        slowInit.complete();
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump();

        expect(completed, isTrue);
        expect(find.byType(MalviFactorSplashCanvas), findsNothing);
        expect(find.text('LIVE_APP'), findsOneWidget);
      },
    );

    testWidgets(
      'respects MediaQuery disableAnimations with a short gentle fade (~400ms)',
      (tester) async {
        var completed = false;

        await tester.pumpWidget(
          ProviderScope(
            child: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: MaterialApp(
                home: MalviFactorSplashOverlay(
                  initFuture: Future<void>.value(),
                  onCompleted: () => completed = true,
                  child: const Scaffold(body: Center(child: Text('LIVE_APP'))),
                ),
              ),
            ),
          ),
        );

        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump(const Duration(milliseconds: 220));
        await tester.pump();

        expect(completed, isTrue);
        expect(find.byType(MalviFactorSplashCanvas), findsNothing);
      },
    );
  });
}
