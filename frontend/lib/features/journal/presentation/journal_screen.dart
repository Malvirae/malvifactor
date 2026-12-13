import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/utils/number_parsing.dart';
import 'package:malvifactor/core/widgets/food_category_avatar.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/dashboard/data/dashboard_repository.dart';
import 'package:malvifactor/features/dashboard/providers/dashboard_provider.dart';
import 'package:malvifactor/features/food_logger/data/food_repository.dart';
import 'package:malvifactor/features/food_logger/presentation/food_logger_sheet.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/food_search_widgets.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/household_share_pill.dart';
import 'package:malvifactor/features/food_logger/presentation/widgets/recipe_portion_input.dart';
import 'package:malvifactor/features/food_logger/providers/food_basket_provider.dart';
import 'package:malvifactor/features/journal/data/journal_repository.dart';
import 'package:malvifactor/features/journal/providers/journal_providers.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';
import 'package:malvifactor/shared/widgets/main_shell.dart';
import 'package:malvifactor/shared/widgets/week_date_strip.dart';

export 'package:malvifactor/features/journal/providers/journal_providers.dart';

/// Formats the dark 6-second Undo SnackBar label after deleting a Journal food log
/// (e.g. `Cookie Té Salé (470 kcal) supprimé`).
String formatDeletedLogSnackBarText(FoodLogItemModel item) {
  return '${item.displayName} (${item.kcal.round()} kcal) supprimé';
}

enum BatchActionType { copy, move }

class JournalScreen extends ConsumerStatefulWidget {
  const JournalScreen({super.key});

  @override
  ConsumerState<JournalScreen> createState() => _JournalScreenState();
}

class _JournalScreenState extends ConsumerState<JournalScreen> {
  static const int _kInitialPage = 10000;
  static const int _kInitialWeekPage = 5000;

  late final DateTime _anchorDate;
  late final DateTime _anchorWeekMonday;
  late final PageController _dayPageController;
  late final PageController _weekPageController;
  late int _displayedPage;
  late int _displayedWeekPage;
  int _dateSlideDirection = 1;

  bool _isSyncingPageControllers = false;
  int? _programmaticDayTargetPage;
  int? _programmaticWeekTargetPage;

  final Set<String> _selectedIds = {};
  BatchActionType? _pendingBatchAction;
  List<String> _pendingLogIds = [];
  DateTime? _pendingSourceDate;

  DayLogsModel? _lastKnownHeaderDay;
  final ValueNotifier<double> _sharedScrollOffset = ValueNotifier<double>(0.0);
  bool _hasUserScrolledVertically = false;

