import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/ai/data/ai_repository.dart';
import 'package:malvifactor/features/ai/presentation/diagnostic_30d_sheet.dart';
import 'package:malvifactor/features/analytics/providers/analytics_provider.dart';
import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/dashboard/providers/dashboard_provider.dart';
import 'package:malvifactor/features/food_logger/presentation/meal_ai_estimate_sheet.dart';
import 'package:malvifactor/features/journal/providers/journal_providers.dart';
import 'package:malvifactor/features/profile/data/profile_repository.dart';
import 'package:malvifactor/features/profile/presentation/profile_screen.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';
import 'package:malvifactor/features/strategy/data/strategy_repository.dart';
import 'package:malvifactor/features/strategy/presentation/checkin_flow_sheet.dart';
import 'package:malvifactor/shared/widgets/main_shell.dart';

class StrategyData {
  const StrategyData({
    required this.profile,
    required this.preview,
    required this.history,
  });

  final UserProfileModel profile;
  final CheckinPreviewModel preview;
  final List<WeeklyCheckinModel> history;
}

final strategyProvider = FutureProvider<StrategyData>((ref) async {
  final profileRepo = ref.watch(profileRepositoryProvider);
  final strategyRepo = ref.watch(strategyRepositoryProvider);

  final results = await Future.wait<dynamic>([
    profileRepo.fetchProfile(),
    strategyRepo.fetchPreview(),
    strategyRepo.listCheckins(),
  ]);

  return StrategyData(
    profile: results[0] as UserProfileModel,
    preview: results[1] as CheckinPreviewModel,
    history: results[2] as List<WeeklyCheckinModel>,
  );
});

/// True ONLY when the official check-in day is reached or overdue (never on Early eve).
final strategyCheckinBadgeProvider = Provider<bool>((ref) {
  final strategyAsync = ref.watch(strategyProvider);
  return strategyAsync.maybeWhen(
    data: (data) => data.preview.isDue,
    orElse: () => false,
  );
});

class StrategyScreen extends ConsumerWidget {
  const StrategyScreen({super.key});

  int _daysUntilCheckin(UserProfileModel profile, CheckinPreviewModel preview) {
    if (preview.isDue) return 0;
    if (preview.isEarlyAvailable) return 1;
    final todayWeekday = DateTime.now().weekday - 1; // 0=Mon..6=Sun
    var diff = (profile.checkinDay - todayWeekday) % 7;
    if (diff == 0) diff = 7;
    return diff;
  }

  String _weekdayName(int weekdayIndex) {
    const names = [
      'lundi',
      'mardi',
      'mercredi',
      'jeudi',
      'vendredi',
      'samedi',
      'dimanche',
    ];
    return names[weekdayIndex % 7];
  }

  String _goalLabel(String goalType) {
    switch (goalType) {
      case 'lose':
        return 'Perte de poids';
      case 'gain':
        return 'Prise de masse';
      default:
        return 'Maintien';
    }
  }

  Future<void> _openCheckinReview(
    BuildContext context,
    WidgetRef ref,
    StrategyData data,
  ) async {
    final accepted = await openCheckinFlowSheet(
      context,
      profile: data.profile,
      preview: data.preview,
      readOnlyRecap: false,
    );
    if (accepted == true) {
      ref.invalidate(strategyProvider);
      ref.invalidate(profileProvider);
      ref.invalidate(dashboardProvider);
      ref.invalidate(journalDayByDateProvider);
      ref.invalidate(fullMetricContextProvider);
    }
  }

