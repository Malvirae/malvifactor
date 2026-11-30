import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/features/analytics/providers/analytics_provider.dart';
import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/dashboard/providers/dashboard_provider.dart';
import 'package:malvifactor/features/journal/providers/journal_providers.dart';
import 'package:malvifactor/features/profile/data/profile_repository.dart';
import 'package:malvifactor/features/profile/presentation/profile_screen.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';
import 'package:malvifactor/features/strategy/data/strategy_repository.dart';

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
    final accepted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => _CheckinReviewSheet(
        profile: data.profile,
        preview: data.preview,
      ),
    );
    if (accepted == true) {
      ref.invalidate(strategyProvider);
      ref.invalidate(profileProvider);
      ref.invalidate(dashboardProvider);
      ref.invalidate(journalDayByDateProvider);
      ref.invalidate(fullMetricContextProvider);
    }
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
        onRefresh: () => ref.refresh(strategyProvider.future),
        child: strategyAsync.when(
          loading: () => const Center(
            child: CircularProgressIndicator(color: AppColors.calories),
          ),
          error: (e, _) => ListView(
            padding: const EdgeInsets.all(20),
            children: [Text('Erreur : $e')],
          ),
          data: (data) {
            final isDue = data.preview.isDue;
            final isEarly = !isDue && data.preview.isEarlyAvailable;
            final canCheckin = data.preview.canCheckin;
            final daysLeft = _daysUntilCheckin(data.profile, data.preview);
            final ringProgress = ((7 - daysLeft) / 7.0).clamp(0.1, 1.0);
            const dayLetters = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];

            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                Center(
                  child: SizedBox(
                    width: 174,
                    height: 174,
                    child: CustomPaint(
                      painter: _CountdownRingPainter(
                        progress: ringProgress,
                        color: isDue
                            ? AppColors.calories
                            : AppColors.textPrimary,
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
                ),
                const SizedBox(height: 14),
                Center(
                  child: Column(
                    children: [
                      OutlinedButton.icon(
                        onPressed: canCheckin
                            ? () => _openCheckinReview(context, ref, data)
                            : null,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: isDue
                              ? AppColors.calories
                              : isEarly
                                  ? AppColors.textPrimary
                                  : AppColors.textMuted,
                          backgroundColor: isEarly
                              ? AppColors.calories.withValues(alpha: 0.08)
                              : Colors.transparent,
                          disabledForegroundColor: AppColors.textMuted,
                          side: BorderSide(
                            color: isDue
                                ? AppColors.calories
                                : isEarly
                                    ? AppColors.calories.withValues(alpha: 0.55)
                                    : AppColors.border,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: Icon(
                          isEarly ? LucideIcons.zap : LucideIcons.calendarCheck,
                          size: 18,
                          color: isEarly ? AppColors.calories : null,
                        ),
                        label: Text(
                          isEarly ? 'Check-In Early' : 'Check-In',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (isEarly) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Bilan officiel demain (${_weekdayName(data.profile.checkinDay)}) · disponible en avance',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ] else if (!isDue) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Disponible ${_weekdayName((data.profile.checkinDay - 1) % 7)} (Early) ou ${_weekdayName(data.profile.checkinDay)}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                const Text(
                  'En cours',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                Container(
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
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 4),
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
                          side: const BorderSide(color: AppColors.border),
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
                const SizedBox(height: 14),
                Container(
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
                        '${_goalLabel(data.profile.goalType)} · ${data.profile.targetRateKgPerWeek >= 0 ? '+' : ''}${data.profile.targetRateKgPerWeek.toStringAsFixed(2)} kg / semaine',
                        style: AppTheme.numericStyle(
                          fontSize: 14,
                          color: AppColors.calories,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                const Text(
                  'Historique des check-ins',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                if (data.history.isEmpty)
                  Container(
                    decoration: AppTheme.matteCardDecoration(),
                    padding: const EdgeInsets.all(18),
                    child: const Text(
                      'Aucun check-in validé pour le moment.',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                  )
                else
                  ...data.history.map(
                    (c) => Padding(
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
                                      .format(c.checkinDate),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  'TDEE ${c.calculatedTdeeKcal.round()} kcal · ${c.daysLoggedCount} j loggés',
                                  style: AppTheme.numericStyle(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              '${c.newCalorieTarget.round()} kcal',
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

class _CheckinReviewSheet extends ConsumerStatefulWidget {
  const _CheckinReviewSheet({
    required this.profile,
    required this.preview,
  });

  final UserProfileModel profile;
  final CheckinPreviewModel preview;

  @override
  ConsumerState<_CheckinReviewSheet> createState() =>
      _CheckinReviewSheetState();
}

class _CheckinReviewSheetState extends ConsumerState<_CheckinReviewSheet> {
  bool _submitting = false;

  Future<void> _accept() async {
    setState(() => _submitting = true);
    try {
      await ref.read(strategyRepositoryProvider).acceptCheckin();
      if (!mounted) return;
      Navigator.of(context).pop(true);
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
    final p = widget.preview;
    final prof = widget.profile;
    final weightDelta = p.endTrendWeightKg - p.startTrendWeightKg;
    final maxHeight = MediaQuery.of(context).size.height * 0.90;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                p.isEarlyAvailable && !p.isDue
                    ? 'Check-In hebdomadaire (Early)'
                    : 'Check-In hebdomadaire',
                style:
                    const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              Text(
                'Fenêtre TDEE : ${DateFormat('dd/MM').format(p.periodStart)} → ${DateFormat('dd/MM').format(p.periodEnd)} · Confiance : ${p.confidence.toUpperCase()}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
              if (p.weeklyRecap != null) ...[
                const SizedBox(height: 16),
                _WeeklyRecapCard(recap: p.weeklyRecap!),
              ],
              const SizedBox(height: 14),
              Container(
                decoration: AppTheme.matteCardDecoration(),
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Nouvelles cibles proposées',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _CompareRow(
                      label: 'Apport moyen (${p.daysLoggedCount} j / ${p.windowDays} j)',
                      value: '${p.avgIntakeKcal.round()} kcal/j',
                    ),
                    const SizedBox(height: 8),
                    _CompareRow(
                      label: 'Variation tendance (${p.windowDays} j)',
                      value:
                          '${weightDelta >= 0 ? '+' : ''}${weightDelta.toStringAsFixed(2).replaceAll('.', ',')} kg',
                    ),
                    const SizedBox(height: 8),
                    _CompareRow(
                      label: 'TDEE estimé',
                      value:
                          '${p.previousTdeeKcal.round()} → ${p.calculatedTdeeKcal.round()} kcal',
                    ),
                    const Divider(height: 20),
                    _CompareRow(
                      label: 'Cible calorique',
                      value:
                          '${prof.currentCalorieTarget.round()} → ${p.newCalorieTarget.round()} kcal',
                      highlightColor: AppColors.calories,
                    ),
                    const SizedBox(height: 6),
                    _CompareRow(
                      label: 'Protéines',
                      value:
                          '${prof.currentProteinG.round()}g → ${p.newProteinG.round()}g',
                      highlightColor: AppColors.protein,
                    ),
                    const SizedBox(height: 6),
                    _CompareRow(
                      label: 'Lipides',
                      value:
                          '${prof.currentFatG.round()}g → ${p.newFatG.round()}g',
                      highlightColor: AppColors.fat,
                    ),
                    const SizedBox(height: 6),
                    _CompareRow(
                      label: 'Glucides',
                      value:
                          '${prof.currentCarbsG.round()}g → ${p.newCarbsG.round()}g',
                      highlightColor: AppColors.carbs,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              ElevatedButton(
                onPressed: (_submitting || !p.canCheckin) ? null : _accept,
                child: _submitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.background,
                        ),
                      )
                    : const Text('Accepter et appliquer ces macros'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WeeklyRecapCard extends StatelessWidget {
  const _WeeklyRecapCard({required this.recap});

  final WeeklyRecapModel recap;

  String _fmtFrenchDecimal(double value, {int decimals = 1, bool signed = false}) {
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
    const green = Color(0xFF4ADE80);
    const orange = Color(0xFFFB923C);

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
    if (recap.avgKcal != null && recap.targetKcal != null && recap.targetKcal! > 0) {
      final delta = recap.avgKcal! - recap.targetKcal!;
      calSub = _fmtSignedInt(delta, 'kcal');
      calSubColor = delta.abs() <= recap.targetKcal! * 0.10
          ? green
          : orange;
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
      decoration: AppTheme.matteCardDecoration(),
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
                  'Bilan de la semaine ($firstLetter → $lastLetter)',
                  style: const TextStyle(
                    fontSize: 14,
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
          // 7 daily adherence pills
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: days.map((day) {
              final Color bgColor;
              final Color borderColor;
              final Color textColor;
              switch (day.status) {
                case 'on_target':
                  bgColor = green.withValues(alpha: 0.20);
                  borderColor = green;
                  textColor = green;
                case 'over':
                case 'under':
                  bgColor = orange.withValues(alpha: 0.20);
                  borderColor = orange;
                  textColor = orange;
                default:
                  bgColor = AppColors.surfaceElevated;
                  borderColor = AppColors.border;
                  textColor = AppColors.textMuted;
              }
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2.5),
                  child: Column(
                    children: [
                      Container(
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
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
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
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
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

class _CompareRow extends StatelessWidget {
  const _CompareRow({
    required this.label,
    required this.value,
    this.highlightColor,
  });

  final String label;
  final String value;
  final Color? highlightColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
        ),
        Text(
          value,
          style: AppTheme.numericStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: highlightColor ?? AppColors.textPrimary,
          ),
        ),
      ],
    );
  }
}
