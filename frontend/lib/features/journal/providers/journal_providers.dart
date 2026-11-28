import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/dashboard/providers/dashboard_provider.dart';
import 'package:malvifactor/features/journal/data/journal_repository.dart';

/// Normalizes a [DateTime] to local midnight (00:00:00).
DateTime normalizeJournalDate(DateTime date) =>
    DateTime(date.year, date.month, date.day);

/// DST-safe day addition returning local midnight.
DateTime journalAddDays(DateTime date, int days) =>
    DateTime(date.year, date.month, date.day + days);

/// DST-safe exact integer day difference (`to - from`).
int journalDaysBetween(DateTime from, DateTime to) {
  final utcFrom = DateTime.utc(from.year, from.month, from.day);
  final utcTo = DateTime.utc(to.year, to.month, to.day);
  return utcTo.difference(utcFrom).inDays;
}

/// Canonical `YYYY-MM-DD` cache key for a calendar day.
String journalDateKey(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Parses a canonical `YYYY-MM-DD` key back to local midnight.
DateTime parseJournalDateKey(String key) {
  final parts = key.split('-');
  return DateTime(
    int.parse(parts[0]),
    int.parse(parts[1]),
    int.parse(parts[2]),
  );
}

/// Monday of the ISO week containing [date], at local midnight.
DateTime journalWeekMonday(DateTime date) {
  final norm = normalizeJournalDate(date);
  return journalAddDays(norm, -(norm.weekday - 1));
}

/// Currently selected calendar day in the Journal.
final journalDateProvider = StateProvider<DateTime>(
  (ref) => normalizeJournalDate(DateTime.now()),
);

/// Per-date cached day logs notifier keyed by normalized `YYYY-MM-DD`.
/// Kept alive in memory across swipes; invalidated only on mutations or refresh.
class JournalDayByDateNotifier
    extends FamilyAsyncNotifier<DayLogsModel, String> {
  @override
  Future<DayLogsModel> build(String arg) async {
    final date = parseJournalDateKey(arg);
    return ref.watch(dashboardRepositoryProvider).fetchDayLogs(date);
  }

  Future<String?> optimisticDelete(String logId) =>
      optimisticBatchDelete({logId});

  Future<String?> optimisticBatchDelete(Set<String> logIds) async {
    final current = state.valueOrNull;
    if (current == null || logIds.isEmpty) return null;

    final updatedEntries =
        current.entries.where((entry) => !logIds.contains(entry.id)).toList();

    final newTotals = MacroSummaryModel(
      kcal: updatedEntries.fold<double>(0, (s, e) => s + e.kcal),
      proteinG: updatedEntries.fold<double>(0, (s, e) => s + e.proteinG),
      fatG: updatedEntries.fold<double>(0, (s, e) => s + e.fatG),
      carbsG: updatedEntries.fold<double>(0, (s, e) => s + e.carbsG),
    );
    final newRemaining = MacroSummaryModel(
      kcal: current.targets.kcal - newTotals.kcal,
      proteinG: current.targets.proteinG - newTotals.proteinG,
      fatG: current.targets.fatG - newTotals.fatG,
      carbsG: current.targets.carbsG - newTotals.carbsG,
    );

    state = AsyncData(
      DayLogsModel(
        date: current.date,
        entries: updatedEntries,
        totals: newTotals,
        targets: current.targets,
        remaining: newRemaining,
      ),
    );

    try {
      final repo = ref.read(journalRepositoryProvider);
      if (logIds.length == 1) {
        await repo.deleteLog(logIds.first);
      } else {
        await repo.batchDeleteLogs(logIds.toList());
      }
      ref.invalidate(dashboardProvider);
      return null;
    } catch (e) {
      state = AsyncData(current);
      ref.invalidateSelf();
      return 'Impossible de supprimer : $e';
    }
  }
}

/// Family provider caching each journal day independently by `YYYY-MM-DD`.
final journalDayByDateProvider =
    AsyncNotifierProvider.family<JournalDayByDateNotifier, DayLogsModel, String>(
  JournalDayByDateNotifier.new,
);

/// Returns YYYY-MM-DD keys of days in the week starting at [monday] that have logged entries.
final journalWeekLoggedDaysProvider =
    FutureProvider.family<Set<String>, DateTime>((ref, monday) async {
  // Re-evaluate automatically whenever dashboard data is invalidated after log mutations.
  ref.watch(dashboardProvider);
  final sunday = journalAddDays(monday, 6);
  final summary = await ref
      .watch(dashboardRepositoryProvider)
      .fetchLogsSummary(monday, sunday);
  return {
    for (final s in summary)
      if (s.entriesCount > 0) journalDateKey(s.date),
  };
});

/// Silently ensures [date] is loaded in [journalDayByDateProvider].
/// Retries automatically if a previous fetch failed.
void _ensureDayPrefetched(WidgetRef ref, DateTime date) {
  final key = journalDateKey(date);
  final provider = journalDayByDateProvider(key);
  final current = ref.read(provider);
  if (current.hasError && !current.isLoading) {
    ref.invalidate(provider);
    ref.read(provider);
  }
}

/// Silently prefetches `D-1`, `D+1` immediately, then `D-2`, `D+2` shortly after,
/// plus neighboring week logged-day outlines when near a week boundary.
void prefetchJournalNeighbors(
  WidgetRef ref,
  DateTime centerDate, {
  bool Function()? isStillRelevant,
}) {
  final norm = normalizeJournalDate(centerDate);

  // Immediate neighbors first so any finger touch starts with warm data.
  _ensureDayPrefetched(ref, journalAddDays(norm, -1));
  _ensureDayPrefetched(ref, journalAddDays(norm, 1));

  // Ensure current week and adjacent week near Monday/Sunday boundaries are warm.
  final currentMonday = journalWeekMonday(norm);
  ref.read(journalWeekLoggedDaysProvider(currentMonday));
  if (norm.weekday <= 2) {
    ref.read(
      journalWeekLoggedDaysProvider(journalAddDays(currentMonday, -7)),
    );
  } else if (norm.weekday >= 6) {
    ref.read(
      journalWeekLoggedDaysProvider(journalAddDays(currentMonday, 7)),
    );
  }

  // Secondary neighbors (D-2, D+2) slightly staggered so immediate neighbors win bandwidth.
  Future<void>.delayed(const Duration(milliseconds: 90), () {
    if (isStillRelevant != null && !isStillRelevant()) return;
    _ensureDayPrefetched(ref, journalAddDays(norm, -2));
    _ensureDayPrefetched(ref, journalAddDays(norm, 2));
  });
}
