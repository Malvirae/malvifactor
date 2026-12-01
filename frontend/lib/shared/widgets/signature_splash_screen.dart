import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/features/auth/providers/auth_provider.dart';
import 'package:malvifactor/features/profile/data/profile_repository.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';

/// Pure OLED dark backdrop shared between Android launch theme and Flutter splash.
const Color kSplashOledBackground = Color(0xFF080A0F);

/// Total duration of the full signature choreography (1.65 s).
const Duration kSplashTotalDuration = Duration(milliseconds: 1650);

/// Duration from `0% -> 82%` (~1353 ms) before the exit dissolve starts.
const Duration kSplashIntroDuration = Duration(milliseconds: 1353);

/// Duration from `82% -> 100%` (~297 ms) for the choreographed exit dissolve.
const Duration kSplashExitDuration = Duration(milliseconds: 297);

/// Shortened fade timings when the OS requests reduced motion.
const Duration kSplashReducedHoldDuration = Duration(milliseconds: 220);
const Duration kSplashReducedFadeDuration = Duration(milliseconds: 180);

/// Boundary where the intro choreography settles and the exit dissolve begins.
const double kSplashExitStart = 0.82;

/// Marks whether the cold-start signature splash overlay has completed once.
final startupSplashCompletedProvider = StateProvider<bool>((ref) => false);

/// Pure choreography state computed deterministically from normalized progress [t] (`0..1`).
class SplashChoreographyValues {
  const SplashChoreographyValues({
    required this.haloOpacity,
    required this.arcSweepProgress,
    required this.arcRotationRad,
    required this.arcGlowStrength,
    required this.ringExitScale,
    required this.mOpacity,
    required this.mScale,
    required this.sheenProgress,
    required this.rippleScale,
    required this.rippleOpacity,
    required this.wordmarkOpacity,
    required this.wordmarkOffsetY,
    required this.wordmarkLetterSpacing,
    required this.overlayOpacity,
  });

  final double haloOpacity;
  final double arcSweepProgress;
  final double arcRotationRad;
  final double arcGlowStrength;
  final double ringExitScale;
  final double mOpacity;
  final double mScale;
  final double sheenProgress;
  final double rippleScale;
  final double rippleOpacity;
  final double wordmarkOpacity;
  final double wordmarkOffsetY;
  final double wordmarkLetterSpacing;
  final double overlayOpacity;

