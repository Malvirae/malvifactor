import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';

class MacroRingsCard extends StatefulWidget {
  const MacroRingsCard({
    super.key,
    required this.totals,
    required this.targets,
    required this.remaining,
    this.title = 'Nutrition du jour',
    this.fillHeight = false,
  });

  final MacroSummaryModel totals;
  final MacroSummaryModel targets;
  final MacroSummaryModel remaining;
  final String title;
  final bool fillHeight;

  @override
  State<MacroRingsCard> createState() => _MacroRingsCardState();
}

class _MacroRingsCardState extends State<MacroRingsCard> {
  bool _showRemaining = false;

  @override
  Widget build(BuildContext context) {
    final safeKcalTarget = widget.targets.kcal <= 0 ? 1.0 : widget.targets.kcal;
    final kcalProgress = (widget.totals.kcal / safeKcalTarget).clamp(0.0, 1.0);
    final targetKcalInt = widget.targets.kcal.round();
    final consumedKcalInt = widget.totals.kcal.round();
    final remainingKcalInt = targetKcalInt - consumedKcalInt;
    final isOverKcal = remainingKcalInt < 0 && targetKcalInt > 0;

    final centerValue = _showRemaining ? remainingKcalInt : consumedKcalInt;
    final centerLabel = _showRemaining
        ? (isOverKcal ? 'Au-dessus' : 'Restantes')
        : 'Consommées';

    return Container(
      decoration: AppTheme.gradientCardDecoration(
        accentColor: AppColors.calories,
      ),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.title,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _SideMetric(
                  value: remainingKcalInt.toDouble(),
                  label: isOverKcal ? 'Au-dessus' : 'Restant',
                  color: isOverKcal ? AppColors.error : AppColors.textPrimary,
                ),
              ),
              RepaintBoundary(
                child: SizedBox(
                  width: 164,
                  height: 148,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(end: kcalProgress),
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 450),
                    curve: Curves.easeOutCubic,
                    builder: (_, animatedProgress, child) => CustomPaint(
                      painter: _CalorieArcPainter(
                        progress: animatedProgress,
                        trackColor: AppColors.surfaceElevated,
                        progressColor:
                            isOverKcal ? AppColors.error : AppColors.calories,
                      ),
                      child: child,
                    ),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedNumberText(
                              value: centerValue.toDouble(),
                              duration: const Duration(milliseconds: 420),
                              formatter: (v) => '${v.round()}',
                              style: AppTheme.numericStyle(
                                fontSize: 32,
                                fontWeight: FontWeight.w800,
                                color: isOverKcal && _showRemaining
                                    ? AppColors.error
                                    : AppColors.textPrimary,
                              ),
                            ),
                            AnimatedSwitcher(
                              duration: MediaQuery.disableAnimationsOf(context)
                                  ? Duration.zero
                                  : const Duration(milliseconds: 200),
                              switchInCurve: Curves.easeOutCubic,
                              child: Text(
                                centerLabel,
                                key: ValueKey<String>(centerLabel),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: _SideMetric(
                  value: targetKcalInt.toDouble(),
                  label: 'Cible',
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _CompactMacroColumn(
                  label: 'Protéines',
                  consumed: widget.totals.proteinG,
                  target: widget.targets.proteinG,
                  remaining: widget.remaining.proteinG,
                  showRemaining: _showRemaining,
                  color: AppColors.protein,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _CompactMacroColumn(
                  label: 'Lipides',
                  consumed: widget.totals.fatG,
                  target: widget.targets.fatG,
                  remaining: widget.remaining.fatG,
                  showRemaining: _showRemaining,
                  color: AppColors.fat,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _CompactMacroColumn(
                  label: 'Glucides',
                  consumed: widget.totals.carbsG,
                  target: widget.targets.carbsG,
                  remaining: widget.remaining.carbsG,
                  showRemaining: _showRemaining,
                  color: AppColors.carbs,
                ),
              ),
            ],
          ),
          if (widget.fillHeight) const Spacer() else const SizedBox(height: 16),
          Center(
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _ModePill(
                    label: 'Consommé',
                    selected: !_showRemaining,
                    onTap: () => setState(() => _showRemaining = false),
                  ),
                  _ModePill(
                    label: 'Restant',
                    selected: _showRemaining,
                    onTap: () => setState(() => _showRemaining = true),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SideMetric extends StatelessWidget {
  const _SideMetric({
    required this.value,
    required this.label,
    required this.color,
  });

  final double value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedNumberText(
          value: value,
          duration: const Duration(milliseconds: 420),
          formatter: (v) => '${v.round()}',
          style: AppTheme.numericStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _CompactMacroColumn extends StatelessWidget {
  const _CompactMacroColumn({
    required this.label,
    required this.consumed,
    required this.target,
    required this.remaining,
    required this.showRemaining,
    required this.color,
  });

  final String label;
  final double consumed;
  final double target;
  final double remaining;
  final bool showRemaining;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final safeTarget = target <= 0 ? 1.0 : target;
    final ratio = (consumed / safeTarget).clamp(0.0, 1.0);
    final targetInt = target.round();
    final consumedInt = consumed.round();
    final remainingInt = targetInt - consumedInt;
    final isOver = remainingInt < 0 && targetInt > 0;
    final numericTarget =
        showRemaining ? remainingInt.toDouble() : consumedInt.toDouble();

    return Column(
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            color: AppColors.textSecondary,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 6),
        AnimatedMacroBar(
          value: ratio,
          minHeight: 5,
          duration: const Duration(milliseconds: 450),
          backgroundColor: AppColors.surfaceElevated,
          color: isOver ? AppColors.error : color,
        ),
        const SizedBox(height: 6),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: AnimatedNumberText(
            value: numericTarget,
            duration: const Duration(milliseconds: 400),
            formatter: (v) {
              final rounded = v.round();
              if (showRemaining) {
                return isOver ? '${rounded}g' : '${rounded}g rest.';
              }
              return '$rounded / ${targetInt}g';
            },
            style: AppTheme.numericStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: isOver && showRemaining
                  ? AppColors.error
                  : AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

class _ModePill extends StatelessWidget {
  const _ModePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? AppColors.textPrimary : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: selected ? AppColors.background : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _CalorieArcPainter extends CustomPainter {
  _CalorieArcPainter({
    required this.progress,
    required this.trackColor,
    required this.progressColor,
  });

  final double progress;
  final Color trackColor;
  final Color progressColor;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 10.0;
    const startAngle = 135.0 * math.pi / 180.0;
    const sweepTotal = 270.0 * math.pi / 180.0;

    final center = Offset(size.width / 2, size.height / 2 + 4);
    final radius = math.min(size.width, size.height) / 2 - strokeWidth;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    final progressPaint = Paint()
      ..color = progressColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, startAngle, sweepTotal, false, trackPaint);
    if (progress > 0) {
      final glowPaint = Paint()
        ..color = progressColor.withValues(alpha: 0.24)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth + 4.0
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.0);
      canvas.drawArc(
        rect,
        startAngle,
        sweepTotal * progress,
        false,
        glowPaint,
      );
      canvas.drawArc(
        rect,
        startAngle,
        sweepTotal * progress,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CalorieArcPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.progressColor != progressColor ||
        oldDelegate.trackColor != trackColor;
  }
}
