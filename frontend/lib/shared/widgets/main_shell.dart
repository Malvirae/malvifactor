import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/network/dio_client.dart';
import 'package:malvifactor/core/router/app_router.dart';
import 'package:malvifactor/core/services/ota_update_service.dart';
import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/features/admin/data/admin_repository.dart';
import 'package:malvifactor/features/admin/presentation/admin_console_screen.dart';
import 'package:malvifactor/features/analytics/providers/analytics_provider.dart';
import 'package:malvifactor/features/auth/providers/auth_provider.dart';
import 'package:malvifactor/features/dashboard/providers/dashboard_provider.dart';
import 'package:malvifactor/features/food_logger/presentation/food_logger_sheet.dart';
import 'package:malvifactor/features/food_logger/presentation/meal_ai_estimate_sheet.dart';
import 'package:malvifactor/features/journal/presentation/journal_screen.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';
import 'package:malvifactor/features/strategy/presentation/strategy_screen.dart';
import 'package:malvifactor/shared/widgets/weight_entry_dialog.dart';

/// Shared geometry constants for the MainShell bottom navigation, cut-off dome,
/// and floating frosted-glass search bar so every scrollable tab maintains
/// exact bottom clearance without overlap.
const double kMainShellNavBarHeight = 58.0;
const double kMainShellDomeDiameter = 74.0;
const double kMainShellDomeProtrusion = 13.0;
const double kMainShellSearchBarGap = 11.0;
const double kMainShellSearchBarHeight = 46.0;

/// Vertical height above the bottom navigation bar occupied by the protruding
/// dome + gap + floating frosted-glass search bar (tabs 0 and 1).
const double kMainShellFloatingOverlayHeight = kMainShellDomeProtrusion +
    kMainShellSearchBarGap +
    kMainShellSearchBarHeight; // 70.0 px

/// Recommended bottom padding for scrollable lists inside tabs that show the
/// floating search bar (Dashboard, Journal, Analytics detail views).
const double kMainShellSearchBarListBottomPadding =
    kMainShellFloatingOverlayHeight + 22.0; // 92.0 px

/// Recommended bottom padding for scrollable lists inside tabs without the
/// floating search bar (Strategy, More), clearing the 13 px protruding dome.
const double kMainShellDomeListBottomPadding =
    kMainShellDomeProtrusion + 24.0; // 37.0 px

enum DomeRadialAction { scanner, aiEstimate, weight }

class _RadialActionSpec {
  const _RadialActionSpec({
    required this.action,
    required this.angleDeg,
    required this.label,
    required this.icon,
    required this.accentColor,
    this.useAiGradient = false,
  });

  final DomeRadialAction action;
  final double angleDeg;
  final String label;
  final IconData icon;
  final Color accentColor;
  final bool useAiGradient;
}

const List<_RadialActionSpec> _kRadialActionSpecs = [
  _RadialActionSpec(
    action: DomeRadialAction.scanner,
    angleDeg: -50.0,
    label: 'Scanner',
    icon: Icons.qr_code_scanner_rounded,
    accentColor: AppColors.calories,
  ),
  _RadialActionSpec(
    action: DomeRadialAction.aiEstimate,
    angleDeg: 0.0,
    label: 'IA ✨',
    icon: Icons.auto_awesome,
    accentColor: kAiAccentIndigo,
    useAiGradient: true,
  ),
  _RadialActionSpec(
    action: DomeRadialAction.weight,
    angleDeg: 50.0,
    label: 'Pesée',
    icon: Icons.monitor_weight_outlined,
    accentColor: AppColors.carbs,
  ),
];

