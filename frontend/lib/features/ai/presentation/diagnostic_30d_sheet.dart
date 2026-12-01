import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/ai/data/ai_repository.dart';
import 'package:malvifactor/features/food_logger/presentation/meal_ai_estimate_sheet.dart';

Future<void> showDiagnostic30dSheet(
  BuildContext context, {
  required Diagnostic30dModel diagnostic,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _Diagnostic30dSheet(diagnostic: diagnostic),
  );
}

class _Diagnostic30dSheet extends StatelessWidget {
  const _Diagnostic30dSheet({required this.diagnostic});

  final Diagnostic30dModel diagnostic;

  @override
  Widget build(BuildContext context) {
    final d = diagnostic;
    final m = d.metrics;
    final daysLogged = (m['days_logged'] as num?)?.toInt();
    final totalDays = (m['total_days'] as num?)?.toInt() ?? 30;
    final kcalAdh = (m['kcal_adherence_pct'] as num?)?.toDouble();
    final protAdh = (m['protein_adherence_pct'] as num?)?.toDouble();
    final weekdayAvg = (m['weekday_avg'] as Map?)?['kcal'] as num?;
    final weekendAvg = (m['weekend_avg'] as Map?)?['kcal'] as num?;
    final trendDelta = (m['trend_weight_delta_kg'] as num?)?.toDouble();
    final tdeeDelta = (m['tdee_delta_kcal'] as num?)?.toInt();

    final periodStr =
        '${DateFormat('dd/MM').format(d.periodStart)} → ${DateFormat('dd/MM').format(d.periodEnd)}';
    final createdStr =
        DateFormat('dd/MM/yyyy à HH:mm').format(d.createdAt.toLocal());

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.90,
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          18,
          12,
          18,
          computeEdgeToEdgeBottomPadding(
            context,
            closedExtra: 22,
            minClosedPadding: 30,
          ),
        ),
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
            const SizedBox(height: 14),

            // Header
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        kAiAccentIndigo.withValues(alpha: 0.24),
                        kAiAccentCyan.withValues(alpha: 0.20),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: kAiAccentIndigo.withValues(alpha: 0.45),
                    ),
                  ),
                  child: const Icon(
                    Icons.auto_awesome,
                    size: 20,
                    color: Color(0xFFA5B4FC),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Diagnostic IA · 30 jours',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        '$periodStr · analysé le $createdStr',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Fermer',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(LucideIcons.x, size: 19),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Headline + Overview hero card
            Container(
              decoration: AppTheme.gradientCardDecoration(
                accentColor: kAiAccentIndigo,
                borderRadius: 18,
              ),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    d.headline,
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      height: 1.25,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    d.overview,
                    style: const TextStyle(
                      fontSize: 13.5,
                      height: 1.45,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),

            // Compact pre-aggregated metrics strip
            if (daysLogged != null) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  _MetricChipCard(
                    label: 'Suivi',
                    value: '$daysLogged/$totalDays j',
                    color: AppColors.calories,
                  ),
                  const SizedBox(width: 8),
                  _MetricChipCard(
                    label: 'Sem. / W-E',
                    value: (weekdayAvg != null && weekendAvg != null)
                        ? '${weekdayAvg.round()} / ${weekendAvg.round()}'
                        : (weekdayAvg != null ? '${weekdayAvg.round()} kcal' : '—'),
                    color: AppColors.fat,
                  ),
                  const SizedBox(width: 8),
                  _MetricChipCard(
                    label: 'Adhérence',
                    value: kcalAdh != null
                        ? '${kcalAdh.round()} %${protAdh != null ? ' · P ${protAdh.round()}%' : ''}'
                        : '—',
                    color: AppColors.carbs,
                  ),
                ],
              ),
              if (trendDelta != null || tdeeDelta != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (trendDelta != null)
                      _MetricChipCard(
                        label: 'Poids tendance',
                        value:
                            '${trendDelta >= 0 ? '+' : ''}${trendDelta.toStringAsFixed(2).replaceAll('.', ',')} kg',
                        color: AppColors.weight,
                      ),
                    if (trendDelta != null && tdeeDelta != null)
                      const SizedBox(width: 8),
                    if (tdeeDelta != null)
                      _MetricChipCard(
                        label: 'Évolution TDEE',
                        value:
                            '${tdeeDelta >= 0 ? '+' : ''}$tdeeDelta kcal',
                        color: AppColors.expenditure,
                      ),
                  ],
                ),
              ],
            ],

            // Patterns
            const SizedBox(height: 18),
            const Text(
              'Constats clés',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            for (final pattern in d.patterns) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.06),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pattern.emoji,
                      style: const TextStyle(fontSize: 20),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            pattern.title,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            pattern.detail,
                            style: const TextStyle(
                              fontSize: 12.5,
                              height: 1.35,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // Action Plan
            const SizedBox(height: 12),
            const Text(
              'Plan d’action',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: AppColors.carbs.withValues(alpha: 0.30),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < d.actionPlan.length; i++) ...[
                    if (i > 0) const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: AppColors.carbs.withValues(alpha: 0.16),
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '${i + 1}',
                            style: AppTheme.numericStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.carbs,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            d.actionPlan[i],
                            style: const TextStyle(
                              fontSize: 13,
                              height: 1.35,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),

            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(),
              style: ElevatedButton.styleFrom(
                backgroundColor: kAiAccentIndigo,
                foregroundColor: AppColors.background,
              ),
              child: const Text('Fermer'),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricChipCard extends StatelessWidget {
  const _MetricChipCard({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.surfaceElevated,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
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
                color: AppColors.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                maxLines: 1,
                style: AppTheme.numericStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
