import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/profile/data/profile_repository.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';

class FullMetricContext {
  const FullMetricContext({
    required this.points,
    required this.allWeights,
    required this.profile,
    required this.preview,
    this.tdeeDeltas = const {},
    this.weightTrendDeltas = const {},
    this.algorithmStatus,
    this.validNutritionDays21d,
    this.windowDays,
    this.weightsInWindowCount,
    this.weightTrendMode = 'v2',
    this.weightTrendUseGoal = false,
  });

  final List<AnalyticsPointModel> points;
  final List<WeightEntryModel> allWeights;
  final UserProfileModel profile;
  final CheckinPreviewModel preview;
  final Map<int, double?> tdeeDeltas;
  final Map<int, double?> weightTrendDeltas;
  final String? algorithmStatus;
  final int? validNutritionDays21d;
  final int? windowDays;
  final int? weightsInWindowCount;
  final String weightTrendMode;
  final bool weightTrendUseGoal;
}

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

DateTime _addDays(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

int _utcDaysBetween(DateTime from, DateTime to) {
  final utcFrom = DateTime.utc(from.year, from.month, from.day);
  final utcTo = DateTime.utc(to.year, to.month, to.day);
  return utcTo.difference(utcFrom).inDays;
}

String _dateKey(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

final fullMetricContextProvider = FutureProvider<FullMetricContext>((ref) async {
  final dashRepo = ref.watch(dashboardRepositoryProvider);
  final profileRepo = ref.watch(profileRepositoryProvider);

  final results = await Future.wait<dynamic>([
    dashRepo.fetchFullAnalyticsBundle(),
    dashRepo.fetchWeights(),
    profileRepo.fetchProfile(),
    dashRepo.fetchCheckinPreview(),
  ]);

  final today = _dateOnly(DateTime.now());
  final bundle = results[0] as AnalyticsBundleModel;
  final rawPoints =
      bundle.points.where((p) => !_dateOnly(p.date).isAfter(today)).toList();
  final allWeights = (results[1] as List<WeightEntryModel>)
      .where((w) => !_dateOnly(w.measuredAt.toLocal()).isAfter(today))
      .toList();
  final profile = results[2] as UserProfileModel;
  final preview = results[3] as CheckinPreviewModel;

  // Ensure the timeline covers the earliest weigh-in without leaking current target backward.
  final mergedPoints = _mergeWithEarlierWeights(
    rawPoints: rawPoints,
    allWeights: allWeights,
    fallbackTdee: profile.initialTdeeKcal > 0
        ? profile.initialTdeeKcal
        : profile.currentTdeeKcal,
  );

  // Also ensure profileProvider stays warm.
  ref.watch(profileProvider);

  return FullMetricContext(
    points: mergedPoints,
    allWeights: allWeights,
    profile: profile,
    preview: preview,
    tdeeDeltas: bundle.tdeeDeltas,
    weightTrendDeltas: bundle.weightTrendDeltas,
    algorithmStatus: bundle.algorithmStatus ?? preview.algorithmStatus,
    validNutritionDays21d:
        bundle.validNutritionDays21d ?? preview.validNutritionDays21d,
    windowDays: bundle.windowDays ?? preview.windowDays,
    weightsInWindowCount:
        bundle.weightsInWindowCount ?? preview.weightsInWindowCount,
    weightTrendMode: bundle.weightTrendMode,
    weightTrendUseGoal: bundle.weightTrendUseGoal,
  );
});

List<AnalyticsPointModel> _mergeWithEarlierWeights({
  required List<AnalyticsPointModel> rawPoints,
  required List<WeightEntryModel> allWeights,
  required double fallbackTdee,
}) {
  if (allWeights.isEmpty) return rawPoints;

  final weightByDay = <String, WeightEntryModel>{};
  DateTime earliestWeight = _dateOnly(allWeights.first.measuredAt.toLocal());
  for (final w in allWeights) {
    final local = _dateOnly(w.measuredAt.toLocal());
    if (local.isBefore(earliestWeight)) earliestWeight = local;
    weightByDay[_dateKey(local)] = w;
  }

  if (rawPoints.isEmpty) {
    final today = _dateOnly(DateTime.now());
    final span = _utcDaysBetween(earliestWeight, today) + 1;
    final count = span < 7 ? 7 : span;
    return List.generate(count, (i) {
      final d = _addDays(today, -(count - 1 - i));
      final w = weightByDay[_dateKey(d)];
      return AnalyticsPointModel(
        date: d,
        intakeKcal: 0,
        targetKcal: null,
        weightKg: w?.weightKg,
        trendWeightKg: w?.trendWeightKg,
        estimatedTdeeKcal: fallbackTdee,
      );
    });
  }

  final firstAnalyticsDay = _dateOnly(rawPoints.first.date);
  if (!earliestWeight.isBefore(firstAnalyticsDay)) {
    return rawPoints;
  }

  final extraDays = _utcDaysBetween(earliestWeight, firstAnalyticsDay);
  final prefix = List.generate(extraDays, (i) {
    final d = _addDays(earliestWeight, i);
    final w = weightByDay[_dateKey(d)];
    return AnalyticsPointModel(
      date: d,
      intakeKcal: 0,
      targetKcal: null,
      weightKg: w?.weightKg,
      trendWeightKg: w?.trendWeightKg,
      estimatedTdeeKcal: rawPoints.first.estimatedTdeeKcal > 0
          ? rawPoints.first.estimatedTdeeKcal
          : fallbackTdee,
    );
  });

  return [...prefix, ...rawPoints];
}
