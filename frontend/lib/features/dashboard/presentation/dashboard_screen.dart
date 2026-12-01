import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/pressable_scale.dart';
import 'package:malvifactor/features/analytics/presentation/metric_detail_screen.dart';
import 'package:malvifactor/features/analytics/providers/analytics_provider.dart';
import 'package:malvifactor/features/auth/providers/auth_provider.dart';
import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/dashboard/presentation/widgets/weekly_nutrition_card.dart';
import 'package:malvifactor/features/dashboard/providers/dashboard_provider.dart';
import 'package:malvifactor/features/journal/providers/journal_providers.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';
import 'package:malvifactor/features/strategy/presentation/checkin_flow_sheet.dart';
import 'package:malvifactor/features/strategy/presentation/strategy_screen.dart';
import 'package:malvifactor/shared/widgets/habit_day_detail_sheet.dart';
import 'package:malvifactor/shared/widgets/macro_rings_card.dart';
import 'package:malvifactor/shared/widgets/main_shell.dart';
import 'package:malvifactor/shared/widgets/weight_entry_dialog.dart';

/// Formats a local date concisely in French, e.g. `Lundi 30 nov.`.
String formatFrenchDashboardDate(DateTime date) {
  const weekdays = [
    'Lundi',
    'Mardi',
    'Mercredi',
    'Jeudi',
    'Vendredi',
    'Samedi',
    'Dimanche',
  ];
  const months = [
    'janv.',
    'févr.',
    'mars',
    'avr.',
    'mai',
    'juin',
    'juil.',
    'août',
    'sept.',
    'oct.',
    'nov.',
    'déc.',
  ];
  final weekday = weekdays[(date.weekday - 1).clamp(0, 6)];
  final month = months[(date.month - 1).clamp(0, 11)];
  return '$weekday ${date.day} $month';
}

/// Builds a warm contextual French greeting (`Bonjour Axel` / `Bonsoir Axel`)
/// from the user's `display_name`, falling back cleanly to `Bonjour` / `Bonsoir`.
String formatDashboardGreeting({
  required DateTime now,
  String? displayName,
}) {
  final prefix = (now.hour >= 18 || now.hour < 4) ? 'Bonsoir' : 'Bonjour';
  final raw = displayName?.trim() ?? '';
  if (raw.isEmpty ||
      raw.toLowerCase() == 'mode hors-ligne' ||
      raw.toLowerCase() == 'utilisateur') {
    return prefix;
  }
  final firstToken = raw.split(RegExp(r'\s+')).first.trim();
  if (firstToken.isEmpty) return prefix;
  final formattedName = firstToken == firstToken.toLowerCase()
      ? '${firstToken[0].toUpperCase()}${firstToken.substring(1)}'
      : firstToken;
  return '$prefix $formattedName';
}