  @override
  void initState() {
    super.initState();
    _anchorDate = normalizeJournalDate(DateTime.now());
    _anchorWeekMonday = journalWeekMonday(_anchorDate);
    final initialDate = normalizeJournalDate(ref.read(journalDateProvider));
    _displayedPage = _pageForDate(initialDate);
    _displayedWeekPage = _weekPageForDate(initialDate);

    _dayPageController = PageController(initialPage: _displayedPage);
    _weekPageController = PageController(initialPage: _displayedWeekPage);
    _dayPageController.addListener(_onDayPageScroll);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _schedulePrefetch(initialDate);
    });
  }

  @override
  void dispose() {
    _dayPageController.removeListener(_onDayPageScroll);
    _dayPageController.dispose();
    _weekPageController.dispose();
    _sharedScrollOffset.dispose();
    super.dispose();
  }

  int _pageForDate(DateTime date) =>
      _kInitialPage + journalDaysBetween(_anchorDate, date);

  DateTime _dateForPage(int page) =>
      journalAddDays(_anchorDate, page - _kInitialPage);

  int _weekPageForDate(DateTime date) {
    final monday = journalWeekMonday(date);
    final daysDiff = journalDaysBetween(_anchorWeekMonday, monday);
    return _kInitialWeekPage + (daysDiff ~/ 7);
  }

  DateTime _mondayForWeekPage(int weekPage) =>
      journalAddDays(_anchorWeekMonday, (weekPage - _kInitialWeekPage) * 7);

  void _schedulePrefetch(DateTime centerDate) {
    final targetKey = journalDateKey(centerDate);
    prefetchJournalNeighbors(
      ref,
      centerDate,
      isStillRelevant: () =>
          mounted && journalDateKey(ref.read(journalDateProvider)) == targetKey,
    );
  }

  void _syncDayControllerTo(int targetDayPage, {required bool animate}) {
    if (!_dayPageController.hasClients) return;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (animate && !disableAnim) {
      _programmaticDayTargetPage = targetDayPage;
      _dayPageController
          .animateToPage(
            targetDayPage,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
        if (_programmaticDayTargetPage == targetDayPage) {
          _programmaticDayTargetPage = null;
        }
      });
    } else {
      _isSyncingPageControllers = true;
      _programmaticDayTargetPage = null;
      _dayPageController.jumpToPage(targetDayPage);
      _isSyncingPageControllers = false;
    }
  }

  void _syncWeekControllerTo(int targetWeekPage, {required bool animate}) {
    if (!_weekPageController.hasClients) return;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (animate && !disableAnim) {
      _programmaticWeekTargetPage = targetWeekPage;
      _weekPageController
          .animateToPage(
            targetWeekPage,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
        if (_programmaticWeekTargetPage == targetWeekPage) {
          _programmaticWeekTargetPage = null;
        }
      });
    } else {
      _isSyncingPageControllers = true;
      _programmaticWeekTargetPage = null;
      _weekPageController.jumpToPage(targetWeekPage);
      _isSyncingPageControllers = false;
    }
  }

  void _onDayPageScroll() {
    if (_isSyncingPageControllers ||
        !_dayPageController.hasClients ||
        _programmaticDayTargetPage != null) {
      return;
    }
    final rawPage = _dayPageController.page;
    if (rawPage == null) return;
    final rounded = rawPage.round();
    if (rounded == _displayedPage) return;

    _dateSlideDirection = rounded > _displayedPage ? 1 : -1;
    _displayedPage = rounded;
    final nextDate = _dateForPage(rounded);
    HapticFeedback.selectionClick();
    if (_selectedIds.isNotEmpty) {
      setState(() => _selectedIds.clear());
    }
    ref.read(journalDateProvider.notifier).state = nextDate;
    _schedulePrefetch(nextDate);

    final targetWeekPage = _weekPageForDate(nextDate);
    if (targetWeekPage != _displayedWeekPage) {
      _displayedWeekPage = targetWeekPage;
      _syncWeekControllerTo(targetWeekPage, animate: true);
    }
  }

  void _onDayPageChanged(int index) {
    if (_isSyncingPageControllers) return;
    if (_programmaticDayTargetPage != null) {
      if (index == _programmaticDayTargetPage) {
        _programmaticDayTargetPage = null;
      } else {
        return;
      }
    }
    if (index == _displayedPage) return;

    _dateSlideDirection = index > _displayedPage ? 1 : -1;
    _displayedPage = index;
    final nextDate = _dateForPage(index);
    if (_selectedIds.isNotEmpty) {
      setState(() => _selectedIds.clear());
    }
    ref.read(journalDateProvider.notifier).state = nextDate;
    _schedulePrefetch(nextDate);

    final targetWeekPage = _weekPageForDate(nextDate);
    if (targetWeekPage != _displayedWeekPage) {
      _displayedWeekPage = targetWeekPage;
      _syncWeekControllerTo(targetWeekPage, animate: true);
    }
  }

  void _onWeekPageChanged(int newWeekIndex) {
    if (_isSyncingPageControllers) return;
    if (_programmaticWeekTargetPage != null) {
      if (newWeekIndex == _programmaticWeekTargetPage) {
        _programmaticWeekTargetPage = null;
      }
      return;
    }
    if (newWeekIndex == _displayedWeekPage) return;

    _displayedWeekPage = newWeekIndex;
    final today = normalizeJournalDate(DateTime.now());
    final targetMonday = _mondayForWeekPage(newWeekIndex);
    final todayMonday = journalWeekMonday(today);
    final currentWeekday = ref.read(journalDateProvider).weekday;

    final targetDate = targetMonday == todayMonday
        ? today
        : journalAddDays(targetMonday, currentWeekday - 1);
    final targetDayPage = _pageForDate(targetDate);

    _dateSlideDirection = targetDayPage >= _displayedPage ? 1 : -1;
    _displayedPage = targetDayPage;
    HapticFeedback.selectionClick();
    if (_selectedIds.isNotEmpty) {
      setState(() => _selectedIds.clear());
    }
    ref.read(journalDateProvider.notifier).state = targetDate;

    // Jump timeline directly to the new week's day (no 7-page stutter).
    _syncDayControllerTo(targetDayPage, animate: false);
    _schedulePrefetch(targetDate);
  }

  void _navigateToDate(DateTime nextDate) {
    final normNext = normalizeJournalDate(nextDate);
    final targetDayPage = _pageForDate(normNext);
    final targetWeekPage = _weekPageForDate(normNext);
    final dayDelta = (targetDayPage - _displayedPage).abs();
    final weekDelta = (targetWeekPage - _displayedWeekPage).abs();

    if (_selectedIds.isNotEmpty) {
      setState(() => _selectedIds.clear());
    }
    if (targetDayPage != _displayedPage) {
      _dateSlideDirection = targetDayPage > _displayedPage ? 1 : -1;
    }
    _displayedPage = targetDayPage;
    _displayedWeekPage = targetWeekPage;
    ref.read(journalDateProvider.notifier).state = normNext;
    _schedulePrefetch(normNext);

    if (weekDelta > 0) {
      _syncWeekControllerTo(targetWeekPage, animate: weekDelta <= 2);
    }
    if (dayDelta > 0) {
      _syncDayControllerTo(targetDayPage, animate: dayDelta <= 7);
    }
  }

  void _toggleSelection(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  void _toggleSelectAll(List<FoodLogItemModel> entries) {
    setState(() {
      if (_selectedIds.length == entries.length) {
        _selectedIds.clear();
      } else {
        _selectedIds
          ..clear()
          ..addAll(entries.map((e) => e.id));
      }
    });
  }

  void _startPendingBatchAction(BatchActionType action) {
    if (_selectedIds.isEmpty) return;
    setState(() {
      _pendingBatchAction = action;
      _pendingLogIds = _selectedIds.toList();
      _pendingSourceDate = normalizeJournalDate(ref.read(journalDateProvider));
      _selectedIds.clear();
    });
  }

  void _cancelPendingBatchAction() {
    setState(() {
      _pendingBatchAction = null;
      _pendingLogIds = [];
      _pendingSourceDate = null;
    });
  }

  Future<void> _executePendingAtHour(DateTime targetDate, int hour) async {
    final action = _pendingBatchAction;
    final ids = List<String>.from(_pendingLogIds);
    final sourceDate = _pendingSourceDate;
    if (action == null || ids.isEmpty) return;

    final targetTime = TimeOfDay(hour: hour, minute: 0);
    setState(() {
      _pendingBatchAction = null;
      _pendingLogIds = [];
      _pendingSourceDate = null;
    });

    try {
      final repo = ref.read(journalRepositoryProvider);
      if (action == BatchActionType.copy) {
        await repo.copyLogIds(
          logIds: ids,
          targetDate: targetDate,
          targetTime: targetTime,
        );
      } else {
        await repo.moveLogIds(
          logIds: ids,
          targetDate: targetDate,
          targetTime: targetTime,
        );
      }
      ref.invalidate(journalDayByDateProvider(journalDateKey(targetDate)));
      ref.invalidate(journalWeekLoggedDaysProvider(journalWeekKey(targetDate)));
      if (action == BatchActionType.move && sourceDate != null) {
        ref.invalidate(journalDayByDateProvider(journalDateKey(sourceDate)));
        ref.invalidate(
          journalWeekLoggedDaysProvider(journalWeekKey(sourceDate)),
        );
      }
      ref.invalidate(dashboardProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            action == BatchActionType.copy
                ? '${ids.length} aliment(s) copié(s) à ${hour.toString().padLeft(2, '0')}:00.'
                : '${ids.length} aliment(s) déplacé(s) à ${hour.toString().padLeft(2, '0')}:00.',
          ),
          backgroundColor: AppColors.success,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erreur : $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _openMultiDateCopy(DateTime currentDate) async {
    final ids = _selectedIds.toList();
    if (ids.isEmpty) return;

    final selectedDates = await showDialog<Set<DateTime>>(
      context: context,
      useRootNavigator: true,
      builder: (_) => _MultiDatePickerDialog(initialMonth: currentDate),
    );
    if (selectedDates == null || selectedDates.isEmpty || !mounted) return;

    try {
      final repo = ref.read(journalRepositoryProvider);
      for (final d in selectedDates) {
        await repo.copyLogIds(
          logIds: ids,
          targetDate: d,
          targetTime: null,
        );
      }
      setState(() => _selectedIds.clear());
      for (final d in selectedDates) {
        ref.invalidate(journalDayByDateProvider(journalDateKey(d)));
        ref.invalidate(journalWeekLoggedDaysProvider(journalWeekKey(d)));
      }
      ref.invalidate(dashboardProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Copié vers ${selectedDates.length} jour(s).',
          ),
          backgroundColor: AppColors.success,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erreur lors de la copie multi-dates : $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _batchDelete(String activeDateKey) async {
    final count = _selectedIds.length;
    final confirm = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Supprimer la sélection ?'),
        content: Text(
          '$count entrée${count > 1 ? 's' : ''} seront supprimées.',
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    final idsToDelete = Set<String>.from(_selectedIds);
    setState(() => _selectedIds.clear());

    final error = await ref
        .read(journalDayByDateProvider(activeDateKey).notifier)
        .optimisticBatchDelete(idsToDelete);
    if (error != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _copyToTargetDate(
    BuildContext context,
    WidgetRef ref,
    DateTime sourceDate,
  ) async {
    final targetDate = await showDatePicker(
      context: context,
      useRootNavigator: true,
      initialDate: journalAddDays(sourceDate, 1),
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      locale: const Locale('fr', 'FR'),
    );
    if (targetDate == null || !context.mounted) return;

    try {
      await ref.read(journalRepositoryProvider).copyDay(
            sourceDate: sourceDate,
            targetDate: targetDate,
          );
      ref.invalidate(journalDayByDateProvider(journalDateKey(targetDate)));
      ref.invalidate(journalWeekLoggedDaysProvider(journalWeekKey(targetDate)));
      ref.invalidate(dashboardProvider);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Journée copiée vers le ${DateFormat('dd/MM/yyyy').format(targetDate)}.',
          ),
          backgroundColor: AppColors.success,
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de copier : $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _duplicateYesterdayHere(
    BuildContext context,
    WidgetRef ref,
    DateTime targetDate,
  ) async {
    final yesterday = journalAddDays(targetDate, -1);
    try {
      await ref.read(journalRepositoryProvider).copyDay(
            sourceDate: yesterday,
            targetDate: targetDate,
          );
      ref.invalidate(journalDayByDateProvider(journalDateKey(targetDate)));
      ref.invalidate(journalWeekLoggedDaysProvider(journalWeekKey(targetDate)));
      ref.invalidate(dashboardProvider);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Journée de la veille dupliquée ici.'),
          backgroundColor: AppColors.success,
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Aucune entrée à dupliquer ou erreur : $e'),
          backgroundColor: AppColors.warning,
        ),
      );
    }
  }

  Future<void> _shareSlotToHousehold(
    BuildContext context,
    WidgetRef ref,
    DateTime slotDate,
    int hour,
    List<FoodLogItemModel> hourEntries,
  ) async {
    if (hourEntries.isEmpty) return;
    final profile = ref.read(profileProvider).valueOrNull;
    if (profile == null || !profile.canShareWithHousehold) return;

    final peerNames = profile.otherHouseholdMembers
        .map((m) => m.displayName.isNotEmpty ? m.displayName : m.username)
        .toList();
    final targetLabel = formatHouseholdNamesList(peerNames);
    final count = hourEntries.length;
    final hourLabel = '${hour.toString().padLeft(2, '0')}:00';
    final itemsPhrase =
        count > 1 ? 'les $count aliments' : 'l’aliment';

    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Copier vers le foyer ?'),
        content: Text(
          'Copier $itemsPhrase de ce créneau ($hourLabel) vers $targetLabel ?',
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.group_add_outlined, size: 16),
            label: const Text('Copier'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    try {
      final result = await ref
          .read(journalRepositoryProvider)
          .shareSlotWithHousehold(
            date: slotDate,
            hour: hour,
          );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            formatHouseholdCopiedMessage(
              result.sharedWithNames,
              sourceItemCount: count,
            ),
          ),
          backgroundColor: AppColors.success,
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de copier ce créneau : $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _openEditLogSheet(
    BuildContext context,
    WidgetRef ref,
    FoodLogItemModel item,
  ) async {
    var servingUpdated = false;
    final result = await showModalBottomSheet<Object?>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => JournalEditLogSheet(
        item: item,
        onServingUpdated: () => servingUpdated = true,
      ),
    );

    if (result == 'deleted') {
      if (!context.mounted) return;
      await _deleteItemWithUndo(context, item.loggedDate, item);
      return;
    }

    if (result == true || servingUpdated) {
      ref.invalidate(journalDayByDateProvider(item.loggedDate));
      ref.invalidate(
        journalWeekLoggedDaysProvider(
          journalWeekKey(parseJournalDateKey(item.loggedDate)),
        ),
      );
      ref.invalidate(dashboardProvider);
      ref.invalidate(foodSuggestionsProvider);
    }
  }

  Future<void> _deleteItemWithUndo(
    BuildContext context,
    String pageDateKey,
    FoodLogItemModel item,
  ) async {
    // Capture full entry snapshot in memory before deletion for identical Undo restoration.
    final deletedSnapshot = item;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final container = ProviderScope.containerOf(context, listen: false);

    setState(() => _selectedIds.remove(deletedSnapshot.id));
    final error = await ref
        .read(journalDayByDateProvider(pageDateKey).notifier)
        .optimisticDelete(deletedSnapshot.id);
    if (error != null) {
      if (!context.mounted) return;
      messenger?.showSnackBar(
        SnackBar(
          content: Text(error),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    var undoTriggered = false;
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 6),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(
          12,
          0,
          12,
          kMainShellFloatingOverlayHeight + 12,
        ),
        backgroundColor: const Color(0xFF1E222B),
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: Colors.white.withValues(alpha: 0.12),
            width: 1,
          ),
        ),
        content: Text(
          formatDeletedLogSnackBarText(deletedSnapshot),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        action: SnackBarAction(
          label: 'Annuler',
          textColor: AppColors.calories,
          onPressed: () async {
            if (undoTriggered) return;
            undoTriggered = true;
            final restoreError = await container
                .read(journalDayByDateProvider(pageDateKey).notifier)
                .restoreDeletedLog(deletedSnapshot);
            container.invalidate(foodSuggestionsProvider);
            if (restoreError != null) {
              messenger.showSnackBar(
                SnackBar(
                  content: Text(restoreError),
                  backgroundColor: AppColors.error,
                ),
              );
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<DateTime>(journalDateProvider, (prev, next) {
      final targetDayPage = _pageForDate(next);
      final targetWeekPage = _weekPageForDate(next);
      if (targetDayPage == _displayedPage &&
          targetWeekPage == _displayedWeekPage) {
        return;
      }
      final dayDelta = (targetDayPage - _displayedPage).abs();
      final weekDelta = (targetWeekPage - _displayedWeekPage).abs();
      if (targetDayPage != _displayedPage) {
        _dateSlideDirection = targetDayPage > _displayedPage ? 1 : -1;
      }
      _displayedPage = targetDayPage;
      _displayedWeekPage = targetWeekPage;
      _schedulePrefetch(next);

      if (weekDelta > 0) {
        _syncWeekControllerTo(targetWeekPage, animate: weekDelta <= 2);
      }
      if (dayDelta > 0) {
        _syncDayControllerTo(targetDayPage, animate: dayDelta <= 7);
      }
    });

    final selectedDate = ref.watch(journalDateProvider);
    final selectedDayOnly = normalizeJournalDate(selectedDate);
    final selectedKey = journalDateKey(selectedDayOnly);

    final activeDayAsync = ref.watch(journalDayByDateProvider(selectedKey));
    final activeDay = activeDayAsync.valueOrNull;
    if (activeDay != null) {
      _lastKnownHeaderDay = activeDay;
    }

    final fallbackDay = _lastKnownHeaderDay ??
        ref.read(dashboardProvider).valueOrNull?.dayLogs;
    final headerTotals = activeDay?.totals ??
        fallbackDay?.totals ??
        const MacroSummaryModel(kcal: 0, proteinG: 0, fatG: 0, carbsG: 0);
    final headerTargets = activeDay?.targets ??
        fallbackDay?.targets ??
        const MacroSummaryModel(kcal: 0, proteinG: 0, fatG: 0, carbsG: 0);

    final entries = activeDay?.entries ?? const <FoodLogItemModel>[];

    final todayDate = normalizeJournalDate(DateTime.now());
    final isToday = selectedDayOnly == todayDate;
    final headerTitle = isToday
        ? 'AUJOURD’HUI'
        : DateFormat('EEE d MMM', 'fr_FR')
            .format(selectedDayOnly)
            .toUpperCase();

    final bool? selectedDayHasLogsOverride =
        activeDay != null ? entries.isNotEmpty : null;

    const headerSurfaceColor = Color(0xFF121317);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: headerSurfaceColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: ClipRect(
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              alignment: Alignment.centerLeft,
              children: [
                ...previousChildren,
                if (currentChild != null) currentChild,
              ],
            ),
            transitionBuilder: (child, anim) {
              final isIncoming = child.key == ValueKey<String>(selectedKey);
              final beginDx = isIncoming
                  ? 0.18 * _dateSlideDirection
                  : -0.18 * _dateSlideDirection;
              return SlideTransition(
                position: Tween<Offset>(
                  begin: Offset(beginDx, 0),
                  end: Offset.zero,
                ).animate(anim),
                child: FadeTransition(
                  opacity: anim,
                  child: child,
                ),
              );
            },
            child: KeyedSubtree(
              key: ValueKey<String>(selectedKey),
              child: isToday
                  ? Text(
                      headerTitle,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                      ),
                    )
                  : InkWell(
                      onTap: () => _navigateToDate(todayDate),
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 2,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                headerTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.3,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.calories.withValues(
                                  alpha: 0.14,
                                ),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: AppColors.calories.withValues(
                                    alpha: 0.4,
                                  ),
                                  width: 0.8,
                                ),
                              ),
                              child: const Text(
                                'Aujourd’hui',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.calories,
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
        actions: [
          IconButton(
            tooltip: 'Choisir une date',
            icon: const Icon(LucideIcons.calendar, size: 20),
            onPressed: () async {
              final picked = await showDatePicker(
                context: context,
                useRootNavigator: true,
                initialDate: selectedDayOnly,
                firstDate: DateTime(2020),
                lastDate: DateTime(2035),
                locale: const Locale('fr', 'FR'),
              );
              if (picked != null) {
                _navigateToDate(picked);
              }
            },
          ),
          PopupMenuButton<String>(
            icon: const Icon(LucideIcons.moreVertical),
            color: AppColors.surfaceElevated,
            onSelected: (value) {
              if (value == 'copy_to') {
                _copyToTargetDate(context, ref, selectedDayOnly);
              } else if (value == 'copy_yesterday') {
                _duplicateYesterdayHere(context, ref, selectedDayOnly);
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 'copy_to',
                child: Text('Copier cette journée vers...'),
              ),
              PopupMenuItem(
                value: 'copy_yesterday',
                child: Text('Dupliquer la journée d’hier ici'),
              ),
            ],
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // Fixed top header strictly outside PageView (zero reload / zero flicker).
              Container(
                decoration: const BoxDecoration(
                  color: headerSurfaceColor,
                  border: Border(
                    bottom: BorderSide(color: Colors.white10, width: 0.8),
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
                child: Column(
                  children: [
                    WeekDateStrip(
                      pageController: _weekPageController,
                      anchorWeekMonday: _anchorWeekMonday,
                      initialWeekPage: _kInitialWeekPage,
                      selectedDate: selectedDayOnly,
                      selectedDayHasLogsOverride: selectedDayHasLogsOverride,
                      onDateSelected: _navigateToDate,
                      onWeekPageChanged: _onWeekPageChanged,
                    ),
                    const SizedBox(height: 11),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: RepaintBoundary(
                        child: _StickyMacroHeader(
                          totals: headerTotals,
                          targets: headerTargets,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_pendingBatchAction != null)
                _PendingBatchBanner(
                  action: _pendingBatchAction!,
                  count: _pendingLogIds.length,
                  onCancel: _cancelPendingBatchAction,
                ),
              Expanded(
                child: ScrollConfiguration(
                  behavior: const _JournalSwipeScrollBehavior(),
                  child: PageView.builder(
                    controller: _dayPageController,
                    allowImplicitScrolling: true,
                    physics: const PageScrollPhysics(),
                    onPageChanged: _onDayPageChanged,
                    itemBuilder: (context, pageIndex) {
                      final pageDate = _dateForPage(pageIndex);
                      final pageDateKey = journalDateKey(pageDate);
                      final isActivePage = pageIndex == _displayedPage;
                      return RepaintBoundary(
                        child: ClipRect(
                          child: _JournalDayPage(
                            key: ValueKey<String>(pageDateKey),
                            date: pageDate,
                            dateKey: pageDateKey,
                            isActivePage: isActivePage,
                            selectedIds: isActivePage
                                ? _selectedIds
                                : const <String>{},
                            pendingAction: _pendingBatchAction,
                            sharedScrollOffset: _sharedScrollOffset,
                            hasUserScrolledVertically:
                                _hasUserScrolledVertically,
                            onVerticalScrollChanged: (offset) {
                              _hasUserScrolledVertically = true;
                              _sharedScrollOffset.value = offset;
                            },
                            onAutoInitialOffset: (offset) {
                              if (!_hasUserScrolledVertically) {
                                _sharedScrollOffset.value = offset;
                              }
                            },
                            onAddAtHour: (hour) {
                              if (_pendingBatchAction != null) {
                                _executePendingAtHour(pageDate, hour);
                              } else {
                                openFoodLoggerSheet(
                                  context,
                                  targetDate: pageDate,
                                  initialTime: TimeOfDay(hour: hour, minute: 0),
                                  autoFocusSearch: true,
                                );
                              }
                            },
                            onToggleSelect: (item) =>
                                _toggleSelection(item.id),
                            onEditItem: (item) =>
                                _openEditLogSheet(context, ref, item),
                            onShareSlotToHousehold: (hour, hourEntries) =>
                                _shareSlotToHousehold(
                              context,
                              ref,
                              pageDate,
                              hour,
                              hourEntries,
                            ),
                            onDeleteItem: (item) => _deleteItemWithUndo(
                              context,
                              pageDateKey,
                              item,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
          if (_selectedIds.isNotEmpty)
            Positioned(
              left: 12,
              right: 12,
              bottom: kMainShellFloatingOverlayHeight + 10,
              child: _BatchActionsBar(
                selectedCount: _selectedIds.length,
                allSelected:
                    entries.isNotEmpty && _selectedIds.length == entries.length,
                onToggleSelectAll: () => _toggleSelectAll(entries),
                onEditSingle: _selectedIds.length == 1
                    ? () {
                        final id = _selectedIds.first;
                        final match = entries.where((e) => e.id == id);
                        if (match.isNotEmpty) {
                          _openEditLogSheet(context, ref, match.first);
                        }
                      }
                    : null,
                onCopy: () => _startPendingBatchAction(BatchActionType.copy),
                onMove: () => _startPendingBatchAction(BatchActionType.move),
                onMultiDateCopy: () => _openMultiDateCopy(selectedDayOnly),
                onDelete: () => _batchDelete(selectedKey),
              ),
            ),
        ],
      ),
    );
  }
}

class _PendingBatchBanner extends StatelessWidget {
  const _PendingBatchBanner({
    required this.action,
    required this.count,
    required this.onCancel,
  });

  final BatchActionType action;
  final int count;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final isCopy = action == BatchActionType.copy;
    final color = isCopy ? AppColors.calories : AppColors.weight;
    final verb = isCopy ? 'copier' : 'déplacer';

    return Container(
      width: double.infinity,
      color: color.withValues(alpha: 0.14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          Icon(
            isCopy ? LucideIcons.copy : LucideIcons.arrowRightLeft,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$count aliment(s) à $verb — naviguez vers le jour voulu et cliquez sur une flèche horaire',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            tooltip: 'Annuler',
            onPressed: onCancel,
            icon: Icon(LucideIcons.x, size: 18, color: color),
          ),
        ],
      ),
    );
  }
}

class _JournalSwipeScrollBehavior extends MaterialScrollBehavior {
  const _JournalSwipeScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.unknown,
      };
}

class _JournalDayPage extends ConsumerStatefulWidget {
  const _JournalDayPage({
    super.key,
    required this.date,
    required this.dateKey,
    required this.isActivePage,
    required this.selectedIds,
    required this.pendingAction,
    required this.sharedScrollOffset,
    required this.hasUserScrolledVertically,
    required this.onVerticalScrollChanged,
    required this.onAutoInitialOffset,
    required this.onAddAtHour,
    required this.onToggleSelect,
    required this.onEditItem,
    this.onShareSlotToHousehold,
    required this.onDeleteItem,
  });

  final DateTime date;
  final String dateKey;
  final bool isActivePage;
  final Set<String> selectedIds;
  final BatchActionType? pendingAction;
  final ValueNotifier<double> sharedScrollOffset;
  final bool hasUserScrolledVertically;
  final ValueChanged<double> onVerticalScrollChanged;
  final ValueChanged<double> onAutoInitialOffset;
  final ValueChanged<int> onAddAtHour;
  final ValueChanged<FoodLogItemModel> onToggleSelect;
  final ValueChanged<FoodLogItemModel> onEditItem;
  final Future<void> Function(int hour, List<FoodLogItemModel> entries)?
      onShareSlotToHousehold;
  final Future<void> Function(FoodLogItemModel) onDeleteItem;

  @override
  ConsumerState<_JournalDayPage> createState() => _JournalDayPageState();
}

class _JournalDayPageState extends ConsumerState<_JournalDayPage> {
  late final ScrollController _scrollController;
  bool _didInitialAutoPosition = false;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController(
      initialScrollOffset: widget.sharedScrollOffset.value,
    );
    widget.sharedScrollOffset.addListener(_syncFromSharedOffset);
  }

  @override
  void dispose() {
    widget.sharedScrollOffset.removeListener(_syncFromSharedOffset);
    _scrollController.dispose();
    super.dispose();
  }

  void _syncFromSharedOffset() {
    // Only align offscreen / non-active pages so the actively viewed page never jumps.
    if (widget.isActivePage || !_scrollController.hasClients) return;
    final position = _scrollController.position;
    final target =
        widget.sharedScrollOffset.value.clamp(0.0, position.maxScrollExtent);
    if ((position.pixels - target).abs() > 1.0) {
      _scrollController.jumpTo(target);
    }
  }

  void _maybeAutoPositionForToday(List<FoodLogItemModel> entries) {
    if (_didInitialAutoPosition ||
        widget.hasUserScrolledVertically ||
        !widget.isActivePage) {
      return;
    }
    final now = DateTime.now();
    if (widget.date != normalizeJournalDate(now)) return;
    _didInitialAutoPosition = true;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      if (widget.hasUserScrolledVertically) return;
      final position = _scrollController.position;
      if (position.maxScrollExtent <= 24) return;

      final grouped = <int, int>{};
      for (final item in entries) {
        final h = int.tryParse(item.loggedTime.split(':').first) ?? 12;
        grouped[h] = (grouped[h] ?? 0) + 1;
      }
      final hours = <int>{
        for (var h = 7; h <= 22; h++) h,
        ...grouped.keys,
        now.hour,
      }.toList()
        ..sort();

      double yForCurrentHour = 8.0;
      for (final h in hours) {
        if (h >= now.hour) break;
        final count = grouped[h] ?? 0;
        yForCurrentHour += count == 0 ? 43.0 : (47.0 + count * 76.0);
      }

      // Only scroll if current hour falls below the visible lower quarter of viewport.
      final visibleThreshold = position.viewportDimension * 0.72;
      if (yForCurrentHour > visibleThreshold) {
        final target = (yForCurrentHour - position.viewportDimension * 0.55)
            .clamp(0.0, position.maxScrollExtent);
        if (target > 16) {
          _scrollController.jumpTo(target);
          widget.onAutoInitialOffset(target);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final dayAsync = ref.watch(journalDayByDateProvider(widget.dateKey));
    final dayData = dayAsync.valueOrNull;
    final entries = dayData?.entries ?? const <FoodLogItemModel>[];

    if (dayData != null) {
      _maybeAutoPositionForToday(entries);
    }

    if (dayAsync.hasError && dayData == null) {
      return RefreshIndicator(
        color: AppColors.calories,
        backgroundColor: AppColors.surface,
        onRefresh: () =>
            ref.refresh(journalDayByDateProvider(widget.dateKey).future),
        child: ListView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 36),
            const Icon(
              LucideIcons.cloudOff,
              color: AppColors.textMuted,
              size: 32,
            ),
            const SizedBox(height: 12),
            Text(
              'Impossible de charger cette journée : ${dayAsync.error}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 16),
            Center(
              child: OutlinedButton(
                onPressed: () =>
                    ref.invalidate(journalDayByDateProvider(widget.dateKey)),
                child: const Text('Réessayer'),
              ),
            ),
          ],
        ),
      );
    }

    final isColdLoading = dayAsync.isLoading && dayData == null;

    return RefreshIndicator(
      color: AppColors.calories,
      backgroundColor: AppColors.surface,
      onRefresh: () async {
        ref.invalidate(
          journalWeekLoggedDaysProvider(journalWeekKey(widget.date)),
        );
        final _ =
            await ref.refresh(journalDayByDateProvider(widget.dateKey).future);
      },
      child: NotificationListener<ScrollEndNotification>(
        onNotification: (notification) {
          if (widget.isActivePage &&
              notification.metrics.axis == Axis.vertical &&
              _scrollController.hasClients) {
            widget.onVerticalScrollChanged(_scrollController.offset);
          }
          return false;
        },
        child: AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          child: isColdLoading
              ? ListView(
                  key: const ValueKey<String>('journal_loading'),
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(
                    16,
                    12,
                    16,
                    kMainShellSearchBarListBottomPadding,
                  ),
                  children: const [
                    ShimmerBox(height: 68, borderRadius: 16),
                    SizedBox(height: 12),
                    ShimmerBox(height: 92, borderRadius: 16),
                    SizedBox(height: 12),
                    ShimmerBox(height: 68, borderRadius: 16),
                    SizedBox(height: 12),
                    ShimmerBox(height: 84, borderRadius: 16),
                  ],
                )
              : JournalHourlyTimelineList(
                  key: ValueKey<String>('journal_${widget.dateKey}'),
                  controller: _scrollController,
                  selectedDate: widget.date,
                  entries: entries,
                  selectedIds: widget.selectedIds,
                  pendingAction: widget.pendingAction,
                  canShareHousehold: ref
                          .watch(profileProvider)
                          .valueOrNull
                          ?.canShareWithHousehold ??
                      false,
                  onAddAtHour: widget.onAddAtHour,
                  onToggleSelect: widget.onToggleSelect,
                  onEditItem: widget.onEditItem,
                  onShareSlotToHousehold: widget.onShareSlotToHousehold,
                  onDeleteItem: widget.onDeleteItem,
                ),
        ),
      ),
    );
  }
}

class _StickyMacroHeader extends StatelessWidget {
  const _StickyMacroHeader({
    required this.totals,
    required this.targets,
  });

  final MacroSummaryModel totals;
  final MacroSummaryModel targets;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          flex: 13,
          child: _MiniMacroBar(
            icon: LucideIcons.flame,
            prefix: '',
            consumed: totals.kcal,
            target: targets.kcal,
            color: AppColors.calories,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 10,
          child: _MiniMacroBar(
            prefix: 'P',
            consumed: totals.proteinG,
            target: targets.proteinG,
            color: AppColors.protein,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 10,
          child: _MiniMacroBar(
            prefix: 'L',
            consumed: totals.fatG,
            target: targets.fatG,
            color: AppColors.fat,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 10,
          child: _MiniMacroBar(
            prefix: 'G',
            consumed: totals.carbsG,
            target: targets.carbsG,
            color: AppColors.carbs,
          ),
        ),
      ],
    );
  }
}

class _MiniMacroBar extends StatelessWidget {
  const _MiniMacroBar({
    this.icon,
    required this.prefix,
    required this.consumed,
    required this.target,
    required this.color,
  });

  final IconData? icon;
  final String prefix;
  final double consumed;
  final double target;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final safeTarget = target <= 0 ? 1.0 : target;
    final ratio =
        target <= 0 ? 0.0 : (consumed / safeTarget).clamp(0.0, 1.0);
    final animDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 360);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 13, color: color),
                const SizedBox(width: 3),
              ],
              if (prefix.isNotEmpty) ...[
                Text(
                  '$prefix ',
                  style: AppTheme.numericStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ],
              TweenAnimationBuilder<double>(
                tween: Tween<double>(end: consumed),
                duration: animDuration,
                curve: Curves.easeOutCubic,
                builder: (_, animConsumed, __) {
                  return TweenAnimationBuilder<double>(
                    tween: Tween<double>(end: target),
                    duration: animDuration,
                    curve: Curves.easeOutCubic,
                    builder: (_, animTarget, __) {
                      return Text(
                        '${animConsumed.round()}/${animTarget.round()}',
                        style: AppTheme.numericStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      );
                    },
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        TweenAnimationBuilder<double>(
          tween: Tween<double>(end: ratio),
          duration: animDuration,
          curve: Curves.easeOutCubic,
          builder: (_, animatedRatio, __) {
            return Container(
              height: 4.5,
              width: double.infinity,
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(999),
              ),
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: animatedRatio.clamp(0.0, 1.0),
                child: Container(
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class JournalHourlyTimelineList extends StatelessWidget {
  const JournalHourlyTimelineList({
    super.key,
    this.controller,
    required this.selectedDate,
    required this.entries,
    required this.selectedIds,
    required this.pendingAction,
    this.canShareHousehold = false,
    required this.onAddAtHour,
    required this.onToggleSelect,
    required this.onEditItem,
    this.onShareSlotToHousehold,
    required this.onDeleteItem,
    this.nowOverride,
  });

  final ScrollController? controller;
  final DateTime selectedDate;
  final List<FoodLogItemModel> entries;
  final Set<String> selectedIds;
  final BatchActionType? pendingAction;
  final bool canShareHousehold;
  final ValueChanged<int> onAddAtHour;
  final ValueChanged<FoodLogItemModel> onToggleSelect;
  final ValueChanged<FoodLogItemModel> onEditItem;
  final Future<void> Function(int hour, List<FoodLogItemModel> entries)?
      onShareSlotToHousehold;
  final Future<void> Function(FoodLogItemModel) onDeleteItem;
  final DateTime? nowOverride;

  @override
  Widget build(BuildContext context) {
    final grouped = <int, List<FoodLogItemModel>>{};
    for (final item in entries) {
      final hour = int.tryParse(item.loggedTime.split(':').first) ?? 12;
      grouped.putIfAbsent(hour, () => []).add(item);
    }

    final now = nowOverride ?? DateTime.now();
    final isToday =
        normalizeJournalDate(selectedDate) == normalizeJournalDate(now);
    final currentHour = isToday ? now.hour : null;

    final hoursSet = <int>{
      for (var h = 7; h <= 22; h++) h,
      ...grouped.keys,
      if (currentHour != null) currentHour,
    };
    final hours = hoursSet.toList()..sort();

    return SlidableAutoCloseBehavior(
      child: ListView.builder(
        controller: controller,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          10,
          8,
          12,
          selectedIds.isNotEmpty
              ? kMainShellFloatingOverlayHeight + 76
              : kMainShellSearchBarListBottomPadding,
        ),
        itemCount: hours.length,
        itemBuilder: (context, index) {
        final hour = hours[index];
        final isFirst = index == 0;
        final isLast = index == hours.length - 1;
        final hourEntries = grouped[hour] ?? const [];
        final hasEntries = hourEntries.isNotEmpty;
        final isCurrentHour = currentHour != null && hour == currentHour;
        final hourLabel = '${hour.toString().padLeft(2, '0')}:00';

        final hourKcal = hourEntries.fold<double>(0, (s, e) => s + e.kcal);
        final hourP = hourEntries.fold<double>(0, (s, e) => s + e.proteinG);
        final hourF = hourEntries.fold<double>(0, (s, e) => s + e.fatG);
        final hourC = hourEntries.fold<double>(0, (s, e) => s + e.carbsG);

        final actionColor = pendingAction == BatchActionType.move
            ? AppColors.weight
            : AppColors.calories;

        const double timelineColumnWidth = 26.0;
        const double headerRowHeight = 28.0;
        const double topPad = 8.0;
        final double bottomPad = hasEntries ? 8.0 : (isCurrentHour ? 11.0 : 9.0);
        const double nodeCenterY = topPad + headerRowHeight / 2;

        return CustomPaint(
          key: ValueKey<int>(hour),
          painter: _TimelineRailPainter(
            railX: timelineColumnWidth / 2,
            nodeCenterY: nodeCenterY,
            drawTop: !isFirst,
            drawBottom: !isLast,
            color: Colors.white.withValues(alpha: 0.08),
            strokeWidth: 1.5,
          ),
          child: Padding(
            padding: EdgeInsets.only(top: topPad, bottom: bottomPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: headerRowHeight,
                  child: Row(
                    children: [
                      // Dedicated left timeline column with status node
                      SizedBox(
                        width: timelineColumnWidth,
                        height: headerRowHeight,
                        child: Center(
                          child: isCurrentHour
                              ? const _PulsingTimelineNode(
                                  color: AppColors.carbs,
                                )
                              : _TimelineNodeDot(hasEntries: hasEntries),
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Hour label (pill highlight on current hour, crisp white
                      // when filled, attenuated muted grey when empty)
                      if (isCurrentHour) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.carbs.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: AppColors.carbs.withValues(alpha: 0.45),
                              width: 0.9,
                            ),
                          ),
                          child: Text(
                            hourLabel,
                            style: AppTheme.numericStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: AppColors.carbs,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.carbs.withValues(alpha: 0.11),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: AppColors.carbs.withValues(alpha: 0.32),
                              width: 0.8,
                            ),
                          ),
                          child: const Text(
                            'Maintenant',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: AppColors.carbs,
                              height: 1.1,
                            ),
                          ),
                        ),
                      ] else
                        SizedBox(
                          width: 42,
                          child: Text(
                            hourLabel,
                            style: AppTheme.numericStyle(
                              fontSize: hasEntries ? 13 : 12,
                              fontWeight: hasEntries
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: hasEntries
                                  ? AppColors.textPrimary
                                  : AppColors.textMuted,
                            ),
                          ),
                        ),
                      const SizedBox(width: 8),
                      // Quick '+' button (accented on current hour or batch mode)
                      PressableScale(
                        onTap: () => onAddAtHour(hour),
                        scale: 0.90,
                        haptic: true,
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          width: isCurrentHour ? 26 : 23,
                          height: isCurrentHour ? 26 : 23,
                          decoration: BoxDecoration(
                            color: pendingAction != null
                                ? actionColor.withValues(alpha: 0.20)
                                : isCurrentHour
                                    ? AppColors.carbs.withValues(alpha: 0.16)
                                    : hasEntries
                                        ? const Color(0xFF1E222B)
                                        : const Color(0xFF161820),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: pendingAction != null
                                  ? actionColor
                                  : isCurrentHour
                                      ? AppColors.carbs.withValues(alpha: 0.65)
                                      : Colors.white.withValues(
                                          alpha: hasEntries ? 0.11 : 0.055,
                                        ),
                              width: pendingAction != null || isCurrentHour
                                  ? 1.2
                                  : 0.8,
                            ),
                            boxShadow: isCurrentHour && pendingAction == null
                                ? [
                                    BoxShadow(
                                      color: AppColors.carbs
                                          .withValues(alpha: 0.24),
                                      blurRadius: 8,
                                    ),
                                  ]
                                : null,
                          ),
                          child: Icon(
                            pendingAction != null
                                ? LucideIcons.arrowRight
                                : LucideIcons.plus,
                            size: isCurrentHour ? 14 : 13,
                            color: pendingAction != null
                                ? actionColor
                                : isCurrentHour
                                    ? AppColors.carbs
                                    : hasEntries
                                        ? AppColors.textSecondary
                                        : AppColors.textMuted,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (hasEntries) ...[
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: _HourTotalsRow(
                                kcal: hourKcal,
                                proteinG: hourP,
                                fatG: hourF,
                                carbsG: hourC,
                              ),
                            ),
                          ),
                        ),
                        if (canShareHousehold &&
                            onShareSlotToHousehold != null) ...[
                          const SizedBox(width: 6),
                          Tooltip(
                            message: 'Copier ce repas vers le foyer',
                            child: Semantics(
                              button: true,
                              label: 'Copier ce repas vers le foyer',
                              child: PressableScale(
                                onTap: () =>
                                    onShareSlotToHousehold!(hour, hourEntries),
                                scale: 0.90,
                                haptic: true,
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  width: 26,
                                  height: 26,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1E222B),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: 0.10),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.group_add_outlined,
                                    size: 14.5,
                                    color: AppColors.calories
                                        .withValues(alpha: 0.85),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ] else if (isCurrentHour)
                        Expanded(
                          child: Container(
                            height: 1.2,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              gradient: LinearGradient(
                                colors: [
                                  AppColors.carbs.withValues(alpha: 0.48),
                                  AppColors.carbs.withValues(alpha: 0.02),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (isCurrentHour && hasEntries)
                  Padding(
                    padding: const EdgeInsets.only(left: 34, top: 6, bottom: 2),
                    child: Container(
                      height: 1.2,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        gradient: LinearGradient(
                          colors: [
                            AppColors.carbs.withValues(alpha: 0.42),
                            AppColors.carbs.withValues(alpha: 0.02),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (hasEntries) ...[
                  const SizedBox(height: 7),
                  for (final item in hourEntries)
                    Builder(
                      builder: (_) {
                        final isSelected = selectedIds.contains(item.id);
                        final cardAccent =
                            isCurrentHour ? AppColors.carbs : AppColors.calories;
                        String? recipePortionHint;
                        if (item.source == 'recipe' &&
                            item.recipeServingWeightG != null &&
                            item.recipeServingWeightG! > 0) {
                          final sw = item.recipeServingWeightG!;
                          final simple = isSimpleServingMultiple(
                            item.quantityG,
                            sw,
                          );
                          final p = simple
                              ? snapPortionValue(item.quantityG, sw)
                              : (item.quantityG / sw);
                          recipePortionHint =
                              '${formatFrNumber(p, decimals: 2, trimTrailingZero: simple)} ${formatPortionsWord(p)}';
                        }
                        final metaSubtitle = buildJournalFoodMetaSubtitle(
                          name: item.displayName,
                          brand: item.brand,
                          stores: item.stores,
                          source: item.source,
                          recipePortionHint: recipePortionHint,
                        );
                        final isFreeNoWeight = item.foodId == null &&
                            item.recipeId == null &&
                            item.quantityG <= 0;
                        final quantityText = isFreeNoWeight
                            ? ''
                            : (item.recipeServingWeightG != null
                                ? '· ${formatRecipeUnitSubtitle(item.quantityG, item.recipeServingWeightG)}'
                                : '· ${formatFoodQuantityDisplay(item.quantityG, item.servingSizeG, item.servingLabel, compact: true)}');

                        return Padding(
                          padding: const EdgeInsets.only(
                            left: 34,
                            bottom: 7,
                          ),
                          child: Slidable(
                            key: ValueKey<String>(item.id),
                            groupTag: 'journal_logs',
                            closeOnScroll: true,
                            dragStartBehavior: DragStartBehavior.down,
                            onActionPaneChanged: (type) {
                              if (type == ActionPaneType.end) {
                                HapticFeedback.selectionClick();
                              }
                            },
                            endActionPane: ActionPane(
                              motion: const DrawerMotion(),
                              extentRatio: 0.26,
                              dragDismissible: false,
                              children: [
                                CustomSlidableAction(
                                  key: ValueKey<String>(
                                    'journal_slidable_delete_${item.id}',
                                  ),
                                  onPressed: (_) {
                                    HapticFeedback.mediumImpact();
                                    onDeleteItem(item);
                                  },
                                  backgroundColor: Colors.transparent,
                                  padding: const EdgeInsets.only(left: 6),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF5C151B),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: const Color(0xFFEF4444)
                                            .withValues(alpha: 0.48),
                                        width: 1.0,
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: const FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Padding(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 4,
                                        ),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.delete_outline,
                                              size: 19,
                                              color: Color(0xFFFCA5A5),
                                            ),
                                            SizedBox(height: 2),
                                            Text(
                                              'Supprimer',
                                              maxLines: 1,
                                              softWrap: false,
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFFFEE2E2),
                                                letterSpacing: 0.1,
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
                            child: Builder(
                              builder: (slidableCtx) => PressableScale(
                                onTap: () {
                                  final slidable = Slidable.of(slidableCtx);
                                  if (slidable != null &&
                                      slidable.actionPaneType.value !=
                                          ActionPaneType.none) {
                                    slidable.close();
                                    return;
                                  }
                                  onToggleSelect(item);
                                },
                                scale: 0.97,
                                haptic: true,
                                borderRadius: BorderRadius.circular(12),
                                child: AnimatedContainer(
                                  duration:
                                      MediaQuery.disableAnimationsOf(context)
                                          ? Duration.zero
                                          : const Duration(milliseconds: 180),
                                  curve: Curves.easeOutCubic,
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? AppColors.calories.withValues(
                                            alpha: 0.14,
                                          )
                                        : const Color(0xFF151820),
                                    borderRadius: BorderRadius.circular(12),
                                    border: isSelected
                                        ? Border.all(
                                            color: AppColors.calories
                                                .withValues(alpha: 0.65),
                                            width: 1.2,
                                          )
                                        : Border.all(
                                            color: cardAccent.withValues(
                                              alpha: 0.16,
                                            ),
                                            width: 1,
                                          ),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(11),
                                    child: Stack(
                                      children: [
                                        Positioned(
                                          left: 0,
                                          top: 0,
                                          bottom: 0,
                                          width: 2.5,
                                          child: ColoredBox(
                                            color: isSelected
                                                ? AppColors.calories
                                                : cardAccent.withValues(
                                                    alpha: 0.58,
                                                  ),
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            13,
                                            9.5,
                                            12,
                                            9.5,
                                          ),
                                          child: Row(
                                            children: [
                                              if (isSelected)
                                                Container(
                                                  width: 34,
                                                  height: 34,
                                                  decoration: BoxDecoration(
                                                    color: AppColors.calories,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            10),
                                                  ),
                                                  child: const Icon(
                                                    LucideIcons.check,
                                                    size: 16,
                                                    color: AppColors.background,
                                                  ),
                                                )
                                              else
                                                FoodCategoryAvatar(
                                                  name: item.displayName,
                                                  source: item.source,
                                                  category: item.category,
                                                  size: 34,
                                                  borderRadius: 10,
                                                ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Text(
                                                      item.displayName,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 14,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: AppColors
                                                            .textPrimary,
                                                        height: 1.18,
                                                      ),
                                                    ),
                                                    if (metaSubtitle !=
                                                        null) ...[
                                                      const SizedBox(
                                                          height: 1.5),
                                                      Text(
                                                        metaSubtitle,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          fontSize: 11.5,
                                                          color:
                                                              Color(0xFF94A3B8),
                                                          height: 1.15,
                                                        ),
                                                      ),
                                                    ],
                                                    if (item.addedByName !=
                                                            null &&
                                                        item.addedByName!
                                                            .isNotEmpty) ...[
                                                      const SizedBox(
                                                          height: 2.0),
                                                      Row(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        children: [
                                                          const Icon(
                                                            Icons
                                                                .people_outline,
                                                            size: 11.5,
                                                            color: AppColors
                                                                .textMuted,
                                                          ),
                                                          const SizedBox(
                                                              width: 4),
                                                          Flexible(
                                                            child: Text(
                                                              'Ajouté par ${item.addedByName!}',
                                                              maxLines: 1,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                              style:
                                                                  const TextStyle(
                                                                fontSize: 11,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w500,
                                                                color: AppColors
                                                                    .textMuted,
                                                                height: 1.15,
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ],
                                                    const SizedBox(height: 4),
                                                    FittedBox(
                                                      fit: BoxFit.scaleDown,
                                                      alignment:
                                                          Alignment.centerLeft,
                                                      child: Row(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        children: [
                                                          Text(
                                                            '${item.kcal.round()} kcal',
                                                            style: AppTheme
                                                                .numericStyle(
                                                              fontSize: 11.5,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                              color: AppColors
                                                                  .calories,
                                                            ),
                                                          ),
                                                          const SizedBox(
                                                              width: 5.5),
                                                          _MacroBadge(
                                                            text:
                                                                '${item.proteinG.round()}P',
                                                            color: AppColors
                                                                .protein,
                                                          ),
                                                          const SizedBox(
                                                              width: 3.5),
                                                          _MacroBadge(
                                                            text:
                                                                '${item.fatG.round()}L',
                                                            color:
                                                                AppColors.fat,
                                                          ),
                                                          const SizedBox(
                                                              width: 3.5),
                                                          _MacroBadge(
                                                            text:
                                                                '${item.carbsG.round()}G',
                                                            color:
                                                                AppColors.carbs,
                                                          ),
                                                          const SizedBox(
                                                              width: 5.5),
                                                          Text(
                                                            quantityText,
                                                            style: AppTheme
                                                                .numericStyle(
                                                              fontSize: 11.5,
                                                              color: AppColors
                                                                  .textMuted,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              PressableScale(
                                                onTap: () {
                                                  final slidable =
                                                      Slidable.of(slidableCtx);
                                                  if (slidable != null &&
                                                      slidable.actionPaneType
                                                              .value !=
                                                          ActionPaneType.none) {
                                                    slidable.close();
                                                    return;
                                                  }
                                                  onEditItem(item);
                                                },
                                                scale: 0.90,
                                                haptic: true,
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                                child: Container(
                                                  width: 32,
                                                  height: 32,
                                                  alignment: Alignment.center,
                                                  decoration:
                                                      const BoxDecoration(
                                                    color: Color(0xFF262932),
                                                    shape: BoxShape.circle,
                                                  ),
                                                  child: const Icon(
                                                    Icons.edit,
                                                    size: 15,
                                                    color:
                                                        AppColors.textPrimary,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ],
            ),
          ),
        );
      },
      ),
    );
  }
}

class _TimelineNodeDot extends StatelessWidget {
  const _TimelineNodeDot({required this.hasEntries});

  final bool hasEntries;

  @override
  Widget build(BuildContext context) {
    if (!hasEntries) {
      return Container(
        width: 9,
        height: 9,
        alignment: Alignment.center,
        decoration: const BoxDecoration(
          color: AppColors.background,
          shape: BoxShape.circle,
        ),
        child: Container(
          width: 6,
          height: 6,
          decoration: const BoxDecoration(
            color: Color(0xFF3A3F4B),
            shape: BoxShape.circle,
          ),
        ),
      );
    }

    return Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.calories.withValues(alpha: 0.18),
        shape: BoxShape.circle,
      ),
      child: Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: AppColors.calories,
          shape: BoxShape.circle,
          border: Border.all(
            color: AppColors.background,
            width: 1.4,
          ),
          boxShadow: [
            BoxShadow(
              color: AppColors.calories.withValues(alpha: 0.45),
              blurRadius: 6,
            ),
          ],
        ),
      ),
    );
  }
}

class _PulsingTimelineNode extends StatefulWidget {
  const _PulsingTimelineNode({required this.color});

  final Color color;

  @override
  State<_PulsingTimelineNode> createState() => _PulsingTimelineNodeState();
}

class _PulsingTimelineNodeState extends State<_PulsingTimelineNode>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1700),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (disableAnim) {
      _controller.stop();
      _controller.value = 0.5;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, __) {
        final t = disableAnim
            ? 0.5
            : Curves.easeInOut.transform(_controller.value);
        final haloScale = 0.88 + 0.24 * t;
        final haloAlpha = 0.14 + 0.20 * t;

        return SizedBox(
          width: 24,
          height: 24,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Transform.scale(
                scale: haloScale,
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: widget.color.withValues(alpha: haloAlpha),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Container(
                width: 14,
                height: 14,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.background,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: widget.color,
                    width: 1.7,
                  ),
                ),
                child: Container(
                  width: 6.5,
                  height: 6.5,
                  decoration: BoxDecoration(
                    color: widget.color,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TimelineRailPainter extends CustomPainter {
  const _TimelineRailPainter({
    required this.railX,
    required this.nodeCenterY,
    required this.drawTop,
    required this.drawBottom,
    required this.color,
    required this.strokeWidth,
  });

  final double railX;
  final double nodeCenterY;
  final bool drawTop;
  final bool drawBottom;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.butt;

    final startY = drawTop ? 0.0 : nodeCenterY;
    final endY = drawBottom ? size.height : nodeCenterY;
    if (endY > startY) {
      canvas.drawLine(Offset(railX, startY), Offset(railX, endY), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _TimelineRailPainter oldDelegate) {
    return oldDelegate.railX != railX ||
        oldDelegate.nodeCenterY != nodeCenterY ||
        oldDelegate.drawTop != drawTop ||
        oldDelegate.drawBottom != drawBottom ||
        oldDelegate.color != color ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}

class _HourTotalsRow extends StatelessWidget {
  const _HourTotalsRow({
    required this.kcal,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
  });

  final double kcal;
  final double proteinG;
  final double fatG;
  final double carbsG;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _HourTotalChip(
          value: '${kcal.round()}',
          badgeChild: const Icon(
            Icons.local_fire_department,
            size: 11.5,
            color: AppColors.calories,
          ),
        ),
        const SizedBox(width: 8),
        _HourTotalChip(
          value: '${proteinG.round()}',
          badgeChild: const Text(
            'P',
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: AppColors.protein,
              height: 1.0,
            ),
          ),
        ),
        const SizedBox(width: 8),
        _HourTotalChip(
          value: '${fatG.round()}',
          badgeChild: const Text(
            'L',
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: AppColors.fat,
              height: 1.0,
            ),
          ),
        ),
        const SizedBox(width: 8),
        _HourTotalChip(
          value: '${carbsG.round()}',
          badgeChild: const Text(
            'G',
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: AppColors.carbs,
              height: 1.0,
            ),
          ),
        ),
      ],
    );
  }
}

class _HourTotalChip extends StatelessWidget {
  const _HourTotalChip({
    required this.value,
    required this.badgeChild,
  });

  final String value;
  final Widget badgeChild;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: AppTheme.numericStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(width: 3.5),
        Container(
          width: 18,
          height: 18,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: Color(0xFF23252C),
            shape: BoxShape.circle,
          ),
          child: badgeChild,
        ),
      ],
    );
  }
}

class _MacroBadge extends StatelessWidget {
  const _MacroBadge({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        text,
        style: AppTheme.numericStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _BatchActionsBar extends StatelessWidget {
  const _BatchActionsBar({
    required this.selectedCount,
    required this.allSelected,
    required this.onToggleSelectAll,
    this.onEditSingle,
    required this.onCopy,
    required this.onMove,
    required this.onMultiDateCopy,
    required this.onDelete,
  });

  final int selectedCount;
  final bool allSelected;
  final VoidCallback onToggleSelectAll;
  final VoidCallback? onEditSingle;
  final VoidCallback onCopy;
  final VoidCallback onMove;
  final VoidCallback onMultiDateCopy;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surfaceElevated,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppColors.calories, width: 1.2),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          children: [
            Text(
              '$selectedCount sélect.',
              style: AppTheme.numericStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.calories,
              ),
            ),
            const Spacer(),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: allSelected ? 'Désélectionner tout' : 'Tout sélectionner',
              onPressed: onToggleSelectAll,
              icon: Icon(
                LucideIcons.checkCheck,
                size: 18,
                color: allSelected ? AppColors.calories : AppColors.textPrimary,
              ),
            ),
            if (onEditSingle != null)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Éditer',
                onPressed: onEditSingle,
                icon: const Icon(LucideIcons.pencil, size: 17),
              ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Copier',
              onPressed: onCopy,
              icon: const Icon(LucideIcons.copy, size: 17),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Déplacer',
              onPressed: onMove,
              icon: const Icon(LucideIcons.arrowRightLeft, size: 17),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Copier vers plusieurs dates',
              onPressed: onMultiDateCopy,
              icon: const Icon(LucideIcons.calendarPlus, size: 17),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Supprimer',
              onPressed: onDelete,
              icon: const Icon(
                LucideIcons.trash2,
                size: 17,
                color: AppColors.error,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MultiDatePickerDialog extends StatefulWidget {
  const _MultiDatePickerDialog({required this.initialMonth});

  final DateTime initialMonth;

  @override
  State<_MultiDatePickerDialog> createState() => _MultiDatePickerDialogState();
}

class _MultiDatePickerDialogState extends State<_MultiDatePickerDialog> {
  late DateTime _focusedMonth;
  final Set<DateTime> _selectedDates = {};

  @override
  void initState() {
    super.initState();
    _focusedMonth = DateTime(widget.initialMonth.year, widget.initialMonth.month);
  }

  void _toggleDate(DateTime d) {
    final norm = DateTime(d.year, d.month, d.day);
    setState(() {
      if (_selectedDates.contains(norm)) {
        _selectedDates.remove(norm);
      } else {
        _selectedDates.add(norm);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final monthStart = DateTime(_focusedMonth.year, _focusedMonth.month, 1);
    final nextMonth = DateTime(_focusedMonth.year, _focusedMonth.month + 1, 1);
    final daysInMonth = nextMonth.subtract(const Duration(days: 1)).day;
    final leadingBlanks = monthStart.weekday - 1;
    final totalCells = leadingBlanks + daysInMonth;

    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: const Text('Copie multi-dates'),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  onPressed: () {
                    setState(() {
                      _focusedMonth = DateTime(
                        _focusedMonth.year,
                        _focusedMonth.month - 1,
                      );
                    });
                  },
                  icon: const Icon(LucideIcons.chevronLeft, size: 18),
                ),
                Text(
                  DateFormat('MMMM yyyy', 'fr_FR')
                      .format(monthStart)
                      .toUpperCase(),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                IconButton(
                  onPressed: () {
                    setState(() {
                      _focusedMonth = DateTime(
                        _focusedMonth.year,
                        _focusedMonth.month + 1,
                      );
                    });
                  },
                  icon: const Icon(LucideIcons.chevronRight, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                Text('L', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
                Text('M', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
                Text('M', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
                Text('J', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
                Text('V', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
                Text('S', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
                Text('D', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
              ],
            ),
            const SizedBox(height: 8),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                crossAxisSpacing: 4,
                mainAxisSpacing: 4,
              ),
              itemCount: totalCells,
              itemBuilder: (_, idx) {
                if (idx < leadingBlanks) return const SizedBox.shrink();
                final dayNum = idx - leadingBlanks + 1;
                final dayDate = DateTime(
                  monthStart.year,
                  monthStart.month,
                  dayNum,
                );
                final selected = _selectedDates.contains(dayDate);

                return InkWell(
                  onTap: () => _toggleDate(dayDate),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected
                          ? AppColors.calories
                          : AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: selected ? AppColors.calories : AppColors.border,
                      ),
                    ),
                    child: Text(
                      '$dayNum',
                      style: AppTheme.numericStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: selected
                            ? AppColors.background
                            : AppColors.textPrimary,
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        ElevatedButton(
          onPressed: _selectedDates.isEmpty
              ? null
              : () => Navigator.of(context).pop(_selectedDates),
          child: Text('Copier vers ${_selectedDates.length} jour(s)'),
        ),
      ],
    );
  }
}

class JournalEditLogSheet extends ConsumerStatefulWidget {
  const JournalEditLogSheet({
    super.key,
    required this.item,
    this.onServingUpdated,
    this.onDeleteConfirmed,
  });

  final FoodLogItemModel item;
  final VoidCallback? onServingUpdated;
  final VoidCallback? onDeleteConfirmed;

  @override
  ConsumerState<JournalEditLogSheet> createState() =>
      _JournalEditLogSheetState();
}

class _JournalEditLogSheetState extends ConsumerState<JournalEditLogSheet> {
  late final bool _isFreeEntry;
  late final bool _canCustomizeFood;
  late final bool _isRecipe;

  // Initial immutable-reference baseline for free entries (re-anchored only on manual macro edits)
  late final double _baseQtyG;
  late double _baseKcal;
  late double _baseProtein;
  late double _baseFat;
  late double _baseCarbs;

  // Initial per-100g values for normal foods / recipes
  late final double _initKcalPer100;
  late final double _initPPer100;
  late final double _initFPer100;
  late final double _initCPer100;

  late double _currentQtyG;
  double? _currentServingG;
  String? _currentServingLabel;
  late TimeOfDay _selectedTime;
  bool _isSaving = false;
  bool _isSharing = false;
  bool _isProgrammaticUpdate = false;

  late final TextEditingController _nameCtrl;
  late final TextEditingController _kcalCtrl;
  late final TextEditingController _pCtrl;
  late final TextEditingController _fCtrl;
  late final TextEditingController _cCtrl;

  String _formatMacroField(double value) {
    final rounded = (value * 10.0).round() / 10.0;
    if ((rounded - rounded.round()).abs() < 1e-6) {
      return rounded.round().toString();
    }
    return rounded.toStringAsFixed(1);
  }

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _isFreeEntry = item.foodId == null && item.recipeId == null;
    _canCustomizeFood = item.foodId != null;
    _isRecipe = item.recipeId != null;

    _baseQtyG = item.quantityG > 0 ? item.quantityG : 0.0;
    _currentQtyG = _baseQtyG;
    _currentServingG =
        _isRecipe ? item.recipeServingWeightG : item.servingSizeG;
    _currentServingLabel = _isRecipe ? null : item.servingLabel;

    _baseKcal = item.kcal;
    _baseProtein = item.proteinG;
    _baseFat = item.fatG;
    _baseCarbs = item.carbsG;

    final scale100 =
        (!_isFreeEntry && item.quantityG > 0) ? 100.0 / item.quantityG : 1.0;
    _initKcalPer100 = item.kcal * scale100;
    _initPPer100 = item.proteinG * scale100;
    _initFPer100 = item.fatG * scale100;
    _initCPer100 = item.carbsG * scale100;

    _nameCtrl = TextEditingController(text: item.displayName);
    _kcalCtrl = TextEditingController(
      text: _formatMacroField(_isFreeEntry ? _baseKcal : _initKcalPer100),
    );
    _pCtrl = TextEditingController(
      text: _formatMacroField(_isFreeEntry ? _baseProtein : _initPPer100),
    );
    _fCtrl = TextEditingController(
      text: _formatMacroField(_isFreeEntry ? _baseFat : _initFPer100),
    );
    _cCtrl = TextEditingController(
      text: _formatMacroField(_isFreeEntry ? _baseCarbs : _initCPer100),
    );

    final parts = item.loggedTime.split(':');
    _selectedTime = TimeOfDay(
      hour: int.tryParse(parts[0]) ?? 12,
      minute: int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0,
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _kcalCtrl.dispose();
    _pCtrl.dispose();
    _fCtrl.dispose();
    _cCtrl.dispose();
    super.dispose();
  }

  void _onQuantityChanged(double newQtyG) {
    _currentQtyG = newQtyG;

    if (_isFreeEntry && _baseQtyG > 0 && newQtyG > 0) {
      final ratio = newQtyG / _baseQtyG;
      _isProgrammaticUpdate = true;
      _kcalCtrl.text = _formatMacroField(_baseKcal * ratio);
      _pCtrl.text = _formatMacroField(_baseProtein * ratio);
      _fCtrl.text = _formatMacroField(_baseFat * ratio);
      _cCtrl.text = _formatMacroField(_baseCarbs * ratio);
      _isProgrammaticUpdate = false;
    }
    // Guard rail: if newQtyG <= 0 (temporarily cleared) or _baseQtyG <= 0 (no initial weight),
    // never overwrite _base* or zero out macro fields.
    setState(() {});
  }

  void _onMacroFieldChanged(String field, String raw) {
    if (_isProgrammaticUpdate) return;
    if (_isFreeEntry) {
      final parsed = parseFrDouble(raw);
      if (parsed != null && parsed >= 0) {
        final effectiveRatio =
            (_baseQtyG > 0 && _currentQtyG > 0) ? (_currentQtyG / _baseQtyG) : 1.0;
        final reanchored = parsed / effectiveRatio;
        switch (field) {
          case 'kcal':
            _baseKcal = reanchored;
            break;
          case 'protein':
            _baseProtein = reanchored;
            break;
          case 'fat':
            _baseFat = reanchored;
            break;
          case 'carbs':
            _baseCarbs = reanchored;
            break;
        }
      }
    }
    setState(() {});
  }

  double _parseField(TextEditingController ctrl, double fallback) {
    return parseFrDouble(ctrl.text) ?? fallback;
  }

  Future<void> _submit() async {
    final item = widget.item;
    final canSaveFree = _isFreeEntry && (_baseQtyG <= 0 || _currentQtyG > 0);
    if (_isSaving || (!_isFreeEntry && _currentQtyG <= 0) || (_isFreeEntry && !canSaveFree)) {
      return;
    }

    setState(() => _isSaving = true);
    try {
      final journalRepo = ref.read(journalRepositoryProvider);
      if (_isFreeEntry) {
        final fallbackRatio =
            (_baseQtyG > 0 && _currentQtyG > 0) ? (_currentQtyG / _baseQtyG) : 1.0;
        final finalKcal = _parseField(_kcalCtrl, _baseKcal * fallbackRatio);
        final finalP = _parseField(_pCtrl, _baseProtein * fallbackRatio);
        final finalF = _parseField(_fCtrl, _baseFat * fallbackRatio);
        final finalC = _parseField(_cCtrl, _baseCarbs * fallbackRatio);

        await journalRepo.updateLog(
          logId: item.id,
          customName: _nameCtrl.text.trim(),
          quantityG: _currentQtyG > 0 ? _currentQtyG : null,
          loggedTime: _selectedTime,
          kcal: finalKcal,
          proteinG: finalP,
          fatG: finalF,
          carbsG: finalC,
        );
      } else if (_canCustomizeFood) {
        final curKcalBase = _parseField(_kcalCtrl, _initKcalPer100);
        final curPBase = _parseField(_pCtrl, _initPPer100);
        final curFBase = _parseField(_fCtrl, _initFPer100);
        final curCBase = _parseField(_cCtrl, _initCPer100);

        final macrosChanged = _nameCtrl.text.trim() != item.displayName ||
            (curKcalBase - _initKcalPer100).abs() > 0.05 ||
            (curPBase - _initPPer100).abs() > 0.05 ||
            (curFBase - _initFPer100).abs() > 0.05 ||
            (curCBase - _initCPer100).abs() > 0.05;
        if (macrosChanged) {
          final customized = await ref
              .read(foodRepositoryProvider)
              .customizeFood(
                foodId: item.foodId!,
                name: _nameCtrl.text.trim(),
                kcalPer100g: curKcalBase,
                proteinPer100g: curPBase,
                fatPer100g: curFBase,
                carbsPer100g: curCBase,
              );
          await journalRepo.updateLog(
            logId: item.id,
            foodId: customized.id,
            quantityG: _currentQtyG,
            loggedTime: _selectedTime,
          );
        } else {
          await journalRepo.updateLog(
            logId: item.id,
            quantityG: _currentQtyG,
            loggedTime: _selectedTime,
          );
        }
      } else {
        await journalRepo.updateLog(
          logId: item.id,
          quantityG: _currentQtyG,
          loggedTime: _selectedTime,
        );
      }

      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de mettre à jour : $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _copyToHousehold() async {
    if (_isSharing || _isSaving) return;
    HapticFeedback.lightImpact();

    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Copier vers le foyer ?'),
        content: Text(
          'Copier « ${widget.item.displayName} » vers le foyer pour ce créneau ?',
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.group_add_outlined, size: 16),
            label: const Text('Copier'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isSharing = true);
    try {
      final result = await ref
          .read(journalRepositoryProvider)
          .shareLogWithHousehold(widget.item.id);
      if (!mounted) return;
      setState(() => _isSharing = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(formatHouseholdCopiedMessage(result.sharedWithNames)),
          backgroundColor: AppColors.success,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSharing = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('Impossible de copier vers le foyer : $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _confirmAndDelete() async {
    if (_isSaving || _isSharing) return;
    HapticFeedback.lightImpact();

    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Supprimer du journal ?'),
        content: Text(
          'Supprimer « ${widget.item.displayName} » du journal ?',
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.delete_outline, size: 16),
            label: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    widget.onDeleteConfirmed?.call();
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop('deleted');
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final canShareHousehold =
        ref.watch(profileProvider).valueOrNull?.canShareWithHousehold ?? false;
    final freeFallbackRatio =
        (_baseQtyG > 0 && _currentQtyG > 0) ? (_currentQtyG / _baseQtyG) : 1.0;

    final curKcalBase = _parseField(
      _kcalCtrl,
      _isFreeEntry ? _baseKcal * freeFallbackRatio : _initKcalPer100,
    );
    final curPBase = _parseField(
      _pCtrl,
      _isFreeEntry ? _baseProtein * freeFallbackRatio : _initPPer100,
    );
    final curFBase = _parseField(
      _fCtrl,
      _isFreeEntry ? _baseFat * freeFallbackRatio : _initFPer100,
    );
    final curCBase = _parseField(
      _cCtrl,
      _isFreeEntry ? _baseCarbs * freeFallbackRatio : _initCPer100,
    );

    final previewFactor = _isFreeEntry ? 1.0 : (_currentQtyG / 100.0);
    final canSubmit = !_isSaving &&
        (_isFreeEntry ? (_baseQtyG <= 0 || _currentQtyG > 0) : _currentQtyG > 0);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        computeEdgeToEdgeBottomPadding(
          context,
          closedExtra: 18,
          minClosedPadding: 28,
          keyboardExtra: 14,
        ),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                FoodCategoryAvatar(
                  name: item.displayName,
                  source: item.source,
                  category: item.category,
                  size: 38,
                  borderRadius: 10,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.displayName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (_isRecipe) ...[
                            const SizedBox(width: 8),
                            const FoodSourceBadge(source: 'recipe'),
                          ],
                        ],
                      ),
                      Builder(
                        builder: (_) {
                          final editMeta = buildJournalFoodMetaSubtitle(
                            name: item.displayName,
                            brand: item.brand,
                            stores: item.stores,
                            source: item.source,
                            recipePortionHint:
                                item.recipeServingWeightG != null &&
                                        item.recipeServingWeightG! > 0
                                    ? '${formatFrNumber(snapPortionValue(_currentQtyG, item.recipeServingWeightG!), decimals: 2)} ${formatPortionsWord(snapPortionValue(_currentQtyG, item.recipeServingWeightG!))}'
                                    : null,
                          );
                          if (editMeta == null) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              editMeta,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF94A3B8),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
                if (canShareHousehold) ...[
                  const SizedBox(width: 8),
                  Tooltip(
                    message: 'Copier vers le foyer',
                    child: Semantics(
                      button: true,
                      label: 'Copier vers le foyer',
                      child: Opacity(
                        opacity: _isSaving ? 0.5 : 1.0,
                        child: PressableScale(
                          onTap: () {
                            if (!_isSharing && !_isSaving) {
                              _copyToHousehold();
                            }
                          },
                          scale: 0.90,
                          haptic: false,
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            key: const ValueKey<String>(
                              'journal_edit_share_household_button',
                            ),
                            width: 36,
                            height: 36,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.11),
                                width: 0.9,
                              ),
                            ),
                            child: _isSharing
                                ? const SizedBox(
                                    width: 15,
                                    height: 15,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: AppColors.calories,
                                    ),
                                  )
                                : Icon(
                                    Icons.group_add_outlined,
                                    size: 18,
                                    color: AppColors.calories
                                        .withValues(alpha: 0.88),
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                Tooltip(
                  message: 'Supprimer',
                  child: Semantics(
                    button: true,
                    label: 'Supprimer',
                    child: Opacity(
                      opacity: (_isSaving || _isSharing) ? 0.5 : 1.0,
                      child: PressableScale(
                        onTap: () {
                          if (!_isSaving && !_isSharing) {
                            _confirmAndDelete();
                          }
                        },
                        scale: 0.90,
                        haptic: false,
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          key: const ValueKey<String>(
                            'journal_edit_delete_button',
                          ),
                          width: 36,
                          height: 36,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: const Color(0xFFEF4444)
                                  .withValues(alpha: 0.28),
                              width: 0.9,
                            ),
                          ),
                          child: const Icon(
                            Icons.delete_outline,
                            size: 18,
                            color: Color(0xFFF87171),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ColoredMacroInlineRow(
              prefix: 'Portion : ',
              kcal: curKcalBase * previewFactor,
              proteinG: curPBase * previewFactor,
              fatG: curFBase * previewFactor,
              carbsG: curCBase * previewFactor,
              fontSize: 13.5,
            ),
            const SizedBox(height: 14),
            PortionAwareQuantitySection(
              initialQuantityG: item.quantityG,
              servingWeightG: _currentServingG,
              servingLabel: _currentServingLabel,
              totalWeightG: item.recipeTotalWeightG,
              servingsCount: item.recipeServings,
              isRecipe: _isRecipe,
              allowEmptyInitial: _isFreeEntry,
              autofocus: false,
              onSaveServing:
                  (!_isRecipe && !_isFreeEntry && item.foodId != null)
                      ? (sizeG, label) async {
                          final updatedFood = await ref
                              .read(foodRepositoryProvider)
                              .updateFoodServing(
                                foodId: item.foodId!,
                                servingSizeG: sizeG,
                                servingLabel: label,
                              );
                          if (!mounted) return true;
                          setState(() {
                            _currentServingG = updatedFood.servingSizeG;
                            _currentServingLabel = updatedFood.servingLabel;
                          });
                          widget.onServingUpdated?.call();
                          return true;
                        }
                      : null,
              onQuantityChanged: _onQuantityChanged,
              trailingBesideInput: InkWell(
                onTap: () async {
                  final picked = await showTimePicker(
                    context: context,
                    useRootNavigator: true,
                    initialTime: _selectedTime,
                  );
                  if (picked != null && mounted) {
                    setState(() => _selectedTime = picked);
                  }
                },
                borderRadius: BorderRadius.circular(12),
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Heure',
                    prefixIcon: Icon(LucideIcons.clock, size: 16),
                  ),
                  child: Text(
                    '${_selectedTime.hour.toString().padLeft(2, '0')}:${_selectedTime.minute.toString().padLeft(2, '0')}',
                    style: AppTheme.numericStyle(fontSize: 15),
                  ),
                ),
              ),
            ),
            if (_canCustomizeFood || _isFreeEntry) ...[
              const SizedBox(height: 16),
              Text(
                _isFreeEntry
                    ? (_baseQtyG > 0
                        ? 'Valeurs de l’entrée (ajustées au poids)'
                        : 'Valeurs de l’entrée')
                    : 'Valeurs nutritionnelles (pour 100 g)',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(labelText: 'Nom'),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _kcalCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Kcal'),
                      onChanged: (v) => _onMacroFieldChanged('kcal', v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _pCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Prot (g)'),
                      onChanged: (v) => _onMacroFieldChanged('protein', v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _fCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Lip (g)'),
                      onChanged: (v) => _onMacroFieldChanged('fat', v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _cCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Glu (g)'),
                      onChanged: (v) => _onMacroFieldChanged('carbs', v),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 18),
            ElevatedButton(
              onPressed: canSubmit ? _submit : null,
              child: _isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.background,
                      ),
                    )
                  : const Text('Mettre à jour'),
            ),
          ],
        ),
      ),
    );
  }
}