  static SplashChoreographyValues evaluate(
    double rawT, {
    bool reducedMotion = false,
  }) {
    final t = rawT.clamp(0.0, 1.0);
    final exitT = const Interval(
      kSplashExitStart,
      1.0,
      curve: Curves.easeInOutCubic,
    ).transform(t);

    if (reducedMotion) {
      return SplashChoreographyValues(
        haloOpacity: 1.0 - exitT,
        arcSweepProgress: 1.0,
        arcRotationRad: 0.0,
        arcGlowStrength: 0.7,
        ringExitScale: 1.0,
        mOpacity: 1.0,
        mScale: 1.0,
        sheenProgress: 0.0,
        rippleScale: 1.0,
        rippleOpacity: 0.0,
        wordmarkOpacity: 1.0,
        wordmarkOffsetY: 0.0,
        wordmarkLetterSpacing: 1.8,
        overlayOpacity: 1.0 - exitT,
      );
    }

    // 1) 0% -> 40%: Orbital tracing of the 4 macro arcs + soft blue radial halo
    final haloIn =
        const Interval(0.0, 0.40, curve: Curves.easeOutCubic).transform(t);
    final arcSweep =
        const Interval(0.0, 0.40, curve: Curves.easeOutCubic).transform(t);
    final arcOrbit =
        const Interval(0.0, 0.40, curve: Curves.easeOutExpo).transform(t);
    final arcRotationRad = -0.85 * math.pi * (1.0 - arcOrbit);

    // 2) 22% -> 58%: Central 'M' crisp bounce (0.55 -> 1.06 -> 1.0) & opacity 0 -> 1
    final mOpacity =
        const Interval(0.22, 0.40, curve: Curves.easeOut).transform(t);
    final mLocal = ((t - 0.22) / 0.36).clamp(0.0, 1.0);
    final double mScale;
    if (mLocal <= 0.0) {
      mScale = 0.55;
    } else if (mLocal < 0.68) {
      final rise = Curves.easeOutBack.transform(mLocal / 0.68);
      mScale = 0.55 + (1.06 - 0.55) * rise.clamp(0.0, 1.05);
    } else {
      final settle = Curves.easeInOutCubic.transform((mLocal - 0.68) / 0.32);
      mScale = 1.06 - 0.06 * settle;
    }

    // 2b) 45% -> 72%: Diagonal luminous sheen sweeping across 'M'
    final sheenProgress = (t > 0.45 && t < 0.72)
        ? const Interval(0.45, 0.72, curve: Curves.easeInOutCubic).transform(t)
        : 0.0;

    // 3) 50% -> 78%: Translucent expanding ripple + MalviFactor wordmark entrance
    final rippleRaw =
        const Interval(0.50, 0.78, curve: Curves.easeOutCubic).transform(t);
    final rippleActive = t >= 0.50 && t <= 0.78;
    final rippleScale = 1.0 + 0.45 * rippleRaw;
    final rippleOpacity = rippleActive ? 0.35 * (1.0 - rippleRaw) : 0.0;

    final wordmarkT =
        const Interval(0.50, 0.78, curve: Curves.easeOutCubic).transform(t);
    final wordmarkOpacity =
        const Interval(0.50, 0.66, curve: Curves.easeOut).transform(t);
    final wordmarkOffsetY = 14.0 * (1.0 - wordmarkT);
    final wordmarkLetterSpacing = 6.0 - (6.0 - 1.8) * wordmarkT;

    // 4) 82% -> 100%: Rings expand (1.0 -> 1.18) while whole splash fades out (1 -> 0)
    final ringExitScale = 1.0 + 0.18 * exitT;
    final overlayOpacity = (1.0 - exitT).clamp(0.0, 1.0);

    return SplashChoreographyValues(
      haloOpacity: haloIn * overlayOpacity,
      arcSweepProgress: arcSweep,
      arcRotationRad: arcRotationRad,
      arcGlowStrength: arcSweep * overlayOpacity,
      ringExitScale: ringExitScale,
      mOpacity: mOpacity,
      mScale: mScale,
      sheenProgress: sheenProgress,
      rippleScale: rippleScale,
      rippleOpacity: rippleOpacity,
      wordmarkOpacity: wordmarkOpacity,
      wordmarkOffsetY: wordmarkOffsetY,
      wordmarkLetterSpacing: wordmarkLetterSpacing,
      overlayOpacity: overlayOpacity,
    );
  }
}

/// Overlay that runs the 1.65s signature MalviFactor splash animation on top of [child]
/// in parallel with session/profile bootstrap, then dissolves cleanly into the live app.
class MalviFactorSplashOverlay extends ConsumerStatefulWidget {
  const MalviFactorSplashOverlay({
    super.key,
    required this.child,
    this.initFuture,
    this.onCompleted,
  });

  final Widget child;

  /// Optional override for deterministic testing of `Future.wait([initFuture, animFuture])`.
  final Future<void>? initFuture;

  /// Optional callback invoked once the splash finishes its exit dissolve.
  final VoidCallback? onCompleted;

  @override
  ConsumerState<MalviFactorSplashOverlay> createState() =>
      _MalviFactorSplashOverlayState();
}