/// Computes remaining days until the next weekly check-in (`0` when due, `1` when Early).
int computeDaysUntilCheckin({
  required int checkinDay,
  required bool isDue,
  required bool isEarlyAvailable,
  DateTime? now,
}) {
  if (isDue) return 0;
  if (isEarlyAvailable) return 1;
  final current = now ?? DateTime.now();
  final todayWeekday = current.weekday - 1; // 0=Mon..6=Sun
  var diff = (checkinDay - todayWeekday) % 7;
  if (diff <= 0) diff += 7;
  return diff;
}

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  void _openMetric(BuildContext context, MetricCategory category) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MetricDetailScreen(category: category),
      ),
    );
  }

  Future<void> _openCheckinFromHeader(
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dashboardAsync = ref.watch(dashboardProvider);
    final strategyAsync = ref.watch(strategyProvider);
    final authUser = ref.watch(authProvider).user;

    final now = DateTime.now();
    final dateSubtitle = formatFrenchDashboardDate(now);
    final rawDisplayName = (authUser != null && authUser.id != 'offline-session')
        ? authUser.displayName
        : null;
    final greeting = formatDashboardGreeting(
      now: now,
      displayName: rawDisplayName,
    );

    final strategyData = strategyAsync.valueOrNull;
    final fallbackProfile = dashboardAsync.valueOrNull?.profile;

    final bool checkinReady = strategyData?.preview.canCheckin ?? false;
    final int? checkinDaysLeft;
    if (strategyData != null) {
      checkinDaysLeft = computeDaysUntilCheckin(
        checkinDay: strategyData.profile.checkinDay,
        isDue: strategyData.preview.isDue,
        isEarlyAvailable: strategyData.preview.isEarlyAvailable,
        now: now,
      );
    } else if (fallbackProfile != null) {
      final d = computeDaysUntilCheckin(
        checkinDay: fallbackProfile.checkinDay,
        isDue: false,
        isEarlyAvailable: false,
        now: now,
      );
      checkinDaysLeft = d == 7 ? null : d;
    } else {
      checkinDaysLeft = null;
    }

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        titleSpacing: 16,
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              dateSubtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
                height: 1.2,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              greeting,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.35,
                color: AppColors.textPrimary,
                height: 1.15,
              ),
            ),
          ],
        ),
        actions: [
          if (checkinReady && strategyData != null)
            _DashboardCheckinPill(
              isReady: true,
              label: 'Check-in prêt ✨',
              onTap: () => _openCheckinFromHeader(context, ref, strategyData),
            )
          else if (checkinDaysLeft != null && checkinDaysLeft > 0)
            _DashboardCheckinPill(
              isReady: false,
              label: 'Check-in · J-$checkinDaysLeft',
              onTap: () {
                HapticFeedback.selectionClick();
                ref.invalidate(strategyProvider);
                context.go('/strategy');
              },
            ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Ajouter une pesée',
            onPressed: () => showManualWeightDialog(context, ref),
            icon: const Icon(LucideIcons.scale, size: 20),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        color: AppColors.calories,
        backgroundColor: AppColors.surface,
        onRefresh: () => ref.refresh(dashboardProvider.future),
        child: dashboardAsync.when(
          skipLoadingOnRefresh: true,
          skipLoadingOnReload: true,
          loading: () => ListView(
            padding: const EdgeInsets.fromLTRB(
              16,
              4,
              16,
              kMainShellSearchBarListBottomPadding,
            ),
            children: const [
              SkeletonPulseBox(height: 280, borderRadius: 18),
              SizedBox(height: 20),
              Row(
                children: [
                  Expanded(child: SkeletonPulseBox(height: 142, borderRadius: 16)),
                  SizedBox(width: 10),
                  Expanded(child: SkeletonPulseBox(height: 142, borderRadius: 16)),
                ],
              ),
              SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: SkeletonPulseBox(height: 142, borderRadius: 16)),
                  SizedBox(width: 10),
                  Expanded(child: SkeletonPulseBox(height: 142, borderRadius: 16)),
                ],
              ),
            ],
          ),
          error: (error, _) => ListView(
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
                      size: 36,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Impossible de charger le tableau de bord',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      error.toString(),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: () => ref.invalidate(dashboardProvider),
                      child: const Text('Réessayer'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          data: (data) => _DashboardBody(
            data: data,
            onOpenMetric: (cat) => _openMetric(context, cat),
          ),
        ),
      ),
    );
  }
}

class _DashboardBody extends StatelessWidget {
  const _DashboardBody({
    required this.data,
    required this.onOpenMetric,
  });

  final DashboardData data;
  final ValueChanged<MetricCategory> onOpenMetric;

