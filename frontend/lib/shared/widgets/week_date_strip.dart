import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/features/journal/providers/journal_providers.dart';

class _WeekStripScrollBehavior extends MaterialScrollBehavior {
  const _WeekStripScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.unknown,
      };
}

/// Smooth 1:1 horizontal PageView week strip (`L M M J V S D`) synchronized
/// with the Journal's daily timeline and backed by per-week cached indicators.
class WeekDateStrip extends StatelessWidget {
  const WeekDateStrip({
    super.key,
    required this.pageController,
    required this.anchorWeekMonday,
    required this.initialWeekPage,
    required this.selectedDate,
    required this.onDateSelected,
    required this.onWeekPageChanged,
    this.selectedDayHasLogsOverride,
  });

  final PageController pageController;
  final DateTime anchorWeekMonday;
  final int initialWeekPage;
  final DateTime selectedDate;
  final ValueChanged<DateTime> onDateSelected;
  final ValueChanged<int> onWeekPageChanged;

  /// Optional live override for [selectedDate] (e.g. immediately after an
  /// optimistic delete or fresh day load) so its pill border updates in 0 ms.
  final bool? selectedDayHasLogsOverride;

  DateTime _mondayForWeek(int weekIndex) =>
      journalAddDays(anchorWeekMonday, (weekIndex - initialWeekPage) * 7);

  @override
  Widget build(BuildContext context) {
    final normalizedSelected = normalizeJournalDate(selectedDate);
    final today = normalizeJournalDate(DateTime.now());

    return SizedBox(
      height: 66,
      child: ScrollConfiguration(
        behavior: const _WeekStripScrollBehavior(),
        child: PageView.builder(
          controller: pageController,
          allowImplicitScrolling: true,
          physics: const PageScrollPhysics(),
          onPageChanged: onWeekPageChanged,
          itemBuilder: (context, weekIndex) {
            final weekMonday = _mondayForWeek(weekIndex);
            final weekKey = journalDateKey(weekMonday);
            return RepaintBoundary(
              child: ClipRect(
                child: _WeekStripPage(
                  key: ValueKey<String>(weekKey),
                  weekMonday: weekMonday,
                  weekKey: weekKey,
                  selectedDate: normalizedSelected,
                  today: today,
                  selectedDayHasLogsOverride: selectedDayHasLogsOverride,
                  onDateSelected: onDateSelected,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _WeekStripPage extends ConsumerWidget {
  const _WeekStripPage({
    super.key,
    required this.weekMonday,
    required this.weekKey,
    required this.selectedDate,
    required this.today,
    required this.selectedDayHasLogsOverride,
    required this.onDateSelected,
  });

  final DateTime weekMonday;
  final String weekKey;
  final DateTime selectedDate;
  final DateTime today;
  final bool? selectedDayHasLogsOverride;
  final ValueChanged<DateTime> onDateSelected;

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loggedDaysAsync = ref.watch(journalWeekLoggedDaysProvider(weekKey));
    final loggedDayKeys = loggedDaysAsync.valueOrNull ?? const <String>{};
    final selectedKey = journalDateKey(selectedDate);

    final days = List<DateTime>.generate(
      7,
      (i) => journalAddDays(weekMonday, i),
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: days.map((day) {
        final dayKey = journalDateKey(day);
        final isSelected = _isSameDay(day, selectedDate);
        final isToday = _isSameDay(day, today);
        final hasLogs = (dayKey == selectedKey &&
                selectedDayHasLogsOverride != null)
            ? selectedDayHasLogsOverride!
            : loggedDayKeys.contains(dayKey);

        final weekdayShort = DateFormat('EE', 'fr_FR')
            .format(day)
            .replaceAll('.', '')
            .substring(0, 2);
        final capitalizedDay =
            weekdayShort[0].toUpperCase() + weekdayShort.substring(1);

        final Color fillColor;
        final Color borderColor;
        final double borderWidth;
        if (isSelected) {
          fillColor = const Color(0xFF232630);
          borderColor = hasLogs
              ? AppColors.calories.withValues(alpha: 0.72)
              : Colors.white.withValues(alpha: 0.24);
          borderWidth = 1.4;
        } else if (hasLogs) {
          fillColor = const Color(0xFF171920);
          borderColor = AppColors.calories.withValues(alpha: 0.45);
          borderWidth = 1.1;
        } else {
          fillColor = const Color(0xFF15171D);
          borderColor = Colors.white.withValues(alpha: 0.06);
          borderWidth = 0.9;
        }

        return Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              onDateSelected(day);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              margin: const EdgeInsets.symmetric(horizontal: 2.5),
              padding: const EdgeInsets.symmetric(vertical: 7),
              decoration: BoxDecoration(
                color: fillColor,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: borderColor,
                  width: borderWidth,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    '${day.day}',
                    style: AppTheme.numericStyle(
                      fontSize: 13.5,
                      fontWeight: isSelected || isToday
                          ? FontWeight.w800
                          : FontWeight.w600,
                      color: isSelected
                          ? AppColors.textPrimary
                          : isToday
                              ? AppColors.calories
                              : hasLogs
                                  ? const Color(0xFFE2E8F0)
                                  : AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 1.5),
                  Text(
                    capitalizedDay,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight:
                          isSelected ? FontWeight.w700 : FontWeight.w500,
                      color: isSelected
                          ? const Color(0xFFE2E8F0)
                          : AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: isSelected ? 4.5 : 3.5,
                    height: isSelected ? 4.5 : 3.5,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isSelected
                          ? const Color(0xFFF8FAFC)
                          : isToday
                              ? AppColors.calories.withValues(alpha: 0.65)
                              : Colors.transparent,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}
