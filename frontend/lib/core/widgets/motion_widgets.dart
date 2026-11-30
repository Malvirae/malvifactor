import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:malvifactor/core/theme/app_theme.dart';

/// Smoothly rolling numeric text with guaranteed `FontFeature.tabularFigures()`
/// for rock-solid horizontal stability across calories, macros, weight, and TDEE.
///
/// Automatically respects [MediaQuery.disableAnimationsOf].
class AnimatedNumberText extends StatelessWidget {
  const AnimatedNumberText({
    super.key,
    required this.value,
    required this.formatter,
    this.begin,
    this.style,
    this.duration = const Duration(milliseconds: 420),
    this.curve = Curves.easeOutCubic,
    this.textAlign,
    this.maxLines = 1,
    this.overflow,
  });

  final double value;
  final double? begin;
  final String Function(double animatedValue) formatter;
  final TextStyle? style;
  final Duration duration;
  final Curve curve;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  TextStyle _withTabular(TextStyle? base) {
    final resolved = base ?? AppTheme.numericStyle();
    final existing = resolved.fontFeatures;
    if (existing != null &&
        existing.any((f) => f.feature == 'tnum' && f.value == 1)) {
      return resolved;
    }
    return resolved.copyWith(
      fontFeatures: [
        ...?existing,
        const FontFeature.tabularFigures(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final effectiveStyle = _withTabular(style);
    if (disableAnimations) {
      return Text(
        formatter(value),
        style: effectiveStyle,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
      );
    }

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: begin ?? value, end: value),
      duration: duration,
      curve: curve,
      builder: (_, animatedValue, __) => Text(
        formatter(animatedValue),
        style: effectiveStyle,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
      ),
    );
  }
}

/// Tactile press wrapper with subtle 0.97 scale over 100ms + optional light haptic.
/// Automatically respects [MediaQuery.disableAnimationsOf].
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.onTap,
    this.scale = 0.97,
    this.haptic = true,
    this.borderRadius,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double scale;
  final bool haptic;
  final BorderRadius? borderRadius;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value || !mounted) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final disabled = widget.onTap == null;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    Widget content = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: disabled ? null : (_) => _setPressed(true),
      onTapUp: disabled ? null : (_) => _setPressed(false),
      onTapCancel: disabled ? null : () => _setPressed(false),
      onTap: disabled
          ? null
          : () {
              if (widget.haptic) {
                HapticFeedback.lightImpact();
              }
              widget.onTap?.call();
            },
      child: AnimatedScale(
        scale: (!disableAnimations && _pressed) ? widget.scale : 1.0,
        duration: disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 100),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );

    if (widget.borderRadius != null) {
      content = ClipRRect(
        borderRadius: widget.borderRadius!,
        child: content,
      );
    }
    return content;
  }
}

/// Gentle entrance animation (`opacity 0 -> 1` + `12 px -> 0` vertical slide over 280 ms)
/// with capped stagger delay so cascades remain snappy and crisp.
/// Automatically respects [MediaQuery.disableAnimationsOf].
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({
    super.key,
    required this.child,
    this.delayMs = 0,
    this.offsetY = 12.0,
    this.duration = const Duration(milliseconds: 280),
  });

  final Widget child;
  final int delayMs;
  final double offsetY;
  final Duration duration;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _curved;
  Timer? _delayTimer;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
    );
    _curved = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1.0;
      return;
    }
    final clampedDelay = widget.delayMs.clamp(0, 240);
    if (clampedDelay <= 0) {
      _controller.forward();
    } else {
      _delayTimer = Timer(Duration(milliseconds: clampedDelay), () {
        if (mounted) {
          _controller.forward();
        }
      });
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _curved,
      child: widget.child,
      builder: (_, child) {
        final t = _curved.value;
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, widget.offsetY * (1.0 - t)),
            child: child,
          ),
        );
      },
    );
  }
}

/// Subtle dark-theme animated shimmer placeholder replacing raw loading spinners.
/// Automatically falls back to a static surface box when animations are disabled.
class ShimmerBox extends StatefulWidget {
  const ShimmerBox({
    super.key,
    this.width,
    required this.height,
    this.borderRadius = 16,
  });

  final double? width;
  final double height;
  final double borderRadius;

  @override
  State<ShimmerBox> createState() => _ShimmerBoxState();
}

class _ShimmerBoxState extends State<ShimmerBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1350),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (disableAnim) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final border = Border.all(
      color: Colors.white.withValues(alpha: 0.05),
      width: 1,
    );

    if (disableAnimations) {
      return Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(widget.borderRadius),
          border: border,
        ),
      );
    }

    return AnimatedBuilder(
      animation: _controller,
      builder: (_, __) {
        final slide = -1.2 + 2.4 * _controller.value;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            border: border,
            gradient: LinearGradient(
              begin: Alignment(slide - 0.7, -0.2),
              end: Alignment(slide + 0.7, 0.2),
              colors: const [
                AppColors.surface,
                Color(0xFF1F232C),
                Color(0xFF262B36),
                Color(0xFF1F232C),
                AppColors.surface,
              ],
              stops: const [0.0, 0.35, 0.5, 0.65, 1.0],
            ),
          ),
        );
      },
    );
  }
}

/// Smoothly animated linear progress bar (450 ms, `Curves.easeOutCubic`)
/// respecting reduced motion settings.
class AnimatedMacroBar extends StatelessWidget {
  const AnimatedMacroBar({
    super.key,
    required this.value,
    required this.color,
    this.minHeight = 5,
    this.backgroundColor = AppColors.surfaceElevated,
    this.duration = const Duration(milliseconds: 450),
  });

  final double value;
  final Color color;
  final double minHeight;
  final Color backgroundColor;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final clamped = value.isFinite ? value.clamp(0.0, 1.0) : 0.0;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: clamped),
        duration: disableAnimations ? Duration.zero : duration,
        curve: Curves.easeOutCubic,
        builder: (_, animatedValue, __) => LinearProgressIndicator(
          value: animatedValue,
          minHeight: minHeight,
          backgroundColor: backgroundColor,
          valueColor: AlwaysStoppedAnimation<Color>(color),
        ),
      ),
    );
  }
}