const double kRadialArcRadius = 122.0;
const double _kRadialBubbleSize = 56.0;
const double kRadialHitRadius = 48.0;
const double _kDomeIconCenterOffsetFromTop = 36.0;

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

  final GlobalKey<CentralDomeRadialAnchorState> _domeRadialKey =
      GlobalKey<CentralDomeRadialAnchorState>();
  bool _isRadialMenuOpen = false;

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
    if (_isRadialMenuOpen) {
      _domeRadialKey.currentState?.dismissRadialMenu();
    }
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

  void _onDomeShortTap() {
    final activeJournalDate = ref.read(journalDateProvider);
    openFoodLoggerSheet(
      context,
      targetDate: activeJournalDate,
      autoFocusSearch: true,
    );
  }

  void _onDomeRadialAction(DomeRadialAction action) {
    if (!mounted) return;
    final activeJournalDate = ref.read(journalDateProvider);
    switch (action) {
      case DomeRadialAction.scanner:
        openFoodLoggerSheet(
          context,
          targetDate: activeJournalDate,
          openScannerDirectly: true,
        );
      case DomeRadialAction.aiEstimate:
        openFoodLoggerSheet(
          context,
          targetDate: activeJournalDate,
          openAiEstimateDirectly: true,
        );
      case DomeRadialAction.weight:
        showManualWeightDialog(context, ref);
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
    final appConfig = ref.watch(appConfigProvider).valueOrNull;
    final profileBanner =
        ref.watch(profileProvider).valueOrNull?.maintenanceBanner ?? '';
    final maintenanceBannerText =
        (appConfig?.maintenanceBanner.isNotEmpty ?? false)
            ? appConfig!.maintenanceBanner
            : profileBanner;
    final dismissedBanner = ref.watch(dismissedMaintenanceBannerProvider);
    final showMaintenanceBanner = maintenanceBannerText.isNotEmpty &&
        dismissedBanner != maintenanceBannerText;

    ref.listen<bool>(isOfflineProvider, (previous, next) {
      if (previous == true && next == false && !_retryingConnection) {
        ref.read(authProvider.notifier).refreshActiveDataProviders();
        ref.invalidate(appConfigProvider);
      }
    });

    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final navBarTotalHeight = kMainShellNavBarHeight + bottomInset;
    final showSearchBar = currentIndex == 0 || currentIndex == 1;
    final searchBarBottom =
        navBarTotalHeight + kMainShellDomeProtrusion + kMainShellSearchBarGap;

    return PopScope(
      canPop: !_isRadialMenuOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isRadialMenuOpen) {
          _domeRadialKey.currentState?.dismissRadialMenu();
        }
      },
      child: Scaffold(
        body: Column(
          children: [
            if (isOffline)
              _OfflineStatusBanner(
                isRetrying: _retryingConnection,
                onRetry: _handleRetryConnection,
              ),
            if (showMaintenanceBanner)
              _MaintenanceShellBanner(
                message: maintenanceBannerText,
                includeTopSafeArea: !isOffline,
                onDismiss: () => ref
                    .read(dismissedMaintenanceBannerProvider.notifier)
                    .state = maintenanceBannerText,
              ),
            Expanded(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // 1. Active tab content extends behind the floating search bar
                  //    and dome crest, ending cleanly at the solid bottom bar.
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    bottom: navBarTotalHeight,
                    child: MediaQuery.removePadding(
                      context: context,
                      removeTop: isOffline || showMaintenanceBanner,
                      removeBottom: true,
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

                  // 2. Subtle OLED fade concentrated strictly at the very bottom
                  //    seam (around the dome base / nav bar edge) so scrollable
                  //    cards remain clearly visible behind the frosted search pill.
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: navBarTotalHeight,
                    height: 30.0,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              AppColors.background.withValues(alpha: 0.0),
                              AppColors.background.withValues(alpha: 0.52),
                              AppColors.background.withValues(alpha: 0.86),
                            ],
                            stops: const [0.0, 0.55, 1.0],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // 3. Floating translucent smoked-glass search bar positioned
                  //    11 px above the protruding dome crest (never overlaps dome).
                  if (showSearchBar)
                    Positioned(
                      left: 14,
                      right: 14,
                      bottom: searchBarBottom,
                      child: FloatingGlassSearchBar(
                        onTapSearch: () => openFoodLoggerSheet(
                          context,
                          targetDate: activeJournalDate,
                          autoFocusSearch: true,
                        ),
                        onTapScanner: () => openFoodLoggerSheet(
                          context,
                          targetDate: activeJournalDate,
                          openScannerDirectly: true,
                        ),
                      ),
                    ),

                  // 4. Solid OLED bottom navigation bar with generous central gap.
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: navBarTotalHeight,
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        border: Border(
                          top: BorderSide(
                            color: Colors.white.withValues(alpha: 0.08),
                            width: 1,
                          ),
                        ),
                      ),
                      padding: EdgeInsets.only(bottom: bottomInset),
                      child: SizedBox(
                        height: kMainShellNavBarHeight,
                        child: Row(
                          children: [
                            Expanded(
                              child: _NavItem(
                                icon: LucideIcons.layoutGrid,
                                label: 'Tableau',
                                selected: currentIndex == 0,
                                onTap: () => _onSelectTab(0),
                              ),
                            ),
                            Expanded(
                              child: _NavItem(
                                icon: LucideIcons.apple,
                                label: 'Journal',
                                selected: currentIndex == 1,
                                onTap: () => _onSelectTab(1),
                              ),
                            ),
                            // Center space for the 74 px cut-off dome + breathing room.
                            const SizedBox(width: 84),
                            Expanded(
                              child: _NavItem(
                                icon: LucideIcons.trendingUp,
                                label: 'Stratégie',
                                selected: currentIndex == 2,
                                showAlertBadge: showStrategyBadge,
                                onTap: () => _onSelectTab(2),
                              ),
                            ),
                            Expanded(
                              child: _NavItem(
                                icon: LucideIcons.moreHorizontal,
                                label: 'Plus',
                                selected: currentIndex == 3,
                                onTap: () => _onSelectTab(3),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // 5. Cut-off central dome `+` button with pure hold-drag-release
                  //    radial action menu anchored at the bottom center of screen.
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: CentralDomeRadialAnchor(
                        key: _domeRadialKey,
                        visibleHeight:
                            navBarTotalHeight + kMainShellDomeProtrusion,
                        onShortTap: _onDomeShortTap,
                        onRadialAction: _onDomeRadialAction,
                        onMenuOpenChanged: (open) {
                          if (_isRadialMenuOpen != open && mounted) {
                            setState(() => _isRadialMenuOpen = open);
                          }
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Self-contained cut-off dome `+` anchor implementing the exact hold-drag-release
/// radial menu lifecycle:
/// - Short tap (`onTap`) -> [onShortTap]
/// - Long press (`onLongPressStart`) -> opens radial arc overlay (`hovered = null`)
/// - Drag (`onLongPressMoveUpdate`) -> highlights hovered bubble + selection haptic
/// - Release (`onLongPressEnd` / `onLongPressCancel`):
///   - On a bubble -> closes overlay immediately and triggers [onRadialAction]
///   - Outside any bubble (void or `+` dome) -> cancels & retracts immediately,
///     staying on the current screen with zero residual `onTap`.
class CentralDomeRadialAnchor extends StatefulWidget {
  const CentralDomeRadialAnchor({
    super.key,
    required this.visibleHeight,
    required this.onShortTap,
    required this.onRadialAction,
    this.onMenuOpenChanged,
  });

  final double visibleHeight;
  final VoidCallback onShortTap;
  final ValueChanged<DomeRadialAction> onRadialAction;
  final ValueChanged<bool>? onMenuOpenChanged;

  @override
  State<CentralDomeRadialAnchor> createState() =>
      CentralDomeRadialAnchorState();
}

class CentralDomeRadialAnchorState extends State<CentralDomeRadialAnchor>
    with SingleTickerProviderStateMixin {
  final GlobalKey _domeKey = GlobalKey();
  late final AnimationController _radialController;
  final ValueNotifier<int?> _hoveredRadialIndex = ValueNotifier<int?>(null);

  OverlayEntry? _radialOverlayEntry;
  bool _isRadialMenuOpen = false;
  bool _isClosingRadial = false;
  bool _longPressActive = false;
  DateTime? _lastLongPressEndAt;

  Offset _radialAnchorCenter = Offset.zero;
  Rect _domeGlobalRect = Rect.zero;
  double _domeBottomInset = 0.0;

  @override
  void initState() {
    super.initState();
    _radialController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      reverseDuration: const Duration(milliseconds: 170),
    );
  }

  @override
  void dispose() {
    _removeRadialOverlayImmediate();
    _hoveredRadialIndex.dispose();
    _radialController.dispose();
    super.dispose();
  }

  void _removeRadialOverlayImmediate() {
    _radialOverlayEntry?.remove();
    _radialOverlayEntry = null;
    _isRadialMenuOpen = false;
    _isClosingRadial = false;
    _longPressActive = false;
    _hoveredRadialIndex.value = null;
  }

  Offset _radialBubbleCenterForSpec(_RadialActionSpec spec) {
    final rad = spec.angleDeg * math.pi / 180.0;
    return Offset(
      _radialAnchorCenter.dx + kRadialArcRadius * math.sin(rad),
      _radialAnchorCenter.dy - kRadialArcRadius * math.cos(rad),
    );
  }

  int? _hitTestRadialBubble(Offset globalPos) {
    int? bestIdx;
    double bestDist = kRadialHitRadius;
    for (var i = 0; i < _kRadialActionSpecs.length; i++) {
      final center = _radialBubbleCenterForSpec(_kRadialActionSpecs[i]);
      final dist = (globalPos - center).distance;
      if (dist <= bestDist) {
        bestDist = dist;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  void _openRadialMenu() {
    if (_isRadialMenuOpen) return;
    final box = _domeKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;

    final topLeft = box.localToGlobal(Offset.zero);
    final size = box.size;
    _domeGlobalRect = topLeft & size;
    _radialAnchorCenter = Offset(
      topLeft.dx + size.width / 2,
      topLeft.dy + _kDomeIconCenterOffsetFromTop,
    );
    _domeBottomInset = MediaQuery.viewPaddingOf(context).bottom;

    HapticFeedback.lightImpact();
    _hoveredRadialIndex.value = null;
    _isClosingRadial = false;
    _longPressActive = true;
    _isRadialMenuOpen = true;
    widget.onMenuOpenChanged?.call(true);

    final overlay = Overlay.of(context, rootOverlay: true);
    _radialOverlayEntry = OverlayEntry(
      builder: (_) => _RadialActionOverlay(
        controller: _radialController,
        domeGlobalRect: _domeGlobalRect,
        anchorCenter: _radialAnchorCenter,
        bottomInset: _domeBottomInset,
        hoveredIndexListenable: _hoveredRadialIndex,
        onDismiss: () => dismissRadialMenu(),
        onSelectAction: _triggerRadialAction,
      ),
    );
    overlay.insert(_radialOverlayEntry!);

    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (disableAnim) {
      _radialController.value = 1.0;
    } else {
      _radialController.forward(from: 0.0);
    }
  }

  void _onLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    if (!_isRadialMenuOpen || _isClosingRadial) return;
    final hit = _hitTestRadialBubble(details.globalPosition);
    if (hit != _hoveredRadialIndex.value) {
      _hoveredRadialIndex.value = hit;
      if (hit != null) {
        HapticFeedback.selectionClick();
      }
    }
  }

  void _onLongPressEnd(LongPressEndDetails details) {
    _longPressActive = false;
    _lastLongPressEndAt = DateTime.now();
    if (!_isRadialMenuOpen || _isClosingRadial) return;

    final hitAtRelease = _hitTestRadialBubble(details.globalPosition);
    if (hitAtRelease != null) {
      _triggerRadialAction(_kRadialActionSpecs[hitAtRelease].action);
    } else {
      // Released in the void or back over the '+' dome -> cancel immediately.
      dismissRadialMenu();
    }
  }

  void _onLongPressCancel() {
    if (!_longPressActive && !_isRadialMenuOpen) return;
    _longPressActive = false;
    _lastLongPressEndAt = DateTime.now();
    if (_isRadialMenuOpen && !_isClosingRadial) {
      dismissRadialMenu();
    }
  }

  Future<void> dismissRadialMenu({bool immediate = false}) async {
    if (!_isRadialMenuOpen || _isClosingRadial) return;
    _isClosingRadial = true;
    _hoveredRadialIndex.value = null;

    final disableAnim =
        immediate || !mounted || MediaQuery.disableAnimationsOf(context);
    if (!disableAnim) {
      try {
        await _radialController.reverse();
      } catch (_) {
        // Safe fallback if disposed mid-animation.
      }
    } else {
      _radialController.value = 0.0;
    }

    _radialOverlayEntry?.remove();
    _radialOverlayEntry = null;
    _isClosingRadial = false;
    _isRadialMenuOpen = false;
    _longPressActive = false;
    widget.onMenuOpenChanged?.call(false);
  }

  Future<void> _triggerRadialAction(DomeRadialAction action) async {
    HapticFeedback.lightImpact();
    await dismissRadialMenu(immediate: true);
    if (!mounted) return;
    widget.onRadialAction(action);
  }

  void _onShortTap() {
    if (_isRadialMenuOpen || _longPressActive) return;
    final lastEnd = _lastLongPressEndAt;
    if (lastEnd != null &&
        DateTime.now().difference(lastEnd) <
            const Duration(milliseconds: 220)) {
      return;
    }
    HapticFeedback.lightImpact();
    widget.onShortTap();
  }

  @override
  Widget build(BuildContext context) {
    return CentralDomePlusButton(
      domeKey: _domeKey,
      visibleHeight: widget.visibleHeight,
      openProgress: _radialController,
      onTap: _onShortTap,
      onLongPressStart: (_) => _openRadialMenu(),
      onLongPressMoveUpdate: _onLongPressMoveUpdate,
      onLongPressEnd: _onLongPressEnd,
      onLongPressCancel: _onLongPressCancel,
    );
  }
}

/// Frosted smoked-glass floating search bar harmonized with the OLED black theme
/// and positioned cleanly above the protruding central `+` dome.
class FloatingGlassSearchBar extends StatelessWidget {
  const FloatingGlassSearchBar({
    super.key,
    required this.onTapSearch,
    required this.onTapScanner,
  });

  final VoidCallback onTapSearch;
  final VoidCallback onTapScanner;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.34),
            blurRadius: 16,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 11, sigmaY: 11),
          child: Material(
            color: const Color(0x66121622), // #121622 @ 40% opacity
            child: InkWell(
              onTap: onTapSearch,
              borderRadius: BorderRadius.circular(26),
              splashColor: Colors.white.withValues(alpha: 0.08),
              highlightColor: Colors.white.withValues(alpha: 0.04),
              child: Container(
                height: kMainShellSearchBarHeight,
                padding: const EdgeInsets.only(left: 16, right: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.14),
                    width: 1,
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      LucideIcons.search,
                      size: 17,
                      color: Color(0xFFD1D5DB),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Rechercher un aliment...',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Color(0xFFD1D5DB),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          shadows: [
                            Shadow(
                              color: Color(0x88000000),
                              blurRadius: 4,
                            ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      tooltip: 'Scanner un code-barres',
                      onPressed: onTapScanner,
                      icon: const Icon(
                        Icons.qr_code_scanner_rounded,
                        size: 19.5,
                        color: Color(0xFFE5E7EB),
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
  }
}

/// Large 74 px cut-off dome `+` button emerging organically from the bottom edge
/// of the display, protruding 13 px above the bottom navigation bar with a subtle
/// luminous double rim and soft dark separation shadow.
class CentralDomePlusButton extends StatefulWidget {
  const CentralDomePlusButton({
    super.key,
    this.domeKey,
    required this.visibleHeight,
    required this.openProgress,
    required this.onTap,
    this.onLongPressStart,
    this.onLongPressMoveUpdate,
    this.onLongPressEnd,
    this.onLongPressCancel,
  });

  final GlobalKey? domeKey;
  final double visibleHeight;
  final Animation<double> openProgress;
  final VoidCallback onTap;
  final GestureLongPressStartCallback? onLongPressStart;
  final GestureLongPressMoveUpdateCallback? onLongPressMoveUpdate;
  final GestureLongPressEndCallback? onLongPressEnd;
  final VoidCallback? onLongPressCancel;

  @override
  State<CentralDomePlusButton> createState() => _CentralDomePlusButtonState();
}

class _CentralDomePlusButtonState extends State<CentralDomePlusButton> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value || !mounted) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    return ClipRect(
      child: Padding(
        // Leave generous bleed on top/left/right for the shadow & rim glow,
        // while keeping bottom = 0 so the lower edge is sliced razor-clean.
        padding: const EdgeInsets.only(top: 18, left: 18, right: 18),
        child: GestureDetector(
          key: widget.domeKey,
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _setPressed(true),
          onTapUp: (_) => _setPressed(false),
          onTapCancel: () => _setPressed(false),
          onTap: widget.onTap,
          onLongPressStart: (details) {
            _setPressed(false);
            widget.onLongPressStart?.call(details);
          },
          onLongPressMoveUpdate: widget.onLongPressMoveUpdate,
          onLongPressEnd: widget.onLongPressEnd,
          onLongPressCancel: () {
            _setPressed(false);
            widget.onLongPressCancel?.call();
          },
          child: AnimatedScale(
            scale: (!disableAnim && _pressed) ? 0.94 : 1.0,
            alignment: Alignment.bottomCenter,
            duration: disableAnim
                ? Duration.zero
                : const Duration(milliseconds: 100),
            curve: Curves.easeOutCubic,
            child: _DomeVisualShell(
              visibleHeight: widget.visibleHeight,
              openProgress: widget.openProgress,
            ),
          ),
        ),
      ),
    );
  }
}

class _DomeVisualShell extends StatelessWidget {
  const _DomeVisualShell({
    required this.visibleHeight,
    required this.openProgress,
  });

  final double visibleHeight;
  final Animation<double> openProgress;

  @override
  Widget build(BuildContext context) {
    const double outerRadius = kMainShellDomeDiameter / 2; // 37.0
    const double outerRingThickness = 1.5;
    const double groovePadding = 2.5;
    const double innerRadius =
        outerRadius - outerRingThickness - groovePadding; // 33.0
    final double extendedHeight = visibleHeight + 14.0;

    return SizedBox(
      width: kMainShellDomeDiameter,
      height: visibleHeight,
      child: OverflowBox(
        alignment: Alignment.topCenter,
        minWidth: kMainShellDomeDiameter,
        maxWidth: kMainShellDomeDiameter,
        minHeight: extendedHeight,
        maxHeight: extendedHeight,
        child: AnimatedBuilder(
          animation: openProgress,
          builder: (context, _) {
            final t = openProgress.value.clamp(0.0, 1.0);
            final topRimStart = Color.lerp(
              Colors.white.withValues(alpha: 0.36),
              AppColors.calories.withValues(alpha: 0.92),
              t,
            )!;
            final topRimMid = Color.lerp(
              AppColors.calories.withValues(alpha: 0.28),
              kAiAccentIndigo.withValues(alpha: 0.55),
              t,
            )!;
            final crownTopColor = Color.lerp(
              const Color(0xFF2B3242),
              const Color(0xFF22364A),
              t,
            )!;

            return Semantics(
              button: true,
              label: t > 0.5
                  ? 'Fermer le menu rapide'
                  : 'Ajouter un aliment (appui long pour le menu rapide)',
              child: Container(
                width: kMainShellDomeDiameter,
                height: extendedHeight,
                decoration: BoxDecoration(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(outerRadius),
                  ),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      topRimStart,
                      topRimMid,
                      Colors.white.withValues(alpha: 0.05),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.24, 0.62, 0.92],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.72),
                      blurRadius: 16,
                      spreadRadius: 1,
                      offset: const Offset(0, -3),
                    ),
                    BoxShadow(
                      color: AppColors.calories.withValues(
                        alpha: 0.12 + 0.18 * t,
                      ),
                      blurRadius: 14,
                      offset: const Offset(0, -2),
                    ),
                  ],
                ),
                padding: const EdgeInsets.fromLTRB(
                  outerRingThickness,
                  outerRingThickness,
                  outerRingThickness,
                  0,
                ),
                child: Container(
                  decoration: const BoxDecoration(
                    color: Color(0xFF0C0E13),
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(outerRadius - outerRingThickness),
                    ),
                  ),
                  padding: const EdgeInsets.fromLTRB(
                    groovePadding,
                    groovePadding,
                    groovePadding,
                    0,
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(innerRadius),
                      ),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12 + 0.10 * t),
                        width: 0.9,
                      ),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          crownTopColor,
                          const Color(0xFF181C26),
                          const Color(0xFF10131A),
                        ],
                        stops: const [0.0, 0.45, 0.95],
                      ),
                    ),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        // Center the 28 px '+' inside the visible upper curve
                        // (36 px from top crest -> always above gesture bar).
                        padding: const EdgeInsets.only(top: 17.5),
                        child: Transform.rotate(
                          angle: t * (math.pi / 4),
                          child: Icon(
                            Icons.add_rounded,
                            size: 28,
                            color: Color.lerp(
                              const Color(0xFFF8FAFC),
                              AppColors.calories,
                              t * 0.25,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _RadialActionOverlay extends StatelessWidget {
  const _RadialActionOverlay({
    required this.controller,
    required this.domeGlobalRect,
    required this.anchorCenter,
    required this.bottomInset,
    required this.hoveredIndexListenable,
    required this.onDismiss,
    required this.onSelectAction,
  });

  final AnimationController controller;
  final Rect domeGlobalRect;
  final Offset anchorCenter;
  final double bottomInset;
  final ValueNotifier<int?> hoveredIndexListenable;
  final VoidCallback onDismiss;
  final ValueChanged<DomeRadialAction> onSelectAction;

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final backdropAnim = CurvedAnimation(
      parent: controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Dimmed & lightly blurred backdrop
          AnimatedBuilder(
            animation: backdropAnim,
            builder: (context, _) {
              final t = backdropAnim.value.clamp(0.0, 1.0);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onDismiss,
                child: BackdropFilter(
                  filter: ImageFilter.blur(
                    sigmaX: 6.0 * t,
                    sigmaY: 6.0 * t,
                  ),
                  child: Container(
                    color: Colors.black.withValues(alpha: 0.50 * t),
                  ),
                ),
              );
            },
          ),

          // 3 symmetrical radial bubbles with 35 ms cascade & Curves.easeOutBack
          for (var i = 0; i < _kRadialActionSpecs.length; i++)
            _RadialActionBubbleItem(
              index: i,
              spec: _kRadialActionSpecs[i],
              controller: controller,
              anchorCenter: anchorCenter,
              disableAnimations: disableAnim,
              hoveredIndexListenable: hoveredIndexListenable,
              onTap: () => onSelectAction(_kRadialActionSpecs[i].action),
            ),

          // Synchronized crisp dome button sitting on top of the blurred backdrop,
          // smoothly rotating '+' -> '×'.
          Positioned(
            left: domeGlobalRect.left - 18,
            top: domeGlobalRect.top - 18,
            width: domeGlobalRect.width + 36,
            height: domeGlobalRect.height + 18,
            child: ClipRect(
              child: Padding(
                padding: const EdgeInsets.only(top: 18, left: 18, right: 18),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onDismiss,
                  child: _DomeVisualShell(
                    visibleHeight: domeGlobalRect.height,
                    openProgress: controller,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RadialActionBubbleItem extends StatelessWidget {
  const _RadialActionBubbleItem({
    required this.index,
    required this.spec,
    required this.controller,
    required this.anchorCenter,
    required this.disableAnimations,
    required this.hoveredIndexListenable,
    required this.onTap,
  });

  final int index;
  final _RadialActionSpec spec;
  final AnimationController controller;
  final Offset anchorCenter;
  final bool disableAnimations;
  final ValueNotifier<int?> hoveredIndexListenable;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final rad = spec.angleDeg * math.pi / 180.0;
    final targetOffset = Offset(
      kRadialArcRadius * math.sin(rad),
      -kRadialArcRadius * math.cos(rad),
    );

    // 35 ms stagger across 300 ms total animation duration.
    final double startFraction = (index * 35.0 / 300.0).clamp(0.0, 0.5);
    final double endFraction = ((225.0 + index * 35.0) / 300.0).clamp(0.6, 1.0);
    final curved = CurvedAnimation(
      parent: controller,
      curve: Interval(startFraction, endFraction, curve: Curves.easeOutBack),
      reverseCurve: Curves.easeInCubic,
    );

    const double itemBoxWidth = 88.0;
    const double itemBoxHeight = 84.0;
    const double bubbleCenterYInBox = _kRadialBubbleSize / 2;

    return AnimatedBuilder(
      animation: Listenable.merge([curved, hoveredIndexListenable]),
      builder: (context, _) {
        final rawT = disableAnimations ? controller.value : curved.value;
        final opacity = rawT.clamp(0.0, 1.0);
        final scale = (0.35 + 0.65 * rawT).clamp(0.0, 1.25);
        final currentCenter = anchorCenter + targetOffset * rawT;
        final isHovered = hoveredIndexListenable.value == index;

        return Positioned(
          left: currentCenter.dx - itemBoxWidth / 2,
          top: currentCenter.dy - bubbleCenterYInBox,
          width: itemBoxWidth,
          height: itemBoxHeight,
          child: Opacity(
            opacity: opacity,
            child: Transform.scale(
              scale: scale,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedScale(
                      scale: (!disableAnimations && isHovered) ? 1.12 : 1.0,
                      duration: disableAnimations
                          ? Duration.zero
                          : const Duration(milliseconds: 110),
                      curve: Curves.easeOutCubic,
                      child: Container(
                        width: _kRadialBubbleSize,
                        height: _kRadialBubbleSize,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: spec.useAiGradient
                              ? kAiPrimaryGradient
                              : LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Color.lerp(
                                      AppColors.surfaceElevated,
                                      spec.accentColor,
                                      isHovered ? 0.34 : 0.16,
                                    )!,
                                    const Color(0xFF12151E),
                                  ],
                                ),
                          border: Border.all(
                            color: spec.useAiGradient
                                ? Colors.white.withValues(
                                    alpha: isHovered ? 0.92 : 0.38,
                                  )
                                : spec.accentColor.withValues(
                                    alpha: isHovered ? 1.0 : 0.60,
                                  ),
                            width: isHovered ? 2.1 : 1.35,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.55),
                              blurRadius: 14,
                              offset: const Offset(0, 5),
                            ),
                            BoxShadow(
                              color: spec.accentColor.withValues(
                                alpha: isHovered ? 0.52 : 0.24,
                              ),
                              blurRadius: isHovered ? 22 : 12,
                              spreadRadius: isHovered ? 1.5 : 0,
                            ),
                          ],
                        ),
                        child: Icon(
                          spec.icon,
                          size: 24,
                          color: spec.useAiGradient
                              ? AppColors.background
                              : spec.accentColor,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xD90B0C0E),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: isHovered
                              ? spec.accentColor.withValues(alpha: 0.72)
                              : Colors.white.withValues(alpha: 0.10),
                          width: 0.8,
                        ),
                      ),
                      child: Text(
                        spec.label,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: isHovered
                              ? Colors.white
                              : AppColors.textPrimary,
                          height: 1.1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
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
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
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
            FittedBox(
              fit: BoxFit.scaleDown,
              child: AnimatedDefaultTextStyle(
                duration: disableAnimations
                    ? Duration.zero
                    : const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
                child: Text(label, maxLines: 1, softWrap: false),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MaintenanceShellBanner extends StatelessWidget {
  const _MaintenanceShellBanner({
    required this.message,
    required this.includeTopSafeArea,
    required this.onDismiss,
  });

  final String message;
  final bool includeTopSafeArea;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF191928),
      child: SafeArea(
        top: includeTopSafeArea,
        bottom: false,
        child: MaintenanceBannerPreview(
          message: message,
          onDismiss: onDismiss,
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
