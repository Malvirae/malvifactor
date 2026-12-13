import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'package:malvifactor/core/theme/app_theme.dart';

/// Returns `true` when [type] uses the software numeric/decimal keypad
/// (covering `TextInputType.number` and `TextInputType.numberWithOptions`).
bool isNumericTextInputType(TextInputType type) {
  return type.index == TextInputType.number.index;
}

/// Wraps [child] at the app root (`MaterialApp.builder`) to render a discreet
/// OLED-themed `OK` done toolbar directly above the iOS numeric/decimal
/// keyboard (`!kIsWeb && Platform.isIOS`).
///
/// On Android and Web (or when the focused field is not numeric), [child] is
/// returned with zero visual or behavioral overhead.
class IosNumericKeyboardAccessory extends StatefulWidget {
  const IosNumericKeyboardAccessory({
    super.key,
    required this.child,
    this.enabledOverride,
    this.keyboardHeightOverride,
  });

  final Widget child;
  final bool? enabledOverride;
  final double? keyboardHeightOverride;

  @override
  State<IosNumericKeyboardAccessory> createState() =>
      _IosNumericKeyboardAccessoryState();
}

class _IosNumericKeyboardAccessoryState
    extends State<IosNumericKeyboardAccessory> {
  bool _hasNumericFocus = false;
  bool _isActive = true;
  bool _postFrameScheduled = false;

  bool get _isEnabled =>
      widget.enabledOverride ?? (!kIsWeb && Platform.isIOS);

  @override
  void initState() {
    super.initState();
    _isActive = true;
    FocusManager.instance.addListener(_onFocusChanged);
    _hasNumericFocus = _isEnabled && _detectNumericFocus();
  }

  @override
  void didUpdateWidget(covariant IosNumericKeyboardAccessory oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabledOverride != widget.enabledOverride) {
      _hasNumericFocus = _isEnabled && _detectNumericFocus();
    }
  }

  @override
  void deactivate() {
    _isActive = false;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _isActive = true;
    _scheduleFocusSync();
  }

  @override
  void dispose() {
    _isActive = false;
    FocusManager.instance.removeListener(_onFocusChanged);
    super.dispose();
  }

  void _onFocusChanged() {
    if (!_isActive || !mounted) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase != SchedulerPhase.idle &&
        phase != SchedulerPhase.postFrameCallbacks) {
      _scheduleFocusSync();
      return;
    }
    _syncNumericFocus();
  }

  void _scheduleFocusSync() {
    if (_postFrameScheduled || !_isActive || !mounted) return;
    _postFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _postFrameScheduled = false;
      if (!mounted || !_isActive) return;
      _syncNumericFocus();
    });
  }

  void _syncNumericFocus() {
    if (!_isActive || !mounted) return;
    if (!_isEnabled) {
      if (_hasNumericFocus) {
        setState(() => _hasNumericFocus = false);
      }
      return;
    }
    final next = _detectNumericFocus();
    if (next != _hasNumericFocus && mounted && _isActive) {
      setState(() => _hasNumericFocus = next);
    }
  }

  bool _detectNumericFocus() {
    final focusNode = FocusManager.instance.primaryFocus;
    if (focusNode == null || !focusNode.hasPrimaryFocus) return false;
    final ctx = focusNode.context;
    if (ctx == null || !ctx.mounted) return false;

    try {
      final widget = ctx.widget;
      if (widget is EditableText) {
        return !widget.readOnly && isNumericTextInputType(widget.keyboardType);
      }

      final ancestor = ctx.findAncestorWidgetOfExactType<EditableText>();
      if (ancestor != null) {
        return !ancestor.readOnly &&
            isNumericTextInputType(ancestor.keyboardType);
      }
    } catch (_) {
      return false;
    }

    return false;
  }

  void _dismissKeyboard() {
    HapticFeedback.selectionClick();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isEnabled) {
      return widget.child;
    }

    final keyboardBottom =
        (widget.keyboardHeightOverride ?? MediaQuery.viewInsetsOf(context).bottom)
            .clamp(0.0, double.infinity);
    final showAccessory = _hasNumericFocus && keyboardBottom > 0;

    return Stack(
      children: [
        widget.child,
        if (showAccessory)
          Positioned(
            left: 0,
            right: 0,
            bottom: keyboardBottom,
            child: Material(
              color: AppColors.surface,
              elevation: 6,
              child: Container(
                key: const ValueKey<String>('ios_numeric_keyboard_bar'),
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border(
                    top: BorderSide(
                      color: Colors.white.withValues(alpha: 0.10),
                      width: 0.8,
                    ),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      key: const ValueKey<String>(
                        'ios_numeric_keyboard_done_button',
                      ),
                      onPressed: _dismissKeyboard,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.calories,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        minimumSize: const Size(52, 34),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text(
                        'OK',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
