import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:malvifactor/core/config/chart_preferences_provider.dart';
import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/features/analytics/presentation/widgets/macro_factor_chart_widgets.dart';
import 'package:malvifactor/features/analytics/providers/analytics_provider.dart';
import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';

class WeightTrendDetailView extends ConsumerStatefulWidget {
  const WeightTrendDetailView({super.key, required this.ctx});

  final FullMetricContext ctx;

  @override
  ConsumerState<WeightTrendDetailView> createState() =>
      _WeightTrendDetailViewState();
}

class _WeightTrendDetailViewState extends ConsumerState<WeightTrendDetailView> {
  int? _scrubIndex;

  @override
  Widget build(BuildContext context) {
    final pref =
        ref.watch(chartPreferencesProvider(PersistedChartType.weightTrend));
    final range = pref.range;
    final expandedScale = pref.expandedScale;
    final points = widget.ctx.points;
    if (points.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Pas encore de données de poids.',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ),
      );
    }

    final series = _buildDailyTrendSeries(points);
    final windowPoints = sliceOrPadAnalyticsWindow(points, range);
    final windowCount = windowPoints.length;
    final offset = windowCount - points.length;

    final trendSpots = <FlSpot>[];
    final rawSpots = <FlSpot>[];

    final windowTrendValues = <double>[];
    final windowYValues = <double>[];

    for (var i = 0; i < windowCount; i++) {
      final globalIdx = i - offset;
      if (globalIdx < 0 || globalIdx >= points.length) continue;
      final trend = series.dailyTrend[globalIdx];
      final raw = windowPoints[i].scaleWeightKg ?? windowPoints[i].weightKg;
      if (trend != null) {
        trendSpots.add(FlSpot(i.toDouble(), trend));
        windowTrendValues.add(trend);
        windowYValues.add(trend);
      }
      if (raw != null) {
        rawSpots.add(FlSpot(i.toDouble(), raw));
        windowYValues.add(raw);
      }
    }

    final allHistoryY = <double>[];
    for (var i = 0; i < points.length; i++) {
      final t = series.dailyTrend[i];
      if (t != null) allHistoryY.add(t);
      final raw = points[i].scaleWeightKg ?? points[i].weightKg;
      if (raw != null) allHistoryY.add(raw);
    }

    final activeYPool =
        expandedScale && allHistoryY.isNotEmpty ? allHistoryY : windowYValues;
    final rawMinY =
        activeYPool.isEmpty ? 60.0 : activeYPool.reduce(math.min);
    final rawMaxY =
        activeYPool.isEmpty ? 85.0 : activeYPool.reduce(math.max);
    final yBounds = computeCleanAxisBounds(
      rawMin: rawMinY,
      rawMax: rawMaxY,
      candidateSteps: const [0.5, 1.0, 2.0, 5.0, 10.0],
    );

    final firstWindowTrend =
        windowTrendValues.isNotEmpty ? windowTrendValues.first : null;
    final lastWindowTrend =
        windowTrendValues.isNotEmpty ? windowTrendValues.last : null;
    final periodAvg = windowTrendValues.isEmpty
        ? null
        : windowTrendValues.reduce((a, b) => a + b) / windowTrendValues.length;
    final periodDiff = (firstWindowTrend != null && lastWindowTrend != null)
        ? lastWindowTrend - firstWindowTrend
        : null;

    // Header values (dynamic scrubbing vs period summary)
    final scrubIdx = _scrubIndex != null &&
            _scrubIndex! >= 0 &&
            _scrubIndex! < windowCount
        ? _scrubIndex!
        : null;
    final isScrubbing = scrubIdx != null;
    final scrubGlobalIdx = scrubIdx != null ? scrubIdx - offset : null;
    final scrubTrend = (scrubGlobalIdx != null &&
            scrubGlobalIdx >= 0 &&
            scrubGlobalIdx < points.length)
        ? series.dailyTrend[scrubGlobalIdx]
        : null;
    final scrubRaw = scrubIdx != null
        ? (windowPoints[scrubIdx].scaleWeightKg ?? windowPoints[scrubIdx].weightKg)
        : null;
    final scrubDiff = (scrubTrend != null && firstWindowTrend != null)
        ? scrubTrend - firstWindowTrend
        : null;

    final leftLabel = isScrubbing ? 'Poids tendance' : 'Moyenne';
    final leftValue = isScrubbing
        ? (scrubTrend != null
            ? '${formatFrDecimal(scrubTrend, 2)} kg'
            : '-- kg')
        : (periodAvg != null
            ? '${formatFrDecimal(periodAvg, 2)} kg'
            : '-- kg');
    final leftSubValue = (isScrubbing && scrubRaw != null)
        ? 'Balance : ${formatFrDecimal(scrubRaw, 1)} kg'
        : null;

