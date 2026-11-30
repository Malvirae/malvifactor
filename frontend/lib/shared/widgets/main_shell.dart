import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/network/dio_client.dart';
import 'package:malvifactor/core/router/app_router.dart';
import 'package:malvifactor/core/services/ota_update_service.dart';
import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/analytics/providers/analytics_provider.dart';
import 'package:malvifactor/features/auth/providers/auth_provider.dart';
import 'package:malvifactor/features/dashboard/providers/dashboard_provider.dart';
import 'package:malvifactor/features/food_logger/presentation/food_logger_sheet.dart';
import 'package:malvifactor/features/journal/presentation/journal_screen.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';
import 'package:malvifactor/features/strategy/presentation/strategy_screen.dart';

class MainShell extends ConsumerStatefulWidget {
  const MainShell({
    super.key,
    required this.navigationShell,
  });

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell>
    with SingleTickerProviderStateMixin {
  bool _otaChecked = false;
  bool _retryingConnection = false;
  late int _lastTabIndex;
  late final AnimationController _tabTransitionController;
  late final Animation<double> _tabOpacity;
  late final Animation<double> _tabScale;

  @override
  void initState() {
    super.initState();
    _lastTabIndex = widget.navigationShell.currentIndex;
    _tabTransitionController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 210),
      value: 1.0,
    );
    final curved = CurvedAnimation(
      parent: _tabTransitionController,
      curve: Curves.easeOutCubic,
    );
    _tabOpacity = Tween<double>(begin: 0.90, end: 1.0).animate(curved);
    _tabScale = Tween<double>(begin: 0.985, end: 1.0).animate(curved);
    if (OtaUpdateService.isSupported && !_otaChecked) {
      _otaChecked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          OtaUpdateService.checkAndPrompt(context);
        }
      });
    }
  }

  @override
  void dispose() {
    _tabTransitionController.dispose();
    super.dispose();
  }

  Future<void> _handleRetryConnection() async {
    if (_retryingConnection) return;
    setState(() => _retryingConnection = true);
    try {
      await ref.read(authProvider.notifier).retryConnection();
    } finally {
      if (mounted) {
        setState(() => _retryingConnection = false);
      }
    }
  }

  void _onSelectTab(int index) {
    if (index == 0) {
      ref.invalidate(dashboardProvider);
      ref.invalidate(fullMetricContextProvider);
    } else if (index == 1) {
      final activeDate = ref.read(journalDateProvider);
      ref.invalidate(journalDayByDateProvider(journalDateKey(activeDate)));
    } else if (index == 2) {
      ref.invalidate(strategyProvider);
    } else if (index == 3) {
      ref.read(profileProvider.notifier).load(silent: true);
    }

    final isSameTab = index == widget.navigationShell.currentIndex;
    if (!isSameTab) {
      HapticFeedback.selectionClick();
    }
    widget.navigationShell.goBranch(
      index,
      initialLocation: isSameTab,
    );
    if (isSameTab) {
      branchNavigatorKeys[index].currentState?.popUntil((r) => r.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentIndex = widget.navigationShell.currentIndex;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (_lastTabIndex != currentIndex) {
      _lastTabIndex = currentIndex;
      if (disableAnimations) {
        _tabTransitionController.value = 1.0;
      } else {
        _tabTransitionController.forward(from: 0.0);
      }
    }
    final activeJournalDate = ref.watch(journalDateProvider);
    final showStrategyBadge = ref.watch(strategyCheckinBadgeProvider);
    final isOffline = ref.watch(isOfflineProvider);

    ref.listen<bool>(isOfflineProvider, (previous, next) {
      if (previous == true && next == false && !_retryingConnection) {
        ref.read(authProvider.notifier).refreshActiveDataProviders();
      }
    });

    return Scaffold(
      body: Column(
        children: [
          if (isOffline)
            _OfflineStatusBanner(
              isRetrying: _retryingConnection,
              onRetry: _handleRetryConnection,
            ),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: isOffline,
              child: disableAnimations
                  ? widget.navigationShell
                  : FadeTransition(
                      opacity: _tabOpacity,
                      child: ScaleTransition(
                        scale: _tabScale,
                        child: widget.navigationShell,
                      ),
                    ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border, width: 1)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (currentIndex == 0 || currentIndex == 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: InkWell(
                    onTap: () => openFoodLoggerSheet(
                      context,
                      targetDate: activeJournalDate,
                      autoFocusSearch: true,
                    ),
                    borderRadius: BorderRadius.circular(24),
                    child: Container(
                      height: 42,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            LucideIcons.search,
                            size: 17,
                            color: AppColors.textSecondary,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Rechercher un aliment...',
                              style: TextStyle(
                                color: AppColors.textMuted,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            tooltip: 'Scanner un code-barres',
                            onPressed: () => openFoodLoggerSheet(
                              context,
                              targetDate: activeJournalDate,
                              openScannerDirectly: true,
                            ),
                            icon: const Icon(
                              Icons.qr_code_scanner_rounded,
                              size: 19,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              SizedBox(
                height: 60,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _NavItem(
                      icon: LucideIcons.layoutGrid,
                      label: 'Tableau',
                      selected: currentIndex == 0,
                      onTap: () => _onSelectTab(0),
                    ),
                    _NavItem(
                      icon: LucideIcons.apple,
                      label: 'Journal',
                      selected: currentIndex == 1,
                      onTap: () => _onSelectTab(1),
                    ),
                    PressableScale(
                      scale: 0.92,
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => openFoodLoggerSheet(
                        context,
                        targetDate: activeJournalDate,
                        autoFocusSearch: true,
                      ),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: AppColors.textPrimary,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.white.withValues(alpha: 0.14),
                              blurRadius: 10,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: const Icon(
                          LucideIcons.plus,
                          color: AppColors.background,
                          size: 24,
                        ),
                      ),
                    ),
                    _NavItem(
                      icon: LucideIcons.trendingUp,
                      label: 'Stratégie',
                      selected: currentIndex == 2,
                      showAlertBadge: showStrategyBadge,
                      onTap: () => _onSelectTab(2),
                    ),
                    _NavItem(
                      icon: LucideIcons.moreHorizontal,
                      label: 'Plus',
                      selected: currentIndex == 3,
                      onTap: () => _onSelectTab(3),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.showAlertBadge = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool showAlertBadge;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.textPrimary : AppColors.textMuted;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedScale(
              scale: selected ? 1.07 : 1.0,
              duration: disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutBack,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(icon, color: color, size: 20),
                  if (showAlertBadge)
                    Positioned(
                      right: -7,
                      top: -5,
                      child: Container(
                        width: 15,
                        height: 15,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF59E0B),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: AppColors.surface,
                            width: 1.5,
                          ),
                        ),
                        child: const Text(
                          '!',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 9.5,
                            height: 1.0,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 3),
            AnimatedDefaultTextStyle(
              duration: disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
              child: Text(label),
            ),
          ],
        ),
      ),
    );
  }
}

class _OfflineStatusBanner extends StatelessWidget {
  const _OfflineStatusBanner({
    required this.isRetrying,
    required this.onRetry,
  });

  final bool isRetrying;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    const amber = Color(0xFFF59E0B);
    return Material(
      color: const Color(0xFF1F1912),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: amber.withValues(alpha: 0.40),
              width: 1,
            ),
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              children: [
                const Icon(
                  LucideIcons.wifiOff,
                  size: 15,
                  color: amber,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Mode hors-ligne — impossible de joindre le serveur',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFFDE68A),
                      height: 1.2,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: isRetrying ? null : onRetry,
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: amber.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: amber.withValues(alpha: 0.55),
                      ),
                    ),
                    child: isRetrying
                        ? const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: amber,
                            ),
                          )
                        : const Text(
                            'Réessayer',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFFFCD34D),
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