class _MalviFactorSplashOverlayState
    extends ConsumerState<MalviFactorSplashOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  final Completer<void> _bootstrapCompleter = Completer<void>();

  bool _started = false;
  bool _reducedMotion = false;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: kSplashTotalDuration,
      value: 0.0,
    );
    if (widget.initFuture != null) {
      widget.initFuture!.whenComplete(_markBootstrapReady);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _reducedMotion = MediaQuery.disableAnimationsOf(context);
      _checkProviderBootstrap();
      unawaited(_runChoreography());
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool _isBootstrapReady(
    AuthState auth,
    AsyncValue<UserProfileModel> profile,
  ) {
    if (auth.status == AuthStatus.unknown) return false;
    if (auth.status == AuthStatus.unauthenticated) return true;
    return !profile.isLoading || profile.hasValue || profile.hasError;
  }

  void _checkProviderBootstrap() {
    if (widget.initFuture != null || _bootstrapCompleter.isCompleted) return;
    final auth = ref.read(authProvider);
    final profile = ref.read(profileProvider);
    if (_isBootstrapReady(auth, profile)) {
      _markBootstrapReady();
    }
  }

  void _markBootstrapReady() {
    if (!_bootstrapCompleter.isCompleted) {
      _bootstrapCompleter.complete();
    }
  }

  Future<void> _runChoreography() async {
    final introDuration =
        _reducedMotion ? kSplashReducedHoldDuration : kSplashIntroDuration;
    final exitDuration =
        _reducedMotion ? kSplashReducedFadeDuration : kSplashExitDuration;

    try {
      final introFuture = _controller
          .animateTo(
            kSplashExitStart,
            duration: introDuration,
            curve: Curves.linear,
          )
          .orCancel;

      await Future.wait<void>([
        introFuture,
        _bootstrapCompleter.future,
      ]);

      if (!mounted) return;

      await _controller
          .animateTo(
            1.0,
            duration: exitDuration,
            curve: Curves.linear,
          )
          .orCancel;

      if (!mounted) return;
      ref.read(startupSplashCompletedProvider.notifier).state = true;
      setState(() => _dismissed = true);
      widget.onCompleted?.call();
    } on TickerCanceled {
      // Widget disposed while animating (e.g. hot restart or test teardown).
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.initFuture == null && !_bootstrapCompleter.isCompleted) {
      ref.listen<AuthState>(authProvider, (_, next) {
        final profile = ref.read(profileProvider);
        if (_isBootstrapReady(next, profile)) {
          _markBootstrapReady();
        }
      });
      ref.listen<AsyncValue<UserProfileModel>>(profileProvider, (_, next) {
        final auth = ref.read(authProvider);
        if (_isBootstrapReady(auth, next)) {
          _markBootstrapReady();
        }
      });
    }

    if (_dismissed) {
      return widget.child;
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final values = SplashChoreographyValues.evaluate(
              _controller.value,
              reducedMotion: _reducedMotion,
            );
            return IgnorePointer(
              ignoring: _controller.value >= kSplashExitStart,
              child: MalviFactorSplashCanvas(values: values),
            );
          },
        ),
      ],
    );
  }
}

/// Pure stateless visual canvas for the MalviFactor signature splash screen.
class MalviFactorSplashCanvas extends StatelessWidget {
  const MalviFactorSplashCanvas({
    super.key,
    required this.values,
  });

  final SplashChoreographyValues values;