    final rightLabel = isScrubbing ? 'Depuis début' : 'Différence';
    final shownDiff = isScrubbing ? scrubDiff : periodDiff;
    final rightValue = shownDiff != null
        ? formatFrSignedDecimal(shownDiff, 2, 'kg')
        : '-- kg';
    final subtitleText = isScrubbing
        ? DateFormat('EEEE d MMM yyyy', 'fr_FR')
            .format(windowPoints[scrubIdx].date)
        : formatFrDateRange(windowPoints.first.date, windowPoints.last.date);

    final xStep = math.max(1, (windowCount / 4).floor());

    // Analytics metrics
    final currentTrend = series.latestTrend;
    final latestWeeklyFromSlope = series.latestDailySlope != null
        ? series.latestDailySlope! * 7.0
        : null;
    final weeklyRate =
        latestWeeklyFromSlope ?? _computeWeightedWeeklyRate(series.dailyTrend);
    final dailyBalanceKcal =
        weeklyRate != null ? weeklyRate * 7700.0 / 7.0 : null;
    final projected30d = (currentTrend != null && weeklyRate != null)
        ? currentTrend + weeklyRate * (30.0 / 7.0)
        : null;

    final modeLabel = widget.ctx.weightTrendMode == 'v1'
        ? 'V1 · EWMA'
        : (widget.ctx.weightTrendUseGoal
            ? 'V2 · Kalman + Objectif'
            : 'V2 · Kalman + RTS');

