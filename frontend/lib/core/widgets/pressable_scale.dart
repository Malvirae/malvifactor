import 'package:flutter/material.dart';

import 'package:malvifactor/core/widgets/motion_widgets.dart';

export 'package:malvifactor/core/widgets/motion_widgets.dart'
    show
        AnimatedMacroBar,
        AnimatedNumberText,
        FadeSlideIn,
        PressableScale,
        ShimmerBox,
        SlidingSegmentedControl,
        computeEdgeToEdgeBottomPadding;

/// Backward-compatible alias delegating to [ShimmerBox].
class SkeletonPulseBox extends StatelessWidget {
  const SkeletonPulseBox({
    super.key,
    this.width,
    required this.height,
    this.borderRadius = 16,
  });

  final double? width;
  final double height;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    return ShimmerBox(
      width: width,
      height: height,
      borderRadius: borderRadius,
    );
  }
}

/// Backward-compatible alias delegating to [FadeSlideIn].
class SoftFadeIn extends StatelessWidget {
  const SoftFadeIn({
    super.key,
    required this.child,
    this.delayMs = 0,
  });

  final Widget child;
  final int delayMs;

  @override
  Widget build(BuildContext context) {
    return FadeSlideIn(
      delayMs: delayMs,
      child: child,
    );
  }
}