  Future<void> _openWeeklyRecapReplay(
    BuildContext context,
    WidgetRef ref,
    StrategyData data,
  ) async {
    WeeklyRecapModel? recap = data.preview.weeklyRecap;
    try {
      recap = await ref.read(strategyRepositoryProvider).fetchWeeklyRecap();
    } catch (_) {
      // Fall back smoothly to preview.weeklyRecap if offline or older backend.
    }
    if (!context.mounted) return;
    if (recap == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bilan hebdomadaire indisponible pour le moment.'),
        ),
      );
      return;
    }
    await openCheckinFlowSheet(
      context,
      profile: data.profile,
      preview: data.preview,
      readOnlyRecap: true,
      recapOverride: recap,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strategyAsync = ref.watch(strategyProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'STRATÉGIE',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.5,
          ),
        ),
      ),
      body: RefreshIndicator(
        color: AppColors.calories,
        backgroundColor: AppColors.surface,
        onRefresh: () async {
          ref.invalidate(latestDiagnostic30dProvider);
          ref.invalidate(strategyProvider);
          await ref.read(strategyProvider.future);
        },
        child: strategyAsync.when(
          skipLoadingOnRefresh: true,
          skipLoadingOnReload: true,
          loading: () => ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: const [
              Center(
                child: ShimmerBox(
                  width: 174,
                  height: 174,
                  borderRadius: 999,
                ),
              ),
              SizedBox(height: 18),
              Center(
                child: ShimmerBox(width: 180, height: 42, borderRadius: 14),
              ),
              SizedBox(height: 24),
              ShimmerBox(height: 220, borderRadius: 18),
              SizedBox(height: 14),
              ShimmerBox(height: 86, borderRadius: 18),
              SizedBox(height: 14),
              ShimmerBox(height: 76, borderRadius: 18),
            ],
          ),
          error: (e, _) => ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Container(
                decoration: AppTheme.matteCardDecoration(),
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    const Icon(
                      LucideIcons.cloudOff,
                      color: AppColors.error,
                      size: 34,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Erreur : $e',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 14),
                    ElevatedButton(
                      onPressed: () => ref.invalidate(strategyProvider),
                      child: const Text('Réessayer'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          data: (data) {
            final isDue = data.preview.isDue;
            final isEarly = !isDue && data.preview.isEarlyAvailable;
            final canCheckin = data.preview.canCheckin;
            final daysLeft = _daysUntilCheckin(data.profile, data.preview);
            final ringProgress = ((7 - daysLeft) / 7.0).clamp(0.1, 1.0);
            const dayLetters = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];

            return ListView(
              padding: const EdgeInsets.fromLTRB(
                16,
                8,
                16,
                kMainShellDomeListBottomPadding,
              ),
              children: [
                FadeSlideIn(
                  child: Container(
                    decoration: AppTheme.gradientCardDecoration(
                      accentColor: isDue
                          ? AppColors.calories
                          : (isEarly ? AppColors.weight : AppColors.calories),
                      borderRadius: 20,
                    ),
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 18),
                    child: Column(
                      children: [
                        SizedBox(
                          width: 168,
                          height: 168,
                          child: TweenAnimationBuilder<double>(
                            tween: Tween<double>(end: ringProgress),
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 520),
                            curve: Curves.easeOutCubic,
                            builder: (_, animatedProgress, child) =>
                                CustomPaint(
                              painter: _CountdownRingPainter(
                                progress: animatedProgress,
                                color: isDue
                                    ? AppColors.calories
                                    : AppColors.textPrimary,
                              ),
                              child: child,
                            ),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    isDue
                                        ? 'CHECK-IN'
                                        : isEarly
                                            ? 'J-1'
                                            : '$daysLeft ${daysLeft > 1 ? 'JOURS' : 'JOUR'}',
                                    style: AppTheme.numericStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w800,
                                      color: isDue
                                          ? AppColors.calories
                                          : AppColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    isDue
                                        ? 'disponible'
                                        : isEarly
                                            ? 'Demain'
                                            : 'avant le check-in',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        PressableScale(
                          onTap: canCheckin
                              ? () => _openCheckinReview(context, ref, data)
                              : null,
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: isDue
                                  ? AppColors.calories
                                  : (isEarly
                                      ? AppColors.calories
                                          .withValues(alpha: 0.14)
                                      : AppColors.surfaceElevated),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: isDue
                                    ? AppColors.calories
                                    : (isEarly
                                        ? AppColors.calories
                                            .withValues(alpha: 0.55)
                                        : Colors.white
                                            .withValues(alpha: 0.08)),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  isEarly
                                      ? LucideIcons.zap
                                      : LucideIcons.calendarCheck,
                                  size: 18,
                                  color: isDue
                                      ? AppColors.background
                                      : (isEarly
                                          ? AppColors.calories
                                          : AppColors.textMuted),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  isEarly ? 'Check-In Early' : 'Check-In',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                    color: isDue
                                        ? AppColors.background
                                        : (isEarly
                                            ? AppColors.textPrimary
                                            : AppColors.textMuted),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (isEarly)
                          Text(
                            'Bilan officiel demain (${_weekdayName(data.profile.checkinDay)}) · disponible en avance',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          )
                        else if (!isDue)
                          Text(
                            'Disponible ${_weekdayName((data.profile.checkinDay - 1) % 7)} (Early) ou ${_weekdayName(data.profile.checkinDay)}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        const SizedBox(height: 10),
                        TextButton.icon(
                          onPressed: () =>
                              _openWeeklyRecapReplay(context, ref, data),
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.textSecondary,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 6,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                          icon: const Icon(
                            LucideIcons.barChart3,
                            size: 14,
                            color: AppColors.calories,
                          ),
                          label: const Text(
                            'Revoir le bilan de la semaine',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const FadeSlideIn(
                  delayMs: 30,
                  child: _Diagnostic30dCard(),
                ),
                const SizedBox(height: 22),
                const Text(
                  'En cours',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                FadeSlideIn(
                  delayMs: 45,
                  child: Container(
                    decoration: AppTheme.matteCardDecoration(),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Programme Coaché',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'TDEE estimé : ${data.profile.currentTdeeKcal.round()} kcal · ${_goalLabel(data.profile.goalType)}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: List.generate(7, (idx) {
                            return Expanded(
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 2.5),
                                child: Column(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 4,
                                      ),
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: AppColors.calories,
                                          width: 1.2,
                                        ),
                                      ),
                                      child: Text(
                                        '${data.profile.currentCalorieTarget.round()}',
                                        style: AppTheme.numericStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    _MacroBlock(
                                      text:
                                          '${data.profile.currentProteinG.round()} P',
                                      color: AppColors.protein,
                                    ),
                                    const SizedBox(height: 4),
                                    _MacroBlock(
                                      text:
                                          '${data.profile.currentFatG.round()} L',
                                      color: AppColors.fat,
                                    ),
                                    const SizedBox(height: 4),
                                    _MacroBlock(
                                      text:
                                          '${data.profile.currentCarbsG.round()} G',
                                      color: AppColors.carbs,
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      dayLetters[idx],
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }),
                        ),
                        const SizedBox(height: 14),
                        OutlinedButton.icon(
                          onPressed: () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const ProfileScreen(
                                  mode: ProfileEditMode.program,
                                ),
                              ),
                            );
                            ref.invalidate(strategyProvider);
                          },
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(42),
                            side: BorderSide(
                              color: Colors.white.withValues(alpha: 0.10),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          icon: const Icon(LucideIcons.pencil, size: 15),
                          label: const Text('Modifier le programme'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                FadeSlideIn(
                  delayMs: 85,
                  child: Container(
                    decoration: AppTheme.matteCardDecoration(),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Objectif actuel',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${_goalLabel(data.profile.goalType)} · ${data.profile.targetRateKgPerWeek >= 0 ? '+' : ''}${data.profile.targetRateKgPerWeek.toStringAsFixed(2).replaceAll('.', ',')} kg / semaine',
                          style: AppTheme.numericStyle(
                            fontSize: 14,
                            color: AppColors.calories,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                FadeSlideIn(
                  delayMs: 100,
                  child: WeightTrendAlgorithmCard(profile: data.profile),
                ),
                const SizedBox(height: 22),
                const Text(
                  'Historique des check-ins',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                if (data.history.isEmpty)
                  FadeSlideIn(
                    delayMs: 120,
                    child: Container(
                      decoration: AppTheme.matteCardDecoration(),
                      padding: const EdgeInsets.all(18),
                      child: const Text(
                        'Aucun check-in validé pour le moment.',
                        style: TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  )
                else
                  for (var i = 0; i < data.history.length; i++)
                    FadeSlideIn(
                      delayMs: 110 + math.min(i, 3) * 35,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Container(
                          decoration: AppTheme.matteCardDecoration(),
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    DateFormat('dd MMM yyyy', 'fr_FR')
                                        .format(data.history[i].checkinDate),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'TDEE ${data.history[i].calculatedTdeeKcal.round()} kcal · ${data.history[i].daysLoggedCount} j loggés',
                                    style: AppTheme.numericStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                '${data.history[i].newCalorieTarget.round()} kcal',
                                style: AppTheme.numericStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.calories,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _MacroBlock extends StatelessWidget {
  const _MacroBlock({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 8),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(6),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          style: AppTheme.numericStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            color: AppColors.background,
          ),
        ),
      ),
    );
  }
}

class _CountdownRingPainter extends CustomPainter {
  _CountdownRingPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 8.0;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - stroke;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = AppColors.surfaceElevated
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;

    final activePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, trackPaint);
    canvas.drawArc(
      rect,
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      activePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _CountdownRingPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}

class _Diagnostic30dCard extends ConsumerStatefulWidget {
  const _Diagnostic30dCard();

  @override
  ConsumerState<_Diagnostic30dCard> createState() => _Diagnostic30dCardState();
}

class _Diagnostic30dCardState extends ConsumerState<_Diagnostic30dCard> {
  bool _isGenerating = false;

  Future<void> _runDiagnostic() async {
    if (_isGenerating) return;
    setState(() => _isGenerating = true);
    try {
      final diag = await ref.read(aiRepositoryProvider).generateDiagnostic30d();
      ref.invalidate(latestDiagnostic30dProvider);
      if (!mounted) return;
      setState(() => _isGenerating = false);
      await showDiagnostic30dSheet(context, diagnostic: diag);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isGenerating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(extractAiToolErrorMessage(e)),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _handleRefreshTap(DiagnosticLatestModel latest) async {
    if (_isGenerating) return;
    if (latest.canRefresh) {
      await _runDiagnostic();
      return;
    }

    final hours = latest.hoursUntilRefresh > 0 ? latest.hoursUntilRefresh : 1;
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Actualiser maintenant ?'),
        content: Text(
          'Ton dernier diagnostic date de moins de 24 h '
          '(prochaine actualisation recommandée dans ${hours}h). '
          'Relancer maintenant utilisera 1 requête de ton quota IA journalier.',
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 13.5,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Actualiser'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _runDiagnostic();
    }
  }

  @override
  Widget build(BuildContext context) {
    final latestAsync = ref.watch(latestDiagnostic30dProvider);

    if (_isGenerating) {
      return Container(
        decoration: AppTheme.gradientCardDecoration(
          accentColor: kAiAccentIndigo,
        ),
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                gradient: kAiPrimaryGradient,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: AppColors.background,
                ),
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Analyse de tes 30 derniers jours…',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  SizedBox(height: 3),
                  Text(
                    'Synthèse des tendances et préparation de ton plan d’action.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final latest = latestAsync.maybeWhen(
      data: (v) => v,
      orElse: () => DiagnosticLatestModel.empty,
    );
    final diag = latest.diagnostic;
    final hasCached = latest.hasDiagnostic && diag != null;

    if (!hasCached) {
      return Container(
        decoration: AppTheme.gradientCardDecoration(
          accentColor: kAiAccentIndigo,
        ),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    gradient: kAiPrimaryGradient,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    LucideIcons.sparkles,
                    size: 17,
                    color: AppColors.background,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Diagnostic IA (30 jours)',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: kAiAccentIndigo.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: kAiAccentIndigo.withValues(alpha: 0.45),
                      width: 0.8,
                    ),
                  ),
                  child: const Text(
                    'À la demande',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: kAiAccentCyan,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              'Détecte tes tendances sur 30 jours (semaine vs week-end, protéines, régularité) et obtiens un plan d’action concret.',
              style: TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: kAiPrimaryGradient,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: ElevatedButton.icon(
                  onPressed: _runDiagnostic,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.transparent,
                    shadowColor: Colors.transparent,
                    foregroundColor: AppColors.background,
                    minimumSize: const Size.fromHeight(44),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(LucideIcons.sparkles, size: 17),
                  label: const Text(
                    'Analyser mes 30 derniers jours',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final createdStr = DateFormat('dd/MM à HH:mm').format(
      diag.createdAt.toLocal(),
    );
    final daysLogged = (diag.metrics['days_logged'] as num?)?.toInt();
    final kcalAdh = (diag.metrics['kcal_adherence_pct'] as num?)?.toDouble();

    return Container(
      decoration: AppTheme.gradientCardDecoration(
        accentColor: kAiAccentIndigo,
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  gradient: kAiPrimaryGradient,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  LucideIcons.sparkles,
                  size: 17,
                  color: AppColors.background,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Diagnostic IA (30 jours)',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'Analysé le $createdStr · En cache',
                      style: AppTheme.numericStyle(
                        fontSize: 11,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            diag.headline,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
              height: 1.35,
            ),
          ),
          if (daysLogged != null || kcalAdh != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (daysLogged != null)
                  _DiagChip(
                    label: '$daysLogged j loggés',
                    color: AppColors.calories,
                  ),
                if (kcalAdh != null)
                  _DiagChip(
                    label: '${kcalAdh.round()}% adhérence',
                    color: AppColors.carbs,
                  ),
                if (!latest.canRefresh && latest.hoursUntilRefresh > 0)
                  _DiagChip(
                    label: 'Actualisation dans ${latest.hoursUntilRefresh}h',
                    color: AppColors.textSecondary,
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: kAiPrimaryGradient,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: ElevatedButton.icon(
                    onPressed: () => showDiagnostic30dSheet(
                      context,
                      diagnostic: diag,
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      shadowColor: Colors.transparent,
                      foregroundColor: AppColors.background,
                      minimumSize: const Size.fromHeight(42),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    icon: const Icon(LucideIcons.fileText, size: 15),
                    label: const Text(
                      'Consulter',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => _handleRefreshTap(latest),
                style: OutlinedButton.styleFrom(
                  foregroundColor: latest.canRefresh
                      ? kAiAccentCyan
                      : AppColors.textSecondary,
                  side: BorderSide(
                    color: latest.canRefresh
                        ? kAiAccentIndigo.withValues(alpha: 0.55)
                        : AppColors.border,
                  ),
                  minimumSize: const Size(0, 42),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
                icon: const Icon(LucideIcons.refreshCw, size: 14),
                label: const Text(
                  'Actualiser',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DiagChip extends StatelessWidget {
  const _DiagChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: color.withValues(alpha: 0.32),
          width: 0.7,
        ),
      ),
      child: Text(
        label,
        style: AppTheme.numericStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class WeightTrendAlgorithmCard extends ConsumerStatefulWidget {
  const WeightTrendAlgorithmCard({super.key, required this.profile});

  final UserProfileModel profile;

  @override
  ConsumerState<WeightTrendAlgorithmCard> createState() =>
      _WeightTrendAlgorithmCardState();
}

class _WeightTrendAlgorithmCardState
    extends ConsumerState<WeightTrendAlgorithmCard> {
  late String _mode;
  late bool _useGoal;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _mode = widget.profile.weightTrendMode;
    _useGoal = widget.profile.weightTrendUseGoal;
  }

  @override
  void didUpdateWidget(covariant WeightTrendAlgorithmCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_saving &&
        (oldWidget.profile.weightTrendMode != widget.profile.weightTrendMode ||
            oldWidget.profile.weightTrendUseGoal !=
                widget.profile.weightTrendUseGoal)) {
      _mode = widget.profile.weightTrendMode;
      _useGoal = widget.profile.weightTrendUseGoal;
    }
  }

  Future<void> _saveSettings({
    required String newMode,
    required bool newUseGoal,
  }) async {
    final prevMode = _mode;
    final prevUseGoal = _useGoal;
    setState(() {
      _mode = newMode;
      _useGoal = newUseGoal;
      _saving = true;
    });

    try {
      await ref.read(profileRepositoryProvider).updateWeightTrendSettings(
            mode: newMode,
            useGoal: newUseGoal,
          );
      ref.invalidate(profileProvider);
      ref.invalidate(dashboardProvider);
      ref.invalidate(fullMetricContextProvider);
      ref.invalidate(strategyProvider);
      if (!mounted) return;
      setState(() => _saving = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _mode = prevMode;
        _useGoal = prevUseGoal;
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible d’enregistrer le réglage ($e)'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isV2 = _mode != 'v1';
    final disableAnim = MediaQuery.disableAnimationsOf(context);

    return Container(
      decoration: AppTheme.matteCardDecoration(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: AppColors.weight.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(
                  LucideIcons.trendingDown,
                  size: 16,
                  color: AppColors.weight,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Algorithme Tendance de poids',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              if (_saving)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.weight,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          SlidingSegmentedControl(
            labels: const ['V2 (Recommandé)', 'V1 (Classique)'],
            selectedIndex: isV2 ? 0 : 1,
            height: 40,
            borderRadius: 20,
            trackColor: AppColors.background,
            activePillColor: AppColors.weight,
            activeTextColor: AppColors.background,
            inactiveTextColor: AppColors.textSecondary,
            fontSize: 12.5,
            onChanged: (idx) {
              if (_saving) return;
              final nextMode = idx == 0 ? 'v2' : 'v1';
              if (nextMode != _mode) {
                _saveSettings(newMode: nextMode, newUseGoal: _useGoal);
              }
            },
          ),
          const SizedBox(height: 9),
          Text(
            isV2
                ? 'V2 réduit le retard et affine rétroactivement la courbe.'
                : 'V1 utilise un lissage exponentiel classique (EWMA).',
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
              height: 1.35,
            ),
          ),
          AnimatedSize(
            duration: disableAnim
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: isV2
                ? Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        child: SwitchListTile.adaptive(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 2,
                          ),
                          dense: true,
                          activeTrackColor: AppColors.weight,
                          title: const Text(
                            'Intégrer mon objectif au lissage',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          subtitle: const Text(
                            'Affine la trajectoire selon ton rythme cible',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          value: _useGoal,
                          onChanged: _saving
                              ? null
                              : (val) => _saveSettings(
                                    newMode: _mode,
                                    newUseGoal: val,
                                  ),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
