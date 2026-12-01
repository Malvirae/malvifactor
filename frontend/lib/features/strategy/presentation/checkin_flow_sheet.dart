import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/profile/data/profile_repository.dart';
import 'package:malvifactor/features/strategy/data/strategy_repository.dart';

Future<bool?> openCheckinFlowSheet(
  BuildContext context, {
  required UserProfileModel profile,
  required CheckinPreviewModel preview,
  bool readOnlyRecap = false,
  WeeklyRecapModel? recapOverride,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => CheckinFlowSheet(
      profile: profile,
      preview: preview,
      readOnlyRecap: readOnlyRecap,
      recapOverride: recapOverride,
    ),
  );
}

enum _CheckinStage { recap, recalculating, reveal, accepted }

class CheckinFlowSheet extends ConsumerStatefulWidget {
  const CheckinFlowSheet({
    super.key,
    required this.profile,
    required this.preview,
    this.readOnlyRecap = false,
    this.recapOverride,
  });

  final UserProfileModel profile;
  final CheckinPreviewModel preview;
  final bool readOnlyRecap;
  final WeeklyRecapModel? recapOverride;

  @override
  ConsumerState<CheckinFlowSheet> createState() => _CheckinFlowSheetState();
}

class _CheckinFlowSheetState extends ConsumerState<CheckinFlowSheet>
    with SingleTickerProviderStateMixin {
  static const List<String> _recalcPhrases = [
    'Analyse de ta semaine…',
    'Ajustement de ta dépense (TDEE)…',
    'Calibrage de tes nouvelles macros…',
  ];

  late final AnimationController _orbitalController;
  _CheckinStage _stage = _CheckinStage.recap;
  int _phraseIndex = 0;
  bool _submitting = false;

  Timer? _phase1Timer;
  Timer? _phase2Timer;
  Timer? _finishRecalcTimer;
  Timer? _acceptedCloseTimer;

  WeeklyRecapModel? get _recap =>
      widget.recapOverride ?? widget.preview.weeklyRecap;

  @override
  void initState() {
    super.initState();
    _orbitalController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
  }

  @override
  void dispose() {
    _cancelTimers();
    _orbitalController.dispose();
    super.dispose();
  }

  void _cancelTimers() {
    _phase1Timer?.cancel();
    _phase2Timer?.cancel();
    _finishRecalcTimer?.cancel();
    _acceptedCloseTimer?.cancel();
  }

  void _startRecalculation() {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) {
      setState(() => _stage = _CheckinStage.reveal);
      return;
    }

    _cancelTimers();
    HapticFeedback.lightImpact();
    setState(() {
      _stage = _CheckinStage.recalculating;
      _phraseIndex = 0;
    });
    _orbitalController.forward(from: 0.0);

    _phase1Timer = Timer(const Duration(milliseconds: 530), () {
      if (!mounted) return;
      HapticFeedback.selectionClick();
      setState(() => _phraseIndex = 1);
    });

    _phase2Timer = Timer(const Duration(milliseconds: 1060), () {
      if (!mounted) return;
      setState(() => _phraseIndex = 2);
    });

    _finishRecalcTimer = Timer(const Duration(milliseconds: 1620), () {
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() => _stage = _CheckinStage.reveal);
    });
  }

  Future<void> _accept() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      await ref.read(strategyRepositoryProvider).acceptCheckin();
      if (!mounted) return;
      HapticFeedback.lightImpact();
      final disableAnimations = MediaQuery.disableAnimationsOf(context);
      if (disableAnimations) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() {
        _submitting = false;
        _stage = _CheckinStage.accepted;
      });
      _acceptedCloseTimer = Timer(const Duration(milliseconds: 760), () {
        if (mounted) {
          Navigator.of(context).pop(true);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erreur : $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final maxHeight = MediaQuery.of(context).size.height * 0.90;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewPaddingOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Center(
              child: Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: AnimatedSwitcher(
                duration: disableAnimations
                    ? Duration.zero
                    : const Duration(milliseconds: 300),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) {
                  return FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(
                      scale: Tween<double>(begin: 0.97, end: 1.0)
                          .animate(animation),
                      child: child,
                    ),
                  );
                },
                child: switch (_stage) {
                  _CheckinStage.recap => _buildStageOneRecap(),
                  _CheckinStage.recalculating => _buildStageTwoRecalculating(),
                  _CheckinStage.reveal => _buildStageThreeReveal(),
                  _CheckinStage.accepted => _buildAcceptedMicroView(),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStageOneRecap() {
    final p = widget.preview;
    final recap = _recap;
    final coach = recap?.coachNarrative;
    final isEarly = !widget.readOnlyRecap && p.isEarlyAvailable && !p.isDue;

    return SingleChildScrollView(
      key: const ValueKey<_CheckinStage>(_CheckinStage.recap),
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          widget.readOnlyRecap
                              ? 'Bilan de ta semaine'
                              : (isEarly
                                  ? 'Check-In Early'
                                  : 'Bilan de ta semaine'),
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                        if (isEarly) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.calories.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color:
                                    AppColors.calories.withValues(alpha: 0.45),
                              ),
                            ),
                            child: const Text(
                              'J-1',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: AppColors.calories,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    if (recap != null)
                      Text(
                        'Semaine du ${DateFormat('dd/MM').format(recap.periodStart)} au ${DateFormat('dd/MM').format(recap.periodEnd)}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Fermer',
                visualDensity: VisualDensity.compact,
                onPressed: () => Navigator.of(context).pop(false),
                icon: const Icon(
                  LucideIcons.x,
                  size: 18,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          if (coach != null) ...[
            const SizedBox(height: 14),
            FadeSlideIn(
              child: _CoachNarrativeCard(coach: coach),
            ),
          ],
          if (recap != null) ...[
            const SizedBox(height: 14),
            FadeSlideIn(
              delayMs: 80,
              child: _WeeklyRecapMetricsCard(recap: recap),
            ),
          ],
          const SizedBox(height: 18),
          if (widget.readOnlyRecap)
            PressableScale(
              onTap: () => Navigator.of(context).pop(false),
              borderRadius: BorderRadius.circular(14),
              child: Container(
                height: 50,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                child: const Text(
                  'Fermer',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            )
          else
            PressableScale(
              onTap: _startRecalculation,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                height: 52,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [AppColors.calories, Color(0xFF0EA5E9)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.calories.withValues(alpha: 0.28),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.auto_awesome,
                      size: 18,
                      color: AppColors.background,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Recalculer mon programme',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppColors.background,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStageTwoRecalculating() {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return Padding(
      key: const ValueKey<_CheckinStage>(_CheckinStage.recalculating),
      padding: const EdgeInsets.fromLTRB(24, 34, 24, 48),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 158,
            height: 158,
            child: AnimatedBuilder(
              animation: _orbitalController,
              builder: (_, __) => CustomPaint(
                painter: _MacroOrbitalPainter(
                  progress: _orbitalController.value,
                ),
                child: Center(
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                    child: const Icon(
                      Icons.auto_awesome,
                      size: 20,
                      color: AppColors.calories,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 28),
          SizedBox(
            height: 28,
            child: AnimatedSwitcher(
              duration: disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 240),
              switchInCurve: Curves.easeOutCubic,
              child: Text(
                _recalcPhrases[_phraseIndex.clamp(0, _recalcPhrases.length - 1)],
                key: ValueKey<int>(_phraseIndex),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Mise à jour adaptative en cours',
            style: TextStyle(
              fontSize: 12.5,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStageThreeReveal() {
    final p = widget.preview;
    final prof = widget.profile;
    final coach = _recap?.coachNarrative;

    final kcalDelta = (p.newCalorieTarget - prof.currentCalorieTarget).round();
    final proteinDelta = (p.newProteinG - prof.currentProteinG).round();
    final fatDelta = (p.newFatG - prof.currentFatG).round();
    final carbsDelta = (p.newCarbsG - prof.currentCarbsG).round();
    final tdeeExplanation = coach?.tdeeExplanation.isNotEmpty == true
        ? coach!.tdeeExplanation
        : 'Ton TDEE estimé passe de ${p.previousTdeeKcal.round()} à ${p.calculatedTdeeKcal.round()} kcal.';

    return SingleChildScrollView(
      key: const ValueKey<_CheckinStage>(_CheckinStage.reveal),
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Ton nouveau programme',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Objectifs calibrés pour la semaine à venir',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Fermer',
                visualDensity: VisualDensity.compact,
                onPressed: () => Navigator.of(context).pop(false),
                icon: const Icon(
                  LucideIcons.x,
                  size: 18,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Hero Calorie Target Card
          FadeSlideIn(
            child: Container(
              decoration: AppTheme.gradientCardDecoration(
                accentColor: AppColors.calories,
                borderRadius: 20,
              ),
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'CIBLE CALORIQUE',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                            color: AppColors.calories,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            AnimatedNumberText(
                              begin: prof.currentCalorieTarget,
                              value: p.newCalorieTarget,
                              duration: const Duration(milliseconds: 620),
                              formatter: (v) => '${v.round()}',
                              style: AppTheme.numericStyle(
                                fontSize: 34,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              'kcal / j',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  _PopDeltaBadge(
                    delta: kcalDelta,
                    unit: 'kcal',
                    accentColor: AppColors.calories,
                    delayMs: 140,
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 3 Macro Target Cards (P / L / G)
          FadeSlideIn(
            delayMs: 70,
            child: Row(
              children: [
                Expanded(
                  child: _MacroRevealTile(
                    label: 'Protéines',
                    oldValue: prof.currentProteinG,
                    newValue: p.newProteinG,
                    delta: proteinDelta,
                    color: AppColors.protein,
                    badgeDelayMs: 200,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _MacroRevealTile(
                    label: 'Lipides',
                    oldValue: prof.currentFatG,
                    newValue: p.newFatG,
                    delta: fatDelta,
                    color: AppColors.fat,
                    badgeDelayMs: 240,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _MacroRevealTile(
                    label: 'Glucides',
                    oldValue: prof.currentCarbsG,
                    newValue: p.newCarbsG,
                    delta: carbsDelta,
                    color: AppColors.carbs,
                    badgeDelayMs: 280,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // Coach TDEE explanation
          FadeSlideIn(
            delayMs: 130,
            child: Container(
              decoration: AppTheme.matteCardDecoration(borderRadius: 16),
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        LucideIcons.flame,
                        size: 15,
                        color: AppColors.expenditure,
                      ),
                      const SizedBox(width: 7),
                      const Expanded(
                        child: Text(
                          'Pourquoi cet ajustement ?',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      Text(
                        '${p.previousTdeeKcal.round()} → ${p.calculatedTdeeKcal.round()} kcal',
                        style: AppTheme.numericStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.expenditure,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    tdeeExplanation,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 18),

          PressableScale(
            onTap: (_submitting || !p.canCheckin) ? null : _accept,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: (_submitting || !p.canCheckin)
                    ? AppColors.surfaceElevated
                    : AppColors.carbs,
                borderRadius: BorderRadius.circular(14),
                boxShadow: (!_submitting && p.canCheckin)
                    ? [
                        BoxShadow(
                          color: AppColors.carbs.withValues(alpha: 0.28),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ]
                    : null,
              ),
              child: _submitting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.background,
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          LucideIcons.check,
                          size: 18,
                          color: p.canCheckin
                              ? AppColors.background
                              : AppColors.textMuted,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Accepter mon nouveau programme',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: p.canCheckin
                                ? AppColors.background
                                : AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAcceptedMicroView() {
    return Padding(
      key: const ValueKey<_CheckinStage>(_CheckinStage.accepted),
      padding: const EdgeInsets.fromLTRB(24, 42, 24, 54),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0.5, end: 1.0),
            duration: const Duration(milliseconds: 380),
            curve: Curves.easeOutBack,
            builder: (_, scale, child) => Transform.scale(
              scale: scale,
              child: child,
            ),
            child: Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: AppColors.carbs.withValues(alpha: 0.16),
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.carbs, width: 2),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.carbs.withValues(alpha: 0.30),
                    blurRadius: 20,
                  ),
                ],
              ),
              child: const Icon(
                Icons.check_rounded,
                size: 38,
                color: AppColors.carbs,
              ),
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'Programme mis à jour !',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Bonne semaine à toi !',
            style: TextStyle(
              fontSize: 13,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _CoachNarrativeCard extends StatelessWidget {
  const _CoachNarrativeCard({required this.coach});

  final CoachNarrativeModel coach;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: AppTheme.gradientCardDecoration(
        accentColor: AppColors.calories,
        borderRadius: 18,
      ),
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: AppColors.calories.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.calories.withValues(alpha: 0.40),
                  ),
                ),
                child: const Icon(
                  Icons.auto_awesome,
                  size: 16,
                  color: AppColors.calories,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  coach.headline,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                    height: 1.2,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            coach.summary,
            style: const TextStyle(
              fontSize: 13,
              color: AppColors.textSecondary,
              height: 1.45,
            ),
          ),
          if (coach.highlights.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (var i = 0; i < coach.highlights.length; i++)
                  FadeSlideIn(
                    delayMs: 40 + i * 40,
                    offsetY: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            coach.highlights[i].emoji,
                            style: const TextStyle(fontSize: 12.5),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              coach.highlights[i].text,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _WeeklyRecapMetricsCard extends StatelessWidget {
  const _WeeklyRecapMetricsCard({required this.recap});

  final WeeklyRecapModel recap;

  String _fmtFrenchDecimal(
    double value, {
    int decimals = 1,
    bool signed = false,
  }) {
    final prefix = signed && value > 0 ? '+' : '';
    return '$prefix${value.toStringAsFixed(decimals).replaceAll('.', ',')}';
  }

  String _fmtSignedInt(double value, String unit) {
    final rounded = value.round();
    if (rounded == 0) return 'Dans la cible';
    final sign = rounded > 0 ? '+' : '';
    return '$sign$rounded $unit vs cible';
  }

  @override
  Widget build(BuildContext context) {
    const green = AppColors.carbs;
    const orange = AppColors.protein;

    final days = recap.dailyStatus;
    final firstLetter = days.isNotEmpty ? days.first.dayLetter : 'L';
    final lastLetter = days.isNotEmpty ? days.last.dayLetter : 'D';
    final loggedLabel =
        '${recap.loggedDays}/7 ${recap.loggedDays > 1 ? 'jours loggés' : 'jour loggé'} · ${recap.daysOnTarget} dans la cible';

    // 1. Calories KPI
    final calValue = recap.avgKcal != null
        ? '${recap.avgKcal!.round()} kcal'
        : '—';
    String calSub = 'Aucun jour loggé';
    Color calSubColor = AppColors.textMuted;
    if (recap.avgKcal != null &&
        recap.targetKcal != null &&
        recap.targetKcal! > 0) {
      final delta = recap.avgKcal! - recap.targetKcal!;
      calSub = _fmtSignedInt(delta, 'kcal');
      calSubColor = delta.abs() <= recap.targetKcal! * 0.10 ? green : orange;
    } else if (recap.avgKcal != null) {
      calSub = 'Moy. sur ${recap.loggedDays} j';
    }

    // 2. Protein KPI
    final protValue = recap.avgProteinG != null
        ? '${recap.avgProteinG!.round()} g'
        : '—';
    String protSub = 'Aucun jour loggé';
    Color protSubColor = AppColors.textMuted;
    if (recap.avgProteinG != null &&
        recap.targetProteinG != null &&
        recap.targetProteinG! > 0) {
      final delta = recap.avgProteinG! - recap.targetProteinG!;
      protSub = _fmtSignedInt(delta, 'g');
      protSubColor = delta >= -5 ? green : orange;
    } else if (recap.avgProteinG != null) {
      protSub = 'Moy. sur ${recap.loggedDays} j';
    }

    // 3. Trend Weight KPI
    final weightValue = recap.trendWeightEndKg != null
        ? '${_fmtFrenchDecimal(recap.trendWeightEndKg!, decimals: 1)} kg'
        : '—';
    String weightSub = 'Pesées insuffisantes';
    Color weightSubColor = AppColors.textMuted;
    if (recap.trendWeightDeltaKg != null) {
      final d = recap.trendWeightDeltaKg!;
      final arrow = d < -0.02
          ? '↘'
          : d > 0.02
              ? '↗'
              : '→';
      weightSub = '$arrow ${_fmtFrenchDecimal(d, decimals: 2, signed: true)} kg';
      weightSubColor = AppColors.textSecondary;
    } else if (recap.trendWeightEndKg != null) {
      weightSub = 'Première pesée';
    }

    // 4. TDEE KPI
    final tdeeValue = recap.tdeeEndKcal != null
        ? '${recap.tdeeEndKcal!.round()} kcal'
        : '—';
    String tdeeSub = 'En calibration';
    Color tdeeSubColor = AppColors.textMuted;
    if (recap.tdeeDeltaKcal != null) {
      final d = recap.tdeeDeltaKcal!.round();
      if (d == 0) {
        tdeeSub = '→ Stable (0 kcal)';
        tdeeSubColor = AppColors.textSecondary;
      } else {
        final sign = d > 0 ? '+' : '';
        tdeeSub = '${d > 0 ? '↗' : '↘'} $sign$d kcal';
        tdeeSubColor = d > 0 ? green : orange;
      }
    }

    return Container(
      decoration: AppTheme.matteCardDecoration(borderRadius: 18),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                LucideIcons.barChart3,
                size: 15,
                color: AppColors.calories,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  'Détail de la semaine ($firstLetter → $lastLetter)',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Text(
                '${DateFormat('dd/MM').format(recap.periodStart)} – ${DateFormat('dd/MM').format(recap.periodEnd)}',
                style: AppTheme.numericStyle(
                  fontSize: 11,
                  color: AppColors.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // 7 animated day adherence pills
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (var i = 0; i < days.length; i++)
                Expanded(
                  child: FadeSlideIn(
                    delayMs: i * 35,
                    offsetY: 6,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2.5),
                      child: _DayAdherencePill(day: days[i]),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            loggedLabel,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          // Compact 2x2 KPI Grid
          Row(
            children: [
              Expanded(
                child: _RecapKpiTile(
                  label: 'Calories moy.',
                  value: calValue,
                  valueColor: AppColors.textPrimary,
                  subtitle: calSub,
                  subtitleColor: calSubColor,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _RecapKpiTile(
                  label: 'Protéines moy.',
                  value: protValue,
                  valueColor: orange,
                  subtitle: protSub,
                  subtitleColor: protSubColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _RecapKpiTile(
                  label: 'Poids tendance',
                  value: weightValue,
                  valueColor: AppColors.textPrimary,
                  subtitle: weightSub,
                  subtitleColor: weightSubColor,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _RecapKpiTile(
                  label: 'Dépense (TDEE)',
                  value: tdeeValue,
                  valueColor: AppColors.calories,
                  subtitle: tdeeSub,
                  subtitleColor: tdeeSubColor,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DayAdherencePill extends StatelessWidget {
  const _DayAdherencePill({required this.day});

  final WeeklyRecapDayModel day;

  @override
  Widget build(BuildContext context) {
    final Color bgColor;
    final Color borderColor;
    final Color textColor;
    switch (day.status) {
      case 'on_target':
        bgColor = AppColors.carbs.withValues(alpha: 0.20);
        borderColor = AppColors.carbs;
        textColor = AppColors.carbs;
      case 'over':
      case 'under':
        bgColor = AppColors.protein.withValues(alpha: 0.20);
        borderColor = AppColors.protein;
        textColor = AppColors.protein;
      default:
        bgColor = AppColors.surfaceElevated;
        borderColor = Colors.white.withValues(alpha: 0.08);
        textColor = AppColors.textMuted;
    }
    return Container(
      height: 32,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor, width: 1.3),
      ),
      child: Text(
        day.dayLetter,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: textColor,
        ),
      ),
    );
  }
}

class _RecapKpiTile extends StatelessWidget {
  const _RecapKpiTile({
    required this.label,
    required this.value,
    required this.valueColor,
    required this.subtitle,
    required this.subtitleColor,
  });

  final String label;
  final String value;
  final Color valueColor;
  final String subtitle;
  final Color subtitleColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: AppTheme.numericStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: valueColor,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.numericStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: subtitleColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _MacroRevealTile extends StatelessWidget {
  const _MacroRevealTile({
    required this.label,
    required this.oldValue,
    required this.newValue,
    required this.delta,
    required this.color,
    required this.badgeDelayMs,
  });

  final String label;
  final double oldValue;
  final double newValue;
  final int delta;
  final Color color;
  final int badgeDelayMs;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Column(
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: AnimatedNumberText(
              begin: oldValue,
              value: newValue,
              duration: const Duration(milliseconds: 620),
              formatter: (v) => '${v.round()} g',
              style: AppTheme.numericStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: 6),
          _PopDeltaBadge(
            delta: delta,
            unit: 'g',
            accentColor: color,
            delayMs: badgeDelayMs,
            compact: true,
          ),
        ],
      ),
    );
  }
}

class _PopDeltaBadge extends StatefulWidget {
  const _PopDeltaBadge({
    required this.delta,
    required this.unit,
    required this.accentColor,
    this.delayMs = 0,
    this.compact = false,
  });

  final int delta;
  final String unit;
  final Color accentColor;
  final int delayMs;
  final bool compact;

  @override
  State<_PopDeltaBadge> createState() => _PopDeltaBadgeState();
}

class _PopDeltaBadgeState extends State<_PopDeltaBadge> {
  bool _visible = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.delayMs <= 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _visible = true);
      });
    } else {
      _timer = Timer(Duration(milliseconds: widget.delayMs), () {
        if (mounted) setState(() => _visible = true);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final label = widget.delta == 0
        ? (widget.compact ? '0 ${widget.unit}' : 'Inchangé')
        : '${widget.delta > 0 ? '+' : ''}${widget.delta} ${widget.unit}';
    final color = widget.delta == 0
        ? AppColors.textSecondary
        : (widget.delta > 0 ? AppColors.carbs : AppColors.protein);

    final badge = Container(
      padding: EdgeInsets.symmetric(
        horizontal: widget.compact ? 7 : 10,
        vertical: widget.compact ? 3 : 5,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.40)),
      ),
      child: Text(
        label,
        style: AppTheme.numericStyle(
          fontSize: widget.compact ? 10.5 : 12,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );

    if (disableAnim) return badge;
    return AnimatedScale(
      scale: _visible ? 1.0 : 0.65,
      duration: const Duration(milliseconds: 360),
      curve: Curves.easeOutBack,
      child: AnimatedOpacity(
        opacity: _visible ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 220),
        child: badge,
      ),
    );
  }
}

/// 4 concentric orbital arcs in the 4 global macro colors (`#38BDF8`, `#FB923C`,
/// `#FACC15`, `#4ADE80`) that smoothly spin and calibrate with a subtle glow.
class _MacroOrbitalPainter extends CustomPainter {
  const _MacroOrbitalPainter({required this.progress});

  final double progress;

  static const List<Color> _colors = [
    AppColors.calories, // #38BDF8
    AppColors.protein, // #FB923C
    AppColors.fat, // #FACC15
    AppColors.carbs, // #4ADE80
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = math.min(size.width, size.height) / 2 - 8;
    final t = Curves.easeInOutCubic.transform(progress.clamp(0.0, 1.0));

    for (var i = 0; i < _colors.length; i++) {
      final color = _colors[i];
      final radius = maxRadius - i * 13.0;
      if (radius <= 18) continue;

      final rect = Rect.fromCircle(center: center, radius: radius);

      // Subtle dark track
      final trackPaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.05)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5;
      canvas.drawCircle(center, radius, trackPaint);

      // Rotating + converging arc
      final direction = i.isEven ? 1.0 : -1.0;
      final speed = 1.6 + i * 0.35;
      final startAngle =
          -math.pi / 2 + (i * math.pi / 2) + direction * t * math.pi * 2 * speed;
      final sweepAngle = (0.48 + 0.38 * math.sin(t * math.pi)) * math.pi;

      final glowPaint = Paint()
        ..color = color.withValues(alpha: 0.30)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8.5
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.0);
      canvas.drawArc(rect, startAngle, sweepAngle, false, glowPaint);

      final arcPaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(rect, startAngle, sweepAngle, false, arcPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _MacroOrbitalPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
