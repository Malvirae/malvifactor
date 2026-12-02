import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Revealed width of the OLED dark-red delete action behind a Journal food card.
const double kJournalSwipeRevealActionWidth = 88.0;

/// Minimum horizontal travel (px) before locking a swipe-to-reveal gesture.
const double _kHorizontalSlop = 14.0;

/// Strict ratio `|dx| >= |dy| * 1.4` required to accept a horizontal reveal drag,
/// ensuring diagonal vertical scrolling on the timeline never twitches a card.
const double _kHorizontalDominanceRatio = 1.4;

/// Maximum rubber-band overdrag past [kJournalSwipeRevealActionWidth].
const double _kMaxRubberBandOverdrag = 26.0;

/// Horizontal-only gesture recognizer tuned for iOS-style Swipe-to-Reveal cards
/// inside a vertical [ListView] nested in a horizontal [PageView]:
/// - Immediately rejects vertical / diagonal scrolling (`|dy| >= |dx| * 0.85`).
/// - Rejects right-swipes on a closed card so the parent [PageView] can still
///   navigate cleanly to the previous day.
/// - Accepts left-swipes (to reveal) and right-swipes on an open card (to close).
class _SwipeRevealHorizontalDragRecognizer
    extends OneSequenceGestureRecognizer {
  _SwipeRevealHorizontalDragRecognizer({
    required this.isOpen,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDragCancel,
    super.debugOwner,
  });

  bool Function() isOpen;
  VoidCallback onDragStart;
  ValueChanged<double> onDragUpdate;
  ValueChanged<double> onDragEnd;
  VoidCallback onDragCancel;

  int? _pointer;
  Offset? _startPosition;
  bool _accepted = false;
  VelocityTracker? _velocityTracker;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _startPosition = event.position;
    _accepted = false;
    _velocityTracker = VelocityTracker.withKind(event.kind);
    _velocityTracker!.addPosition(event.timeStamp, event.position);
    startTrackingPointer(event.pointer, event.transform);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;

    if (event is PointerMoveEvent) {
      _velocityTracker?.addPosition(event.timeStamp, event.position);

      if (!_accepted) {
        final start = _startPosition;
        if (start == null) return;
        final dx = event.position.dx - start.dx;
        final dy = event.position.dy - start.dy;
        final absDx = dx.abs();
        final absDy = dy.abs();

        // Reject early when the gesture is vertical or predominantly diagonal.
        if (absDy > _kHorizontalSlop && absDy >= absDx * 0.85) {
          _rejectAndStop(event.pointer);
          return;
        }

        if (absDx >= _kHorizontalSlop) {
          // Require clear horizontal dominance over vertical drift.
          if (absDx < absDy * _kHorizontalDominanceRatio) {
            _rejectAndStop(event.pointer);
            return;
          }

          // When closed, let right-swipes fall through to the day PageView.
          if (!isOpen() && dx > 0) {
            _rejectAndStop(event.pointer);
            return;
          }

          _accepted = true;
          resolve(GestureDisposition.accepted);
          onDragStart();
          onDragUpdate(event.delta.dx);
        }
      } else {
        onDragUpdate(event.delta.dx);
      }
    } else if (event is PointerUpEvent) {
      final wasAccepted = _accepted;
      final velocityX =
          _velocityTracker?.getVelocity().pixelsPerSecond.dx ?? 0.0;
      if (!wasAccepted) {
        resolve(GestureDisposition.rejected);
      }
      _resetState();
      stopTrackingPointer(event.pointer);
      if (wasAccepted) {
        onDragEnd(velocityX);
      }
    } else if (event is PointerCancelEvent) {
      final wasAccepted = _accepted;
      if (!wasAccepted) {
        resolve(GestureDisposition.rejected);
      }
      _resetState();
      stopTrackingPointer(event.pointer);
      if (wasAccepted) {
        onDragCancel();
      }
    }
  }

  void _rejectAndStop(int pointer) {
    resolve(GestureDisposition.rejected);
    _resetState();
    stopTrackingPointer(pointer);
  }

  void _resetState() {
    _pointer = null;
    _startPosition = null;
    _accepted = false;
    _velocityTracker = null;
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer == _pointer) {
      final wasAccepted = _accepted;
      _resetState();
      if (wasAccepted) {
        onDragCancel();
      }
    }
    super.rejectGesture(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'swipe_reveal_horizontal_drag';
}