  @override
  Widget build(BuildContext context) {
    final last7Analytics = data.analytics.length > 7
        ? data.analytics.sublist(data.analytics.length - 7)
        : data.analytics;

    final tdeeSpots = [
      for (var i = 0; i < last7Analytics.length; i++)
        if (last7Analytics[i].estimatedTdeeKcal > 0)
          FlSpot(i.toDouble(), last7Analytics[i].estimatedTdeeKcal),
    ];
    final currentTdeeKcal =
        (last7Analytics.isNotEmpty && last7Analytics.last.estimatedTdeeKcal > 0)
            ? last7Analytics.last.estimatedTdeeKcal
            : data.profile.currentTdeeKcal;

    final weightSpots = <FlSpot>[];
    final weightScaleSpots = <FlSpot>[];
    for (var i = 0; i < last7Analytics.length; i++) {
      final trend = last7Analytics[i].trendWeightKg;
      final scale = last7Analytics[i].scaleWeightKg ?? last7Analytics[i].weightKg;
      if (trend != null) {
        weightSpots.add(FlSpot(i.toDouble(), trend));
      }
      if (scale != null) {
        weightScaleSpots.add(FlSpot(i.toDouble(), scale));
      }
    }

    final latestWeight = data.latestWeight;
    final latestTrend = latestWeight != null
        ? (latestWeight.trendWeightKg ?? latestWeight.weightKg)
        : null;

    // Goal Progress insight card aligned directly with GoalProgressDetailView.
    final goalType = data.profile.goalType;
    final targetWeight = data.profile.targetWeightKg;
    final double goalProgressRatio;
    final String goalProgressSubtitle;
    final String goalProgressValue;

    if (targetWeight == null) {
      goalProgressRatio = 0.0;
      goalProgressSubtitle =
          goalType == 'maintain' ? 'Zone ±0,5 kg' : 'Objectif de poids';
      goalProgressValue = 'Non défini';
    } else if (goalType == 'maintain') {
      final nowLocal = DateTime.now();
      final cutoff14 = DateTime(nowLocal.year, nowLocal.month, nowLocal.day - 13);
      final weights14ByDay = <String, double>{};
      for (final w in data.weights) {
        final local = w.measuredAt.toLocal();
        final dayOnly = DateTime(local.year, local.month, local.day);
        if (!dayOnly.isBefore(cutoff14)) {
          weights14ByDay[_dateKey(dayOnly)] = w.trendWeightKg ?? w.weightKg;
        }
      }
      goalProgressSubtitle = 'Zone ±0,5 kg (14j)';
      if (weights14ByDay.isNotEmpty) {
        final inZone = weights14ByDay.values
            .where((v) => (v - targetWeight).abs() <= 0.5)
            .length;
        final pct = (inZone / weights14ByDay.length) * 100.0;
        goalProgressRatio = (pct / 100.0).clamp(0.0, 1.0);
        goalProgressValue = '${pct.round()} %';
      } else if (latestTrend != null) {
        final diff = latestTrend - targetWeight;
        final sign = diff > 0 ? '+' : '';
        goalProgressRatio = (diff.abs() <= 0.5) ? 1.0 : 0.4;
        goalProgressValue =
            '$sign${diff.toStringAsFixed(1).replaceAll('.', ',')} kg';
      } else {
        goalProgressRatio = 0.0;
        goalProgressValue = '--';
      }
    } else {
      goalProgressSubtitle =
          'Vers ${targetWeight.toStringAsFixed(1).replaceAll('.', ',')} kg';
      if (latestTrend != null) {
        final isReached = (goalType == 'lose' && latestTrend <= targetWeight) ||
            (goalType == 'gain' && latestTrend >= targetWeight);
        if (isReached) {
          goalProgressRatio = 1.0;
          goalProgressValue = '100 %';
        } else {
          final startW = data.profile.goalStartWeightKg ??
              (data.weights.isNotEmpty
                  ? (data.weights.first.trendWeightKg ??
                      data.weights.first.weightKg)
                  : latestTrend);
          final totalSpan = (targetWeight - startW).abs();
          if (totalSpan > 0.1) {
            final progressed = goalType == 'lose'
                ? (startW - latestTrend)
                : (latestTrend - startW);
            final pct = ((progressed / totalSpan) * 100.0).clamp(0.0, 100.0);
            goalProgressRatio = pct / 100.0;
            goalProgressValue = '${pct.round()} %';
          } else {
            goalProgressRatio = 0.0;
            goalProgressValue = '0 %';
          }
        }
      } else {
        goalProgressRatio = 0.0;
        goalProgressValue = '-- %';
      }
    }

    final fatEntries = data.weights
        .where((w) => w.bodyFatPct != null)
        .toList();
    final hasFat = fatEntries.isNotEmpty;
    final fatOrRawTitle = hasFat ? 'Masse grasse' : 'Poids brut';
    final fatOrRawValue = hasFat
        ? '${fatEntries.last.bodyFatPct!.toStringAsFixed(1).replaceAll('.', ',')} %'
        : (latestWeight != null
            ? '${latestWeight.weightKg.toStringAsFixed(1).replaceAll('.', ',')} kg'
            : '--');

    final today = DateTime.now();
    final todayDate = DateTime(today.year, today.month, today.day);
    final last7Start = todayDate.subtract(const Duration(days: 6));

    final fatOrRawSpots = <FlSpot>[];
    if (hasFat) {
      final fatByDay = <int, double>{};
      for (final w in fatEntries) {
        final d = w.measuredAt.toLocal();
        final dayOnly = DateTime(d.year, d.month, d.day);
        final idx = dayOnly.difference(last7Start).inDays;
        if (idx >= 0 && idx < 7 && w.bodyFatPct != null) {
          fatByDay[idx] = w.bodyFatPct!;
        }
      }
      final sorted = fatByDay.keys.toList()..sort();
      for (final i in sorted) {
        fatOrRawSpots.add(FlSpot(i.toDouble(), fatByDay[i]!));
      }
    } else {
      final rawByDay = <int, double>{};
      for (final w in data.weights) {
        final d = w.measuredAt.toLocal();
        final dayOnly = DateTime(d.year, d.month, d.day);
        final idx = dayOnly.difference(last7Start).inDays;
        if (idx >= 0 && idx < 7) {
          rawByDay[idx] = w.weightKg;
        }
      }
      final sorted = rawByDay.keys.toList()..sort();
      for (final i in sorted) {
        fatOrRawSpots.add(FlSpot(i.toDouble(), rawByDay[i]!));
      }
    }
    final weightByKey = <String, WeightEntryModel>{};
    for (final w in data.weights) {
      weightByKey[_dateKey(w.measuredAt.toLocal())] = w;
    }
    final weightDaysSet = weightByKey.keys.toSet();

    final logSummaryByKey = <String, DaySummaryModel>{};
    for (final s in data.logsSummary) {
      if (s.entriesCount > 0) {
        logSummaryByKey[_dateKey(s.date)] = s;
      }
    }
    final logDaysSet = logSummaryByKey.keys.toSet();

    final last30Dates = List.generate(
      30,
      (i) => todayDate.subtract(Duration(days: 29 - i)),
    );
    final last30Keys = last30Dates.map(_dateKey).toList();
    final last7Keys = last30Keys.sublist(23);
    final weightThisWeek = last7Keys.where(weightDaysSet.contains).length;
    final logsThisWeek = last7Keys.where(logDaysSet.contains).length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        0,
        4,
        0,
        kMainShellSearchBarListBottomPadding,
      ),
      children: [
        SoftFadeIn(
          child: _NutritionCarousel(
            dayLogs: data.dayLogs,
            weeklyNutrition: data.weeklyNutrition,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 14),
              const Text(
                'Insights & Analyses',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: FadeSlideIn(
                        delayMs: 0,
                        offsetY: 16,
                        duration: const Duration(milliseconds: 340),
                        child: _InsightSparkCard(
                          title: 'Dépense (TDEE)',
                          subtitle: '7 derniers jours',
                          value: '${currentTdeeKcal.round()} kcal',
                          color: AppColors.expenditure,
                          spots: tdeeSpots,
                          onTap: () => onOpenMetric(MetricCategory.expenditure),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FadeSlideIn(
                        delayMs: 55,
                        offsetY: 16,
                        duration: const Duration(milliseconds: 340),
                        child: _GoalProgressInsightCard(
                          subtitle: goalProgressSubtitle,
                          progressRatio: goalProgressRatio,
                          valueText: goalProgressValue,
                          onTap: () =>
                              onOpenMetric(MetricCategory.goalProgress),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: FadeSlideIn(
                        delayMs: 110,
                        offsetY: 16,
                        duration: const Duration(milliseconds: 340),
                        child: _InsightSparkCard(
                          title: 'Tendance de poids',
                          subtitle: '7 derniers jours',
                          value: latestTrend != null
                              ? '${latestTrend.toStringAsFixed(2).replaceAll('.', ',')} kg'
                              : '-- kg',
                          color: AppColors.weight,
                          spots: weightSpots,
                          scatterSpots: weightScaleSpots,
                          curved: true,
                          showAreaGradient: true,
                          onTap: () =>
                              onOpenMetric(MetricCategory.weightTrend),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FadeSlideIn(
                        delayMs: 165,
                        offsetY: 16,
                        duration: const Duration(milliseconds: 340),
                        child: _InsightSparkCard(
                          title: fatOrRawTitle,
                          subtitle: '7 derniers jours',
                          value: fatOrRawValue,
                          color: AppColors.bodyFat,
                          spots: fatOrRawSpots,
                          onTap: () => onOpenMetric(
                            hasFat
                                ? MetricCategory.bodyFat
                                : MetricCategory.weightTrend,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              const Text(
                'Habitudes',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: FadeSlideIn(
                      delayMs: 185,
                      offsetY: 16,
                      duration: const Duration(milliseconds: 340),
                      child: _HabitHeatmapCard(
                        title: 'Pesées',
                        subtitle: '30 derniers jours',
                        keys: last30Keys,
                        activeKeys: weightDaysSet,
                        activeColor: AppColors.carbs,
                        weekCount: weightThisWeek,
                        onTap: () => onOpenMetric(MetricCategory.weightHabits),
                        onCellTap: (idx) {
                          final key = last30Keys[idx];
                          final entry = weightByKey[key];
                          if (entry != null) {
                            showWeightHabitDetailSheet(
                              context,
                              date: last30Dates[idx],
                              entry: entry,
                            );
                          }
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FadeSlideIn(
                      delayMs: 240,
                      offsetY: 16,
                      duration: const Duration(milliseconds: 340),
                      child: _HabitHeatmapCard(
                        title: 'Journal alimentaire',
                        subtitle: '30 derniers jours',
                        keys: last30Keys,
                        activeKeys: logDaysSet,
                        activeColor: AppColors.calories,
                        weekCount: logsThisWeek,
                        onTap: () => onOpenMetric(MetricCategory.foodHabits),
                        onCellTap: (idx) {
                          final key = last30Keys[idx];
                          final summary = logSummaryByKey[key];
                          if (summary != null) {
                            showFoodHabitDetailSheet(
                              context,
                              date: last30Dates[idx],
                              summary: summary,
                              targets: data.dayLogs.targets,
                            );
                          }
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _dateKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

class _NutritionCarousel extends StatefulWidget {
  const _NutritionCarousel({
    required this.dayLogs,
    required this.weeklyNutrition,
  });

  final DayLogsModel dayLogs;
  final WeeklyNutritionModel weeklyNutrition;

  @override
  State<_NutritionCarousel> createState() => _NutritionCarouselState();
}

class _NutritionCarouselState extends State<_NutritionCarousel> {
  static const double _cardHeight = 352.0;

  late final PageController _pageController;
  int _currentPage = 0;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goToPage(int index) {
    if (_currentPage == index) return;
    HapticFeedback.selectionClick();
    _pageController.animateToPage(
      index,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: _cardHeight,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(
              dragDevices: const {
                PointerDeviceKind.touch,
                PointerDeviceKind.mouse,
                PointerDeviceKind.trackpad,
              },
            ),
            child: PageView(
              controller: _pageController,
              onPageChanged: (idx) {
                if (_currentPage != idx) {
                  setState(() => _currentPage = idx);
                }
              },
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: MacroRingsCard(
                    totals: widget.dayLogs.totals,
                    targets: widget.dayLogs.targets,
                    remaining: widget.dayLogs.remaining,
                    fillHeight: true,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: WeeklyNutritionCard(
                    weekly: widget.weeklyNutrition,
                    fillHeight: true,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < 2; i++)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _goToPage(i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 6,
                  ),
                  child: AnimatedContainer(
                    duration: disableAnimations
                        ? Duration.zero
                        : const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    width: _currentPage == i ? 16 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: _currentPage == i
                          ? const Color(0xFFF8FAFC)
                          : Colors.white24,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _InsightSparkCard extends StatelessWidget {
  const _InsightSparkCard({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.color,
    required this.spots,
    this.scatterSpots,
    this.curved = false,
    this.showAreaGradient = false,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String value;
  final Color color;
  final List<FlSpot> spots;
  final List<FlSpot>? scatterSpots;
  final bool curved;
  final bool showAreaGradient;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ys = <double>[
      ...spots.map((s) => s.y),
      if (scatterSpots != null) ...scatterSpots!.map((s) => s.y),
    ];
    final span = ys.length >= 2
        ? (ys.reduce(math.max) - ys.reduce(math.min))
        : 1.0;
    final pad = curved ? math.max(0.35, span * 0.25) : 1.0;
    final minY = ys.isEmpty ? 0.0 : ys.reduce(math.min) - pad;
    final maxY = ys.isEmpty ? 10.0 : ys.reduce(math.max) + pad;

    return PressableScale(
      onTap: onTap,
      scale: 0.96,
      haptic: true,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        decoration: AppTheme.matteCardDecoration(),
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            Text(
              subtitle,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 36,
              child: spots.length < 2
                  ? const Center(
                      child: Text(
                        'Pas encore assez de données',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                      ),
                    )
                  : RepaintBoundary(
                      child: LineChart(
                        LineChartData(
                          minX: 0,
                          maxX: 6,
                          minY: minY,
                          maxY: maxY,
                          gridData: const FlGridData(show: false),
                          titlesData: const FlTitlesData(show: false),
                          borderData: FlBorderData(show: false),
                          lineTouchData: const LineTouchData(enabled: false),
                          lineBarsData: [
                            LineChartBarData(
                              spots: spots,
                              isCurved: curved,
                              curveSmoothness: 0.35,
                              preventCurveOverShooting: true,
                              isStrokeCapRound: true,
                              color: color,
                              barWidth: curved ? 2.4 : 2.2,
                              dotData: FlDotData(
                                show: !curved,
                                getDotPainter: (_, __, ___, ____) =>
                                    FlDotCirclePainter(
                                  radius: 2.8,
                                  color: AppColors.surface,
                                  strokeWidth: 1.8,
                                  strokeColor: color,
                                ),
                              ),
                              belowBarData: showAreaGradient
                                  ? BarAreaData(
                                      show: true,
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          color.withValues(alpha: 0.20),
                                          color.withValues(alpha: 0.0),
                                        ],
                                      ),
                                    )
                                  : BarAreaData(show: false),
                            ),
                            if (scatterSpots != null && scatterSpots!.isNotEmpty)
                              LineChartBarData(
                                spots: scatterSpots!,
                                isCurved: false,
                                color: Colors.transparent,
                                barWidth: 0,
                                dotData: FlDotData(
                                  show: true,
                                  getDotPainter: (_, __, ___, ____) =>
                                      FlDotCirclePainter(
                                    radius: 2.1,
                                    color: AppColors.textPrimary
                                        .withValues(alpha: 0.48),
                                    strokeWidth: 0.8,
                                    strokeColor: color.withValues(alpha: 0.65),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: 10),
            const Divider(),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  value,
                  style: AppTheme.numericStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Icon(
                  LucideIcons.chevronRight,
                  size: 16,
                  color: AppColors.textMuted,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _GoalProgressInsightCard extends StatelessWidget {
  const _GoalProgressInsightCard({
    required this.subtitle,
    required this.progressRatio,
    required this.valueText,
    required this.onTap,
  });

  final String subtitle;
  final double progressRatio;
  final String valueText;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ratio = progressRatio.clamp(0.0, 1.0);
    return PressableScale(
      onTap: onTap,
      scale: 0.96,
      haptic: true,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        decoration: AppTheme.matteCardDecoration(),
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Progression objectif',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 36,
              child: Center(
                child: AnimatedMacroBar(
                  value: ratio,
                  begin: 0.0,
                  minHeight: 8,
                  duration: const Duration(milliseconds: 650),
                  curve: Curves.easeOutQuart,
                  backgroundColor: AppColors.surfaceElevated,
                  color: AppColors.carbs,
                ),
              ),
            ),
            const SizedBox(height: 10),
            const Divider(),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  valueText,
                  style: AppTheme.numericStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Icon(
                  LucideIcons.chevronRight,
                  size: 16,
                  color: AppColors.textMuted,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _HabitHeatmapCard extends StatelessWidget {
  const _HabitHeatmapCard({
    required this.title,
    required this.subtitle,
    required this.keys,
    required this.activeKeys,
    required this.activeColor,
    required this.weekCount,
    required this.onTap,
    required this.onCellTap,
  });

  final String title;
  final String subtitle;
  final List<String> keys;
  final Set<String> activeKeys;
  final Color activeColor;
  final int weekCount;
  final VoidCallback onTap;
  final ValueChanged<int> onCellTap;

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: onTap,
      scale: 0.96,
      haptic: true,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        decoration: AppTheme.matteCardDecoration(),
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            Text(
              subtitle,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 10,
                crossAxisSpacing: 4,
                mainAxisSpacing: 4,
              ),
              itemCount: keys.length,
              itemBuilder: (_, idx) {
                final active = activeKeys.contains(keys[idx]);
                final cell = Container(
                  decoration: BoxDecoration(
                    color: active ? activeColor : AppColors.border,
                    borderRadius: BorderRadius.circular(3),
                  ),
                );
                if (!active) return cell;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onCellTap(idx),
                  child: cell,
                );
              },
            ),
            const SizedBox(height: 12),
            const Divider(),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '$weekCount/7 cette semaine',
                  style: AppTheme.numericStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Icon(
                  LucideIcons.chevronRight,
                  size: 16,
                  color: AppColors.textMuted,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DashboardCheckinPill extends StatelessWidget {
  const _DashboardCheckinPill({
    required this.isReady,
    required this.label,
    required this.onTap,
  });

  final bool isReady;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: PressableScale(
        onTap: onTap,
        scale: 0.95,
        haptic: true,
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 10.5, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            gradient: isReady
                ? LinearGradient(
                    colors: [
                      AppColors.calories.withValues(alpha: 0.22),
                      const Color(0xFF818CF8).withValues(alpha: 0.20),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  )
                : null,
            color: isReady ? null : AppColors.surface,
            border: Border.all(
              color: isReady
                  ? AppColors.calories.withValues(alpha: 0.52)
                  : Colors.white.withValues(alpha: 0.09),
              width: 1,
            ),
            boxShadow: isReady
                ? [
                    BoxShadow(
                      color: AppColors.calories.withValues(alpha: 0.16),
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!isReady) ...[
                Container(
                  width: 5.5,
                  height: 5.5,
                  decoration: BoxDecoration(
                    color: AppColors.calories.withValues(alpha: 0.7),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: AppTheme.numericStyle(
                  fontSize: 11.5,
                  fontWeight: isReady ? FontWeight.w700 : FontWeight.w600,
                  color: isReady
                      ? const Color(0xFFE0F2FE)
                      : AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