  static const double _emblemSize = 116.0;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Opacity(
        opacity: values.overlayOpacity.clamp(0.0, 1.0),
        child: ColoredBox(
          color: kSplashOledBackground,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: _emblemSize * 2.2,
                  height: _emblemSize * 2.2,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // Soft atmospheric radial blue halo + ripple + 4 glowing macro arcs
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _SplashOrbitPainter(
                            emblemSize: _emblemSize,
                            haloOpacity: values.haloOpacity,
                            arcSweepProgress: values.arcSweepProgress,
                            arcRotationRad: values.arcRotationRad,
                            arcGlowStrength: values.arcGlowStrength,
                            ringExitScale: values.ringExitScale,
                            rippleScale: values.rippleScale,
                            rippleOpacity: values.rippleOpacity,
                          ),
                        ),
                      ),
                      // Central 'M' with crisp bounce + diagonal ShaderMask sheen
                      Opacity(
                        opacity: values.mOpacity.clamp(0.0, 1.0),
                        child: Transform.scale(
                          scale: values.mScale,
                          child: _SplashShiningM(
                            size: _emblemSize,
                            sheenProgress: values.sheenProgress,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Transform.translate(
                  offset: Offset(0, values.wordmarkOffsetY - 26),
                  child: Opacity(
                    opacity: values.wordmarkOpacity.clamp(0.0, 1.0),
                    child: Text.rich(
                      TextSpan(
                        style: TextStyle(
                          fontSize: 25,
                          fontWeight: FontWeight.w800,
                          letterSpacing: values.wordmarkLetterSpacing,
                          color: AppColors.textPrimary,
                          decoration: TextDecoration.none,
                        ),
                        children: const [
                          TextSpan(text: 'Malvi'),
                          TextSpan(
                            text: 'Factor',
                            style: TextStyle(color: AppColors.calories),
                          ),
                        ],
                      ),
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SplashOrbitPainter extends CustomPainter {
  const _SplashOrbitPainter({
    required this.emblemSize,
    required this.haloOpacity,
    required this.arcSweepProgress,
    required this.arcRotationRad,
    required this.arcGlowStrength,
    required this.ringExitScale,
    required this.rippleScale,
    required this.rippleOpacity,
  });

  final double emblemSize;
  final double haloOpacity;
  final double arcSweepProgress;
  final double arcRotationRad;
  final double arcGlowStrength;
  final double ringExitScale;
  final double rippleScale;
  final double rippleOpacity;

  static const List<Color> _macroArcColors = [
    AppColors.calories, // Bleu #38BDF8
    AppColors.protein, // Orange #FB923C
    AppColors.fat, // Jaune #FACC15
    AppColors.carbs, // Vert #4ADE80
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final baseRadius = emblemSize * 0.42;

    // 1. Subtle dark-blue radial ambient halo behind the emblem
    if (haloOpacity > 0.001) {
      final haloRadius = emblemSize * 1.08;
      final haloRect = Rect.fromCircle(center: center, radius: haloRadius);
      final haloPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            AppColors.calories.withValues(alpha: 0.16 * haloOpacity),
            const Color(0xFF0E243D).withValues(alpha: 0.12 * haloOpacity),
            Colors.transparent,
          ],
          stops: const [0.0, 0.48, 1.0],
        ).createShader(haloRect);
      canvas.drawCircle(center, haloRadius, haloPaint);
    }

    // 2. Translucent circular ripple wave (50% -> 78%)
    if (rippleOpacity > 0.002) {
      final rippleRadius = baseRadius * rippleScale;
      final rippleGlowPaint = Paint()
        ..color = AppColors.calories.withValues(alpha: rippleOpacity * 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.0);
      canvas.drawCircle(center, rippleRadius, rippleGlowPaint);

      final rippleCrispPaint = Paint()
        ..color = AppColors.calories.withValues(alpha: rippleOpacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5;
      canvas.drawCircle(center, rippleRadius, rippleCrispPaint);
    }

    // 3. Four macro arcs drawing progressively with orbital deceleration + soft glow
    if (arcSweepProgress > 0.001) {
      final scaledRadius = baseRadius * ringExitScale;
      final ringStroke = emblemSize * 0.082;
      final rect = Rect.fromCircle(center: center, radius: scaledRadius);

      const gapRad = 22.0 * math.pi / 180.0;
      const spanRad = (2 * math.pi - 4 * gapRad) / 4.0;
      const startBase = -math.pi / 2 + gapRad / 2;

      for (var i = 0; i < 4; i++) {
        final start = startBase + arcRotationRad + i * (spanRad + gapRad);
        final sweep = spanRad * arcSweepProgress;
        final color = _macroArcColors[i];

        // Soft outer luminous halo on each macro arc
        if (arcGlowStrength > 0.01) {
          final glowPaint = Paint()
            ..color = color.withValues(alpha: 0.42 * arcGlowStrength)
            ..style = PaintingStyle.stroke
            ..strokeWidth = ringStroke * 1.45
            ..strokeCap = StrokeCap.round
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7.0);
          canvas.drawArc(rect, start, sweep, false, glowPaint);
        }

        // Crisp foreground stroke
        final strokePaint = Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = ringStroke
          ..strokeCap = StrokeCap.round;
        canvas.drawArc(rect, start, sweep, false, strokePaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SplashOrbitPainter oldDelegate) {
    return oldDelegate.haloOpacity != haloOpacity ||
        oldDelegate.arcSweepProgress != arcSweepProgress ||
        oldDelegate.arcRotationRad != arcRotationRad ||
        oldDelegate.arcGlowStrength != arcGlowStrength ||
        oldDelegate.ringExitScale != ringExitScale ||
        oldDelegate.rippleScale != rippleScale ||
        oldDelegate.rippleOpacity != rippleOpacity;
  }
}

class _SplashShiningM extends StatelessWidget {
  const _SplashShiningM({
    required this.size,
    required this.sheenProgress,
  });

  final double size;
  final double sheenProgress;

  @override
  Widget build(BuildContext context) {
    final Widget letterM = SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _SplashLetterMPainter(),
      ),
    );

    if (sheenProgress <= 0.0 || sheenProgress >= 1.0) {
      return letterM;
    }

    // Diagonal light beam sweeping crisply left -> right across the 'M' strokes
    final pos = -0.35 + sheenProgress * 1.70;
    final s0 = (pos - 0.24).clamp(0.0, 1.0);
    final s1 = (pos - 0.07).clamp(0.0, 1.0);
    final s2 = pos.clamp(0.0, 1.0);
    final s3 = (pos + 0.07).clamp(0.0, 1.0);
    final s4 = (pos + 0.24).clamp(0.0, 1.0);

    return ShaderMask(
      blendMode: BlendMode.srcATop,
      shaderCallback: (bounds) => LinearGradient(
        begin: const Alignment(-1.0, -0.55),
        end: const Alignment(1.0, 0.55),
        stops: [s0, s1, s2, s3, s4],
        colors: [
          Colors.transparent,
          Colors.white.withValues(alpha: 0.45),
          Colors.white.withValues(alpha: 0.96),
          const Color(0xFFBAE6FD).withValues(alpha: 0.45),
          Colors.transparent,
        ],
      ).createShader(bounds),
      child: letterM,
    );
  }
}

class _SplashLetterMPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final mw = size.width * 0.40;
    final mh = size.height * 0.34;
    final mStroke = size.width * 0.092;

    final leftX = cx - mw / 2;
    final rightX = cx + mw / 2;
    final topY = cy - mh / 2;
    final botY = cy + mh / 2;
    final midY = cy + mh * 0.08;

    final path = Path()
      ..moveTo(leftX, botY)
      ..lineTo(leftX, topY)
      ..lineTo(cx, midY)
      ..lineTo(rightX, topY)
      ..lineTo(rightX, botY);

    // Subtle soft glow under the M
    final glowPaint = Paint()
      ..color = AppColors.calories.withValues(alpha: 0.26)
      ..style = PaintingStyle.stroke
      ..strokeWidth = mStroke * 1.35
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.0);
    canvas.drawPath(path, glowPaint);

    final mPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [AppColors.calories, AppColors.weight],
      ).createShader(Rect.fromLTRB(leftX, topY, rightX, botY))
      ..style = PaintingStyle.stroke
      ..strokeWidth = mStroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, mPaint);
  }

  @override
  bool shouldRepaint(covariant _SplashLetterMPainter oldDelegate) => false;
}