/// iOS-style Swipe-to-Reveal wrapper for Journal food cards.
///
/// Swiping left slides the foreground card by [actionWidth] (~88 px) to reveal
/// an OLED dark-red rounded `Supprimer` button behind it. Pulling hard to the
/// left edge applies damped rubber-band resistance and springs cleanly back to
/// [actionWidth] — it **never** auto-deletes on swipe.
///
/// Deletion fires strictly on explicit tap of the revealed `Supprimer` button.
class SwipeToRevealDeleteCard extends StatefulWidget {
  const SwipeToRevealDeleteCard({
    super.key,
    required this.itemId,
    required this.openItemIdNotifier,
    required this.onDelete,
    required this.child,
    this.actionWidth = kJournalSwipeRevealActionWidth,
    this.borderRadius = 12.0,
  });

  final String itemId;
  final ValueNotifier<String?> openItemIdNotifier;
  final VoidCallback onDelete;
  final Widget child;
  final double actionWidth;
  final double borderRadius;

  @override
  State<SwipeToRevealDeleteCard> createState() =>
      _SwipeToRevealDeleteCardState();
}

class _SwipeToRevealDeleteCardState extends State<SwipeToRevealDeleteCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// Current horizontal translation (`0.0` = closed, `-actionWidth` = open,
  /// down to `-(actionWidth + _kMaxRubberBandOverdrag)` under rubber-band drag).
  double _dragOffset = 0.0;

  /// Raw unclamped drag accumulator during an active finger gesture so
  /// rubber-band resistance feels smooth both pulling and easing back.
  double _rawDragOffset = 0.0;

  bool _isDragging = false;
  bool _isOpen = false;
  bool _deleteTriggered = false;

  Animation<double>? _snapAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 210),
    )..addListener(_onAnimationTick);
    widget.openItemIdNotifier.addListener(_onExternalOpenChanged);
  }

  @override
  void didUpdateWidget(covariant SwipeToRevealDeleteCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.openItemIdNotifier != widget.openItemIdNotifier) {
      oldWidget.openItemIdNotifier.removeListener(_onExternalOpenChanged);
      widget.openItemIdNotifier.addListener(_onExternalOpenChanged);
    }
    if (oldWidget.itemId != widget.itemId) {
      _deleteTriggered = false;
      if (_dragOffset != 0.0 || _isOpen) {
        _controller.stop();
        _dragOffset = 0.0;
        _rawDragOffset = 0.0;
        _isOpen = false;
      }
    }
  }

  @override
  void dispose() {
    widget.openItemIdNotifier.removeListener(_onExternalOpenChanged);
    _controller.removeListener(_onAnimationTick);
    _controller.dispose();
    super.dispose();
  }

  void _onAnimationTick() {
    final anim = _snapAnimation;
    if (anim == null) return;
    if (mounted) {
      setState(() {
        _dragOffset = anim.value;
      });
    }
  }

  void _onExternalOpenChanged() {
    if (!mounted || _isDragging) return;
    if (widget.openItemIdNotifier.value != widget.itemId &&
        (_isOpen || _dragOffset < -0.5)) {
      _animateTo(0.0, markOpen: false, notifyCoordinator: false);
    }
  }

  double _applyRubberBand(double raw) {
    if (raw >= 0.0) return 0.0;
    final limit = widget.actionWidth;
    if (raw >= -limit) return raw;
    final overdrag = (-raw) - limit;
    final damped =
        _kMaxRubberBandOverdrag * (1.0 - math.exp(-overdrag / 55.0));
    return -(limit + damped);
  }

  void _handleDragStart() {
    _controller.stop();
    _isDragging = true;
    _rawDragOffset = _dragOffset;
    // Close any other currently open row as soon as this card begins sliding.
    if (widget.openItemIdNotifier.value != null &&
        widget.openItemIdNotifier.value != widget.itemId) {
      widget.openItemIdNotifier.value = widget.itemId;
    }
  }

  void _handleDragUpdate(double deltaX) {
    if (!mounted) return;
    _rawDragOffset = (_rawDragOffset + deltaX).clamp(-320.0, 0.0);
    final nextOffset = _applyRubberBand(_rawDragOffset);
    if ((nextOffset - _dragOffset).abs() > 0.01) {
      setState(() {
        _dragOffset = nextOffset;
      });
    }
  }

  void _handleDragEnd(double velocityX) {
    _isDragging = false;
    final shouldOpen = _shouldLatchOpen(velocityX);
    final wasOpen = _isOpen;

    if (shouldOpen) {
      if (!wasOpen) {
        HapticFeedback.selectionClick();
      }
      _animateTo(
        -widget.actionWidth,
        markOpen: true,
        notifyCoordinator: true,
      );
    } else {
      _animateTo(
        0.0,
        markOpen: false,
        notifyCoordinator: true,
      );
    }
  }

  void _handleDragCancel() {
    _isDragging = false;
    final target = _isOpen ? -widget.actionWidth : 0.0;
    _animateTo(target, markOpen: _isOpen, notifyCoordinator: false);
  }

  bool _shouldLatchOpen(double velocityX) {
    // Fast right flick always closes cleanly.
    if (velocityX > 260.0) return false;
    // Fast left flick latches open (never deletes!).
    if (velocityX < -320.0) return true;
    // Otherwise threshold at 42% of actionWidth.
    return _dragOffset <= -(widget.actionWidth * 0.42);
  }

  void _animateTo(
    double target, {
    required bool markOpen,
    required bool notifyCoordinator,
  }) {
    _isOpen = markOpen;
    if (notifyCoordinator) {
      if (markOpen) {
        if (widget.openItemIdNotifier.value != widget.itemId) {
          widget.openItemIdNotifier.value = widget.itemId;
        }
      } else if (widget.openItemIdNotifier.value == widget.itemId) {
        widget.openItemIdNotifier.value = null;
      }
    }

    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (disableAnim || (_dragOffset - target).abs() < 0.5) {
      _controller.stop();
      setState(() {
        _dragOffset = target;
        _rawDragOffset = target;
      });
      return;
    }

    _snapAnimation = Tween<double>(
      begin: _dragOffset,
      end: target,
    ).animate(
      CurvedAnimation(
        parent: _controller,
        curve: Curves.easeOutCubic,
      ),
    );
    _controller.forward(from: 0.0);
  }

  void _close() {
    _animateTo(0.0, markOpen: false, notifyCoordinator: true);
  }

  void _handleDeleteTap() {
    if (_deleteTriggered) return;
    _deleteTriggered = true;
    HapticFeedback.mediumImpact();
    if (widget.openItemIdNotifier.value == widget.itemId) {
      widget.openItemIdNotifier.value = null;
    }
    widget.onDelete();
  }

  @override
  Widget build(BuildContext context) {
    final revealedPx = -_dragOffset;
    final showAction = revealedPx > 0.5;
    final actionOpacity = (revealedPx / 18.0).clamp(0.0, 1.0);
    final actionSlotWidth = math.max(widget.actionWidth, revealedPx);

    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        _SwipeRevealHorizontalDragRecognizer:
            GestureRecognizerFactoryWithHandlers<
                _SwipeRevealHorizontalDragRecognizer>(
          () => _SwipeRevealHorizontalDragRecognizer(
            isOpen: () => _isOpen || _dragOffset < -0.5,
            onDragStart: _handleDragStart,
            onDragUpdate: _handleDragUpdate,
            onDragEnd: _handleDragEnd,
            onDragCancel: _handleDragCancel,
            debugOwner: this,
          ),
          (_SwipeRevealHorizontalDragRecognizer instance) {
            instance.isOpen = () => _isOpen || _dragOffset < -0.5;
            instance.onDragStart = _handleDragStart;
            instance.onDragUpdate = _handleDragUpdate;
            instance.onDragEnd = _handleDragEnd;
            instance.onDragCancel = _handleDragCancel;
          },
        ),
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        child: Stack(
          children: [
            if (showAction)
              Positioned(
                top: 0,
                bottom: 0,
                right: 0,
                width: actionSlotWidth,
                child: Opacity(
                  opacity: actionOpacity,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Semantics(
                      button: true,
                      label: 'Supprimer',
                      child: Material(
                        color: const Color(0xFF5C151B),
                        shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(widget.borderRadius),
                          side: BorderSide(
                            color: const Color(0xFFEF4444)
                                .withValues(alpha: 0.48),
                            width: 1.0,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: ValueKey<String>(
                            'journal_swipe_delete_btn_${widget.itemId}',
                          ),
                          onTap: _handleDeleteTap,
                          splashColor: const Color(0xFFEF4444)
                              .withValues(alpha: 0.24),
                          highlightColor: const Color(0xFFEF4444)
                              .withValues(alpha: 0.14),
                          child: const Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 4,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  mainAxisAlignment: MainAxisAlignment.center,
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
                      ),
                    ),
                  ),
                ),
              ),
            Transform.translate(
              key: ValueKey<String>('journal_swipe_fg_${widget.itemId}'),
              offset: Offset(_dragOffset, 0),
              child: Stack(
                children: [
                  widget.child,
                  if (_isOpen)
                    Positioned.fill(
                      child: GestureDetector(
                        key: ValueKey<String>(
                          'journal_swipe_close_overlay_${widget.itemId}',
                        ),
                        behavior: HitTestBehavior.opaque,
                        onTap: _close,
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
