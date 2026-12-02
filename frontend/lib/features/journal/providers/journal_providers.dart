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

/// Canonical `YYYY-MM-DD` cache key for the Monday of the ISO week containing [date].
String journalWeekKey(DateTime date) => journalDateKey(journalWeekMonday(date));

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
      ref.invalidate(
        journalWeekLoggedDaysProvider(
          journalWeekKey(parseJournalDateKey(arg)),
        ),
      );
      ref.invalidate(dashboardProvider);
      return null;
    } catch (e) {
      state = AsyncData(current);
      ref.invalidateSelf();
      return 'Impossible de supprimer : $e';
    }
  }

  /// Recreates a previously deleted food log identically via `POST /api/v1/logs`
  /// (never re-sharing with the household) and refreshes Journal & Dashboard.
  Future<String?> restoreDeletedLog(FoodLogItemModel snapshot) async {
    try {
      final restored =
          await ref.read(journalRepositoryProvider).restoreLog(snapshot);
      final current = state.valueOrNull;
      if (current != null) {
        final updatedEntries = <FoodLogItemModel>[
          ...current.entries,
          restored,
        ]..sort((a, b) => a.loggedTime.compareTo(b.loggedTime));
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
      } else {
        ref.invalidateSelf();
      }
      ref.invalidate(
        journalWeekLoggedDaysProvider(
          journalWeekKey(parseJournalDateKey(arg)),
        ),
      );
      ref.invalidate(dashboardProvider);
      return null;
    } catch (e) {
      ref.invalidateSelf();
      return 'Impossible de restaurer : $e';
    }
  }
}

/// Family provider caching each journal day independently by `YYYY-MM-DD`.
final journalDayByDateProvider =
    AsyncNotifierProvider.family<JournalDayByDateNotifier, DayLogsModel, String>(
  JournalDayByDateNotifier.new,
);

/// Cached per-week set of `YYYY-MM-DD` keys that have logged entries,
/// keyed by the Monday `YYYY-MM-DD` (`weekStartKey`). Kept alive in memory
/// across week swipes and invalidated only on mutations or explicit refresh.
final journalWeekLoggedDaysProvider =
    FutureProvider.family<Set<String>, String>((ref, weekStartKey) async {
  final monday = parseJournalDateKey(weekStartKey);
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

/// Silently ensures logged-day indicators for the week of [monday] are cached.
void _ensureWeekPrefetched(WidgetRef ref, DateTime monday) {
  final key = journalWeekKey(monday);
  final provider = journalWeekLoggedDaysProvider(key);
  final current = ref.read(provider);
  if (current.hasError && !current.isLoading) {
    ref.invalidate(provider);
    ref.read(provider);
  }
}

/// Silently prefetches logged-day indicators for `W`, `W - 1`, and `W + 1`
/// so neighboring week pills arrive already styled with zero pop-in.
void prefetchJournalWeeks(WidgetRef ref, DateTime anyDateInWeek) {
  final monday = journalWeekMonday(anyDateInWeek);
  _ensureWeekPrefetched(ref, monday);
  _ensureWeekPrefetched(ref, journalAddDays(monday, -7));
  _ensureWeekPrefetched(ref, journalAddDays(monday, 7));
}

/// Silently prefetches `D-1`, `D+1` immediately, `W-1`, `W`, `W+1` week indicators,
/// then `D-2`, `D+2` shortly after.
void prefetchJournalNeighbors(
  WidgetRef ref,
  DateTime centerDate, {
  bool Function()? isStillRelevant,
}) {
  final norm = normalizeJournalDate(centerDate);

  // Immediate day neighbors first so any finger touch starts with warm data.
  _ensureDayPrefetched(ref, journalAddDays(norm, -1));
  _ensureDayPrefetched(ref, journalAddDays(norm, 1));

  // Always warm current week + previous and next week indicators (zero pop-in).
  prefetchJournalWeeks(ref, norm);

  // Secondary day neighbors (D-2, D+2) slightly staggered so immediate neighbors win bandwidth.
  Future<void>.delayed(const Duration(milliseconds: 90), () {
    if (isStillRelevant != null && !isStillRelevant()) return;
    _ensureDayPrefetched(ref, journalAddDays(norm, -2));
    _ensureDayPrefetched(ref, journalAddDays(norm, 2));
  });
}