    final hasBackendWeightDeltas = widget.ctx.weightTrendDeltas.isNotEmpty;
    final lastKnownTrendIdx = series.dailyTrend.lastIndexWhere(
      (v) => v != null,
    );
    final firstKnownTrendIdx = series.dailyTrend.indexWhere(
      (v) => v != null,
    );
    final horizonRows = [3, 7, 14, 30, 90].map((h) {
      final slice = <double>[];
      if (lastKnownTrendIdx >= 0) {
        final hStart = math.max(0, lastKnownTrendIdx - h);
        for (var i = hStart; i <= lastKnownTrendIdx; i++) {
          final v = series.dailyTrend[i];
          if (v != null) slice.add(v);
        }
      }
      double? delta;
      if (hasBackendWeightDeltas) {
        delta = widget.ctx.weightTrendDeltas[h];
      } else {
        final hasEnough = firstKnownTrendIdx >= 0 &&
            lastKnownTrendIdx >= 0 &&
            firstKnownTrendIdx <= lastKnownTrendIdx - h &&
            slice.length >= 2;
        delta = hasEnough ? slice.last - slice.first : null;
      }
      return HorizonRowData(
        label: '$h jours',
        sparkValues: delta != null ? slice : const <double>[],
        delta: delta,
        deltaText:
            delta != null ? formatFrSignedDecimal(delta, 2, 'kg') : '--',
        stableThreshold: 0.05,
      );
    }).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 92),
      children: [
        Container(
          decoration: AppTheme.matteCardDecoration(),
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: DynamicScrubHeader(
                      isScrubbing: isScrubbing,
                      leftLabel: leftLabel,
                      leftValue: leftValue,
                      leftSubValue: leftSubValue,
                      rightLabel: rightLabel,
                      rightValue: rightValue,
                      rightColor: AppColors.weight,
                      subtitleText: subtitleText,
                    ),
                  ),
                  const SizedBox(width: 10),
                  ScaleToggleButton(
                    expanded: expandedScale,
                    onTap: () => ref
                        .read(chartPreferencesProvider(
                                PersistedChartType.weightTrend)
                            .notifier)
                        .toggleScale(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.weight.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: AppColors.weight.withValues(alpha: 0.35),
                    width: 0.8,
                  ),
                ),
                child: Text(
                  modeLabel,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.weight,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (trendSpots.length < 2 && rawSpots.length < 2)
                const SizedBox(
                  height: 220,
                  child: Center(
                    child: Text(
                      'Pas encore assez de pesées sur cette période',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  ),
                )
              else
                AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 260),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: ScaleTransition(
                      scale:
                          Tween<double>(begin: 0.985, end: 1.0).animate(anim),
                      child: child,
                    ),
                  ),
                  child: RepaintBoundary(
                    key: ValueKey<String>(
                      '${range.name}_${expandedScale}_${widget.ctx.weightTrendMode}_${widget.ctx.weightTrendUseGoal}',
                    ),
                    child: SizedBox(
                      height: 236,
                      child: LineChart(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                        LineChartData(
                          minX: 0,
                          maxX: math.max(1, windowCount - 1).toDouble(),
                          minY: yBounds.minY,
                          maxY: yBounds.maxY,
                          gridData: FlGridData(
                            show: true,
                            drawVerticalLine: false,
                            horizontalInterval: yBounds.interval,
                            getDrawingHorizontalLine: (_) => const FlLine(
                              color: AppColors.border,
                              strokeWidth: 1,
                              dashArray: [4, 4],
                            ),
                          ),
                          borderData: FlBorderData(show: false),
                          titlesData: FlTitlesData(
                            topTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false)),
                            leftTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false)),
                            rightTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                reservedSize: 44,
                                interval: yBounds.interval,
                                getTitlesWidget: (val, meta) {
                                  return Padding(
                                    padding: const EdgeInsets.only(left: 6),
                                    child: Text(
                                      formatFrDecimal(val, 1),
                                      style: AppTheme.numericStyle(
                                        fontSize: 10,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                            bottomTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                interval: xStep.toDouble(),
                                getTitlesWidget: (val, meta) {
                                  final idx = val.toInt();
                                  if (idx < 0 || idx >= windowCount) {
                                    return const SizedBox.shrink();
                                  }
                                  if (val != meta.max &&
                                      (meta.max - val) <
                                          meta.appliedInterval * 0.65) {
                                    return const SizedBox.shrink();
                                  }
                                  return Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Text(
                                      formatFrDateShort(
                                          windowPoints[idx].date),
                                      style: AppTheme.numericStyle(
                                        fontSize: 10,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                          lineTouchData: LineTouchData(
                            handleBuiltInTouches: true,
                            touchCallback: (event, response) {
                              if (event is FlPanEndEvent ||
                                  event is FlTapUpEvent ||
                                  event is FlLongPressEnd ||
                                  event is FlPointerExitEvent) {
                                if (_scrubIndex != null) {
                                  setState(() => _scrubIndex = null);
                                }
                                return;
                              }
                              final spots = response?.lineBarSpots;
                              if (spots == null || spots.isEmpty) return;
                              final idx = spots.first.x.round().clamp(
                                    0,
                                    windowCount - 1,
                                  );
                              if (_scrubIndex != idx) {
                                setState(() => _scrubIndex = idx);
                              }
                            },
                            getTouchedSpotIndicator: (barData, spotIndexes) {
                              if (barData.color != AppColors.weight) {
                                return spotIndexes.map((_) => null).toList();
                              }
                              return spotIndexes.map((_) {
                                return TouchedSpotIndicatorData(
                                  const FlLine(
                                    color: AppColors.textSecondary,
                                    strokeWidth: 1.2,
                                    dashArray: [4, 4],
                                  ),
                                  FlDotData(
                                    show: true,
                                    getDotPainter: (_, __, ___, ____) =>
                                        FlDotCirclePainter(
                                      radius: 5,
                                      color: AppColors.background,
                                      strokeWidth: 2.5,
                                      strokeColor: AppColors.weight,
                                    ),
                                  ),
                                );
                              }).toList();
                            },
                            touchTooltipData: LineTouchTooltipData(
                              getTooltipColor: (_) =>
                                  AppColors.surfaceElevated.withValues(alpha: 0.96),
                              tooltipBorder: BorderSide(
                                color: Colors.white.withValues(alpha: 0.12),
                                width: 1,
                              ),
                              tooltipRoundedRadius: 12,
                              tooltipPadding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 8,
                              ),
                              tooltipMargin: 12,
                              maxContentWidth: 205,
                              fitInsideHorizontally: true,
                              fitInsideVertically: true,
                              getTooltipItems: (touchedSpots) {
                                bool renderedPrimary = false;
                                return touchedSpots.map((spot) {
                                  // Only render one consolidated tooltip per x-position (on the trend bar)
                                  if (renderedPrimary || spot.barIndex != 0) {
                                    return null;
                                  }
                                  renderedPrimary = true;
                                  final idx = spot.x.round().clamp(
                                        0,
                                        windowCount - 1,
                                      );
                                  final pt = windowPoints[idx];
                                  final globalIdx = idx - offset;
                                  final trendVal = (globalIdx >= 0 &&
                                          globalIdx < series.dailyTrend.length)
                                      ? series.dailyTrend[globalIdx]
                                      : spot.y;
                                  final scaleVal =
                                      pt.scaleWeightKg ?? pt.weightKg;
                                  final slopeDaily = (globalIdx >= 0 &&
                                          globalIdx < series.dailySlopes.length)
                                      ? series.dailySlopes[globalIdx]
                                      : pt.dailySlopeKg;
                                  final ratePerWeek = slopeDaily != null
                                      ? slopeDaily * 7.0
                                      : null;

                                  final dateLabel = DateFormat('d MMM', 'fr_FR')
                                      .format(pt.date);

                                  final children = <TextSpan>[
                                    TextSpan(
                                      text:
                                          '\nTendance : ${formatFrDecimal(trendVal ?? spot.y, 2)} kg',
                                      style: AppTheme.numericStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.weight,
                                      ),
                                    ),
                                    if (scaleVal != null)
                                      TextSpan(
                                        text:
                                            '\nBalance : ${formatFrDecimal(scaleVal, 1)} kg',
                                        style: AppTheme.numericStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                    if (ratePerWeek != null)
                                      TextSpan(
                                        text:
                                            '\nRythme : ${formatFrSignedDecimal(ratePerWeek, 2, 'kg/sem')}',
                                        style: AppTheme.numericStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                  ];

                                  return LineTooltipItem(
                                    dateLabel,
                                    const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textMuted,
                                      height: 1.35,
                                    ),
                                    textAlign: TextAlign.left,
                                    children: children,
                                  );
                                }).toList();
                              },
                            ),
                          ),
                          lineBarsData: [
                            // 0: Smooth continuous Weight Trend curve with subtle gradient area
                            LineChartBarData(
                              spots: trendSpots,
                              isCurved: true,
                              curveSmoothness: 0.35,
                              preventCurveOverShooting: true,
                              color: AppColors.weight,
                              barWidth: 2.8,
                              isStrokeCapRound: true,
                              dotData: const FlDotData(show: false),
                              belowBarData: BarAreaData(
                                show: true,
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    AppColors.weight.withValues(alpha: 0.22),
                                    AppColors.weight.withValues(alpha: 0.0),
                                  ],
                                ),
                              ),
                            ),
                            // 1: Discrete translucent scale weigh-in dots (no jagged connecting line)
                            if (rawSpots.isNotEmpty)
                              LineChartBarData(
                                spots: rawSpots,
                                isCurved: false,
                                color: Colors.transparent,
                                barWidth: 0,
                                dotData: FlDotData(
                                  show: true,
                                  getDotPainter: (_, __, ___, ____) =>
                                      FlDotCirclePainter(
                                    radius: 2.8,
                                    color: AppColors.textPrimary
                                        .withValues(alpha: 0.50),
                                    strokeWidth: 1.0,
                                    strokeColor:
                                        AppColors.weight.withValues(alpha: 0.65),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        PeriodPillsBar(
          selected: range,
          onChanged: (r) {
            ref
                .read(chartPreferencesProvider(PersistedChartType.weightTrend)
                    .notifier)
                .setRange(r);
            if (_scrubIndex != null) setState(() => _scrubIndex = null);
          },
        ),
        const SizedBox(height: 10),
        ChartLegendCard(
          items: [
            ChartLegendItemData(
              label: 'Tendance de poids ($modeLabel)',
              color: AppColors.weight,
              kind: LegendSwatchKind.hollowLine,
            ),
            ChartLegendItemData(
              label: 'Pesées balance',
              color: AppColors.textPrimary.withValues(alpha: 0.65),
              kind: LegendSwatchKind.solidDot,
            ),
          ],
        ),
        const SizedBox(height: 22),
        const Text(
          'Analyses & Données',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 10),
        HorizonEvolutionCard(
          title: 'Évolution du poids',
          accentColor: AppColors.weight,
          rows: horizonRows,
        ),
        const SizedBox(height: 12),
        AnalysisMetricCard(
          valueText: currentTrend != null
              ? '${formatFrDecimal(currentTrend, 2)} kg'
              : '-- kg',
          valueColor: AppColors.weight,
          title: 'Tendance de poids actuelle',
          description:
              'Estimation de votre poids réel après lissage des fluctuations quotidiennes.',
        ),
        const SizedBox(height: 10),
        AnalysisMetricCard(
          valueText: weeklyRate != null
              ? '${formatFrSignedDecimal(weeklyRate, 2, 'kg')} / sem.'
              : '-- kg / sem.',
          title: 'Variation hebdomadaire',
          description:
              'Rythme hebdomadaire estimé directement à partir de la pente actuelle de la courbe de tendance.',
        ),
        const SizedBox(height: 10),
        AnalysisMetricCard(
          valueText: dailyBalanceKcal != null
              ? '${formatFrSignedInt(dailyBalanceKcal, 'kcal')} / j'
              : '-- kcal / j',
          title: 'Déficit / Surplus énergétique',
          description:
              'Estimation de votre bilan calorique quotidien moyen déduit de l’évolution de votre tendance de poids.',
        ),
        const SizedBox(height: 10),
        AnalysisMetricCard(
          valueText: projected30d != null
              ? '${formatFrDecimal(projected30d, 1)} kg'
              : '-- kg',
          title: 'Projection à 30 jours',
          description:
              'Tendance de poids estimée dans 30 jours au rythme actuel.',
        ),
      ],
    );
  }
}

class _DailyTrendSeries {
  const _DailyTrendSeries({
    required this.dailyTrend,
    required this.dailySlopes,
    required this.latestTrend,
    required this.latestDailySlope,
  });

  final List<double?> dailyTrend;
  final List<double?> dailySlopes;
  final double? latestTrend;
  final double? latestDailySlope;
}

_DailyTrendSeries _buildDailyTrendSeries(List<AnalyticsPointModel> points) {
  // Backend now returns continuous daily trend_weight_kg and daily_slope_kg
  // between the first and last weigh-in; keep safe interpolation fallback only
  // for any sparse legacy cached payload.
  final rawTrend = List<double?>.generate(
    points.length,
    (i) => points[i].trendWeightKg ?? points[i].weightKg,
  );
  final rawSlopes = List<double?>.generate(
    points.length,
    (i) => points[i].dailySlopeKg,
  );
  final knownIndices = <int>[
    for (var i = 0; i < rawTrend.length; i++)
      if (rawTrend[i] != null) i,
  ];

  final daily = List<double?>.filled(points.length, null);
  final slopes = List<double?>.filled(points.length, null);

  if (knownIndices.isNotEmpty) {
    for (var k = 0; k < knownIndices.length; k++) {
      final idx = knownIndices[k];
      daily[idx] = rawTrend[idx];
      slopes[idx] = rawSlopes[idx];
      if (k + 1 < knownIndices.length) {
        final nextIdx = knownIndices[k + 1];
        final startVal = rawTrend[idx]!;
        final endVal = rawTrend[nextIdx]!;
        final span = nextIdx - idx;
        final stepSlope = (endVal - startVal) / span;
        for (var j = 1; j < span; j++) {
          daily[idx + j] = startVal + (endVal - startVal) * (j / span);
          slopes[idx + j] = rawSlopes[idx + j] ?? stepSlope;
        }
      }
    }
    // Fill missing slope on known indices via local central/backward difference
    for (var i = 0; i < points.length; i++) {
      if (daily[i] != null && slopes[i] == null) {
        if (i > 0 && daily[i - 1] != null) {
          slopes[i] = daily[i]! - daily[i - 1]!;
        } else if (i + 1 < points.length && daily[i + 1] != null) {
          slopes[i] = daily[i + 1]! - daily[i]!;
        }
      }
    }
  }

  final latestIdx = knownIndices.isNotEmpty ? knownIndices.last : -1;
  return _DailyTrendSeries(
    dailyTrend: daily,
    dailySlopes: slopes,
    latestTrend: latestIdx >= 0 ? daily[latestIdx] : null,
    latestDailySlope: latestIdx >= 0 ? slopes[latestIdx] : null,
  );
}

double? _computeWeightedWeeklyRate(List<double?> dailyTrends) {
  final start = math.max(0, dailyTrends.length - 21);
  final valid = <MapEntry<int, double>>[];
  for (var i = start; i < dailyTrends.length; i++) {
    final v = dailyTrends[i];
    if (v != null) {
      valid.add(MapEntry(i - start, v));
    }
  }
  if (valid.length < 2) return null;

  double sumW = 0;
  double sumWX = 0;
  double sumWY = 0;
  double sumWXX = 0;
  double sumWXY = 0;

  for (final entry in valid) {
    final x = entry.key.toDouble();
    final y = entry.value;
    final w = 1.0 + (x / 21.0) * 2.0;
    sumW += w;
    sumWX += w * x;
    sumWY += w * y;
    sumWXX += w * x * x;
    sumWXY += w * x * y;
  }

  final denom = sumW * sumWXX - sumWX * sumWX;
  if (denom.abs() < 1e-6) return 0.0;
  final slopePerDay = (sumW * sumWXY - sumWX * sumWY) / denom;
  return slopePerDay * 7.0;
}
