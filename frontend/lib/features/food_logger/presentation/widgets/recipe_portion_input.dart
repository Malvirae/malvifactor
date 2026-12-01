import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';

String formatFrNumber(
  double value, {
  int decimals = 1,
  bool trimTrailingZero = true,
  bool spaceThousands = false,
}) {
  if (!value.isFinite) return '0';
  final rounded = decimals <= 0
      ? value.round().toString()
      : value.toStringAsFixed(decimals);
  var parts = rounded.split('.');
  var intPart = parts[0];
  var decPart = parts.length > 1 ? parts[1] : '';

  if (spaceThousands && intPart.length > 3) {
    final buf = StringBuffer();
    final negative = intPart.startsWith('-');
    final digits = negative ? intPart.substring(1) : intPart;
    for (var i = 0; i < digits.length; i++) {
      final revIdx = digits.length - i;
      if (i > 0 && revIdx % 3 == 0) buf.write(' ');
      buf.write(digits[i]);
    }
    intPart = negative ? '-${buf.toString()}' : buf.toString();
  }

  if (trimTrailingZero && decPart.isNotEmpty) {
    decPart = decPart.replaceFirst(RegExp(r'0+$'), '');
  }

  if (decPart.isEmpty) return intPart;
  return '$intPart,$decPart';
}

String formatGramsText(double grams) =>
    '${formatFrNumber(grams, decimals: 1, spaceThousands: true)} g';

String formatPortionsWord(double portions) =>
    portions >= 1.995 ? 'portions' : 'portion';

const Set<String> _kGenericServingLabels = {
  '',
  'portion',
  'portions',
  '1 portion',
  'part',
  'parts',
  'serving',
  'servings',
};

bool _isGenericLabel(String? label) {
  final clean = (label ?? '').trim().toLowerCase();
  return _kGenericServingLabels.contains(clean);
}

bool _startsWithDigit(String text) => RegExp(r'^\d').hasMatch(text);

String _pluralizeFrenchWord(String word) {
  final trimmed = word.trim();
  if (trimmed.isEmpty || trimmed.contains(' ')) return trimmed;
  final lower = trimmed.toLowerCase();
  if (lower.endsWith('s') || lower.endsWith('x') || lower.endsWith('z')) {
    return trimmed;
  }
  if (lower.endsWith('eau') || lower.endsWith('au') || lower.endsWith('eu')) {
    return '${trimmed}x';
  }
  return '${trimmed}s';
}

String _capitalizeFirst(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return trimmed;
  return '${trimmed[0].toUpperCase()}${trimmed.substring(1)}';
}

String formatServingUnitWord(
  double count,
  String? label, {
  bool compact = false,
}) {
  if (_isGenericLabel(label)) {
    return compact ? 'port.' : formatPortionsWord(count);
  }
  final trimmed = label!.trim();
  if (_startsWithDigit(trimmed)) {
    return trimmed;
  }
  if (count >= 1.995) {
    return _pluralizeFrenchWord(trimmed);
  }
  return trimmed;
}

String formatServingPillTitle(String? label) {
  if (_isGenericLabel(label)) {
    return 'Portions';
  }
  final trimmed = label!.trim();
  if (_startsWithDigit(trimmed)) {
    return trimmed;
  }
  return _capitalizeFirst(_pluralizeFrenchWord(trimmed));
}

String formatSingleServingReference(double servingWeightG, String? label) {
  final gStr = formatGramsText(servingWeightG);
  if (_isGenericLabel(label)) {
    return '1 portion = $gStr';
  }
  final trimmed = label!.trim();
  if (_startsWithDigit(trimmed)) {
    return '$trimmed = $gStr';
  }
  return '1 $trimmed = $gStr';
}

bool isSimpleServingMultiple(double quantityG, double servingWeightG) {
  if (quantityG <= 0 || servingWeightG <= 0) return false;
  final ratio = quantityG / servingWeightG;
  final nearestQuarter = (ratio * 4).round() / 4.0;
  if (nearestQuarter <= 0) return false;
  final tolG = (servingWeightG * 0.04).clamp(0.15, 0.5);
  return (quantityG - nearestQuarter * servingWeightG).abs() <= tolG;
}

double snapPortionValue(double quantityG, double servingWeightG) {
  if (servingWeightG <= 0) return 1.0;
  final ratio = quantityG / servingWeightG;
  if (isSimpleServingMultiple(quantityG, servingWeightG)) {
    return (ratio * 4).round() / 4.0;
  }
  return ratio;
}

String formatFoodQuantityDisplay(
  double quantityG,
  double? servingWeightG,
  String? servingLabel, {
  bool isRecipe = false,
  bool compact = false,
}) {
  if (servingWeightG == null || servingWeightG <= 0) {
    return formatGramsText(quantityG);
  }
  if (isSimpleServingMultiple(quantityG, servingWeightG)) {
    final p = snapPortionValue(quantityG, servingWeightG);
    final gStr = formatGramsText(quantityG);
    final trimmedLabel = (servingLabel ?? '').trim();
    if (trimmedLabel.isNotEmpty && _startsWithDigit(trimmedLabel)) {
      if ((p - 1.0).abs() < 0.01) {
        return '$trimmedLabel ($gStr)';
      }
      return '${formatFrNumber(p, decimals: 2)} × $trimmedLabel ($gStr)';
    }
    final unit = formatServingUnitWord(p, servingLabel, compact: compact);
    return '${formatFrNumber(p, decimals: 2)} $unit ($gStr)';
  }
  if (isRecipe) {
    final ratio = quantityG / servingWeightG;
    final unit = compact ? 'port.' : formatPortionsWord(ratio);
    return '${formatGramsText(quantityG)} (${formatFrNumber(ratio, decimals: 2, trimTrailingZero: false)} $unit)';
  }
  return formatGramsText(quantityG);
}

String formatRecipeUnitSubtitle(double quantityG, double? servingWeightG) {
  return formatFoodQuantityDisplay(
    quantityG,
    servingWeightG,
    null,
    isRecipe: true,
    compact: false,
  );
}

class ColoredMacroInlineRow extends StatelessWidget {
  const ColoredMacroInlineRow({
    super.key,
    required this.kcal,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    this.prefix,
    this.suffix,
    this.fontSize = 12.5,
    this.macroDecimals = 1,
    this.trimMacroZero = true,
  });

  final double kcal;
  final double proteinG;
  final double fatG;
  final double carbsG;
  final String? prefix;
  final String? suffix;
  final double fontSize;
  final int macroDecimals;
  final bool trimMacroZero;

  @override
  Widget build(BuildContext context) {
    final safeKcal = kcal.isFinite ? kcal : 0.0;
    final safeP = proteinG.isFinite ? proteinG : 0.0;
    final safeF = fatG.isFinite ? fatG : 0.0;
    final safeC = carbsG.isFinite ? carbsG : 0.0;

    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: RichText(
        text: TextSpan(
          style: AppTheme.numericStyle(
            fontSize: fontSize,
            color: AppColors.textSecondary,
          ),
          children: [
            if (prefix != null && prefix!.isNotEmpty) TextSpan(text: prefix),
            TextSpan(
              text: '${safeKcal.round()} kcal',
              style: const TextStyle(
                color: AppColors.calories,
                fontWeight: FontWeight.w800,
              ),
            ),
            const TextSpan(text: ' • '),
            TextSpan(
              text:
                  '${formatFrNumber(safeP, decimals: macroDecimals, trimTrailingZero: trimMacroZero)}P ',
              style: const TextStyle(
                color: AppColors.protein,
                fontWeight: FontWeight.w700,
              ),
            ),
            TextSpan(
              text:
                  '${formatFrNumber(safeF, decimals: macroDecimals, trimTrailingZero: trimMacroZero)}L ',
              style: const TextStyle(
                color: AppColors.fat,
                fontWeight: FontWeight.w700,
              ),
            ),
            TextSpan(
              text:
                  '${formatFrNumber(safeC, decimals: macroDecimals, trimTrailingZero: trimMacroZero)}G',
              style: const TextStyle(
                color: AppColors.carbs,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (suffix != null && suffix!.isNotEmpty) TextSpan(text: suffix),
          ],
        ),
      ),
    );
  }
}

class PortionAwareQuantitySection extends StatefulWidget {
  const PortionAwareQuantitySection({
    super.key,
    required this.initialQuantityG,
    this.servingWeightG,
    this.servingLabel,
    this.totalWeightG,
    this.servingsCount,
    this.isRecipe = false,
    this.defaultToPortions = false,
    this.showGramQuickChips = false,
    this.allowEmptyInitial = false,
    this.autofocus = false,
    this.trailingBesideInput,
    this.onSaveServing,
    this.onSubmitted,
    required this.onQuantityChanged,
  });

  final double initialQuantityG;
  final double? servingWeightG;
  final String? servingLabel;
  final double? totalWeightG;
  final double? servingsCount;
  final bool isRecipe;
  final bool defaultToPortions;
  final bool showGramQuickChips;
  final bool allowEmptyInitial;
  final bool autofocus;
  final Widget? trailingBesideInput;
  final Future<bool> Function(double? servingSizeG, String? servingLabel)?
      onSaveServing;
  final VoidCallback? onSubmitted;
  final ValueChanged<double> onQuantityChanged;

  @override
  State<PortionAwareQuantitySection> createState() =>
      _PortionAwareQuantitySectionState();
}

class _PortionAwareQuantitySectionState
    extends State<PortionAwareQuantitySection> {
  static const List<double> _quickPortions = [0.5, 1.0, 1.5, 2.0, 3.0];
  static const List<int> _quickGrams = [30, 50, 100, 150, 200, 250];
  static const Color _accentCyan = Color(0xFF22D3EE);

  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();

  final TextEditingController _editSizeController = TextEditingController();
  final TextEditingController _editLabelController = TextEditingController();

  double? _servingWeightG;
  String? _servingLabel;
  late bool _isPortionsMode;
  late double _quantityG;
  double _portions = 1.0;

  bool _editingServing = false;
  bool _savingServing = false;
  String? _servingError;

  bool get _supportsPortions =>
      _servingWeightG != null && _servingWeightG! > 0;

  @override
  void initState() {
    super.initState();
    _servingWeightG =
        (widget.servingWeightG != null && widget.servingWeightG! > 0)
            ? widget.servingWeightG
            : null;
    _servingLabel = widget.servingLabel;

    if (widget.allowEmptyInitial && widget.initialQuantityG <= 0) {
      _quantityG = 0.0;
      _isPortionsMode = false;
      _portions = 0.0;
      _controller = TextEditingController(text: '');
    } else {
      _quantityG = widget.initialQuantityG > 0
          ? widget.initialQuantityG
          : (_supportsPortions ? _servingWeightG! : 100.0);

      if (_supportsPortions &&
          (widget.defaultToPortions ||
              isSimpleServingMultiple(_quantityG, _servingWeightG!))) {
        _isPortionsMode = true;
        _portions = isSimpleServingMultiple(_quantityG, _servingWeightG!)
            ? snapPortionValue(_quantityG, _servingWeightG!)
            : 1.0;
        _quantityG = double.parse(
          (_portions * _servingWeightG!).toStringAsFixed(1),
        );
        _controller = TextEditingController(text: _formatInput(_portions));
      } else {
        _isPortionsMode = false;
        _portions = _supportsPortions ? _quantityG / _servingWeightG! : 1.0;
        _controller = TextEditingController(text: _formatInput(_quantityG));
      }
    }

    _focusNode.addListener(_selectAllOnFocus);
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _controller.text.isNotEmpty) {
          _focusNode.requestFocus();
          _controller.selection = TextSelection(
            baseOffset: 0,
            extentOffset: _controller.text.length,
          );
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant PortionAwareQuantitySection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.servingWeightG != widget.servingWeightG ||
        oldWidget.servingLabel != widget.servingLabel) {
      _servingWeightG =
          (widget.servingWeightG != null && widget.servingWeightG! > 0)
              ? widget.servingWeightG
              : null;
      _servingLabel = widget.servingLabel;
      if (!_supportsPortions && _isPortionsMode) {
        _isPortionsMode = false;
        _controller.text = _formatInput(_quantityG);
      }
    }
  }

  void _selectAllOnFocus() {
    if (_focusNode.hasFocus && _controller.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_focusNode.hasFocus && _controller.text.isNotEmpty) {
          _controller.selection = TextSelection(
            baseOffset: 0,
            extentOffset: _controller.text.length,
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_selectAllOnFocus);
    _focusNode.dispose();
    _controller.dispose();
    _editSizeController.dispose();
    _editLabelController.dispose();
    super.dispose();
  }

  String _formatInput(double val) {
    if ((val - val.round()).abs() < 0.005) {
      return val.round().toString();
    }
    return val
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }

  void _switchMode(bool toPortions) {
    if (!_supportsPortions || toPortions == _isPortionsMode) return;
    final sw = _servingWeightG!;
    setState(() {
      _isPortionsMode = toPortions;
      if (toPortions) {
        final rawPortions = _quantityG > 0 ? _quantityG / sw : 1.0;
        _portions = isSimpleServingMultiple(_quantityG, sw)
            ? snapPortionValue(_quantityG, sw)
            : double.parse(rawPortions.toStringAsFixed(2));
        _controller.text = _formatInput(_portions);
        _quantityG = double.parse((_portions * sw).toStringAsFixed(1));
      } else {
        _quantityG = double.parse((_portions * sw).toStringAsFixed(1));
        _controller.text = _formatInput(_quantityG);
      }
      if (_focusNode.hasFocus && _controller.text.isNotEmpty) {
        _controller.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _controller.text.length,
        );
      }
    });
    widget.onQuantityChanged(_quantityG);
  }

  void _setPortions(double p) {
    if (!_supportsPortions) return;
    final sw = _servingWeightG!;
    final newGrams = double.parse((p * sw).toStringAsFixed(1));
    setState(() {
      _isPortionsMode = true;
      _portions = p;
      _quantityG = newGrams;
      _controller.text = _formatInput(p);
    });
    widget.onQuantityChanged(newGrams);
  }

  void _setGrams(double grams) {
    setState(() {
      _isPortionsMode = false;
      _quantityG = grams;
      if (_supportsPortions) {
        _portions = grams / _servingWeightG!;
      }
      _controller.text = _formatInput(grams);
    });
    widget.onQuantityChanged(grams);
  }

  void _onTextChanged(String raw) {
    final parsed = double.tryParse(raw.replaceAll(',', '.').trim());
    if (parsed == null || parsed < 0) {
      if (_quantityG != 0.0) {
        setState(() {
          _quantityG = 0.0;
          if (_isPortionsMode) _portions = 0.0;
        });
        widget.onQuantityChanged(0.0);
      }
      return;
    }

    if (_isPortionsMode && _supportsPortions) {
      final sw = _servingWeightG!;
      final newGrams = double.parse((parsed * sw).toStringAsFixed(1));
      setState(() {
        _portions = parsed;
        _quantityG = newGrams;
      });
      widget.onQuantityChanged(newGrams);
    } else {
      setState(() {
        _quantityG = parsed;
        if (_supportsPortions) {
          _portions = parsed / _servingWeightG!;
        }
      });
      widget.onQuantityChanged(parsed);
    }
  }

  void _openServingEditor() {
    _editSizeController.text =
        _supportsPortions ? _formatInput(_servingWeightG!) : '';
    _editLabelController.text =
        (_servingLabel != null && !_isGenericLabel(_servingLabel))
            ? _servingLabel!
            : '';
    setState(() {
      _servingError = null;
      _editingServing = true;
    });
  }

  Future<void> _submitServingEditor({bool clear = false}) async {
    final saver = widget.onSaveServing;
    if (saver == null || _savingServing) return;

    double? nextSize;
    String? nextLabel;

    if (!clear) {
      final parsed = double.tryParse(
        _editSizeController.text.trim().replaceAll(',', '.'),
      );
      if (parsed == null || parsed <= 0 || parsed > 5000) {
        setState(() {
          _servingError = 'Indiquez un poids valide entre 0,1 et 5000 g.';
        });
        return;
      }
      nextSize = double.parse(parsed.toStringAsFixed(1));
      final rawLabel = _editLabelController.text.trim();
      nextLabel = rawLabel.isEmpty ? 'portion' : rawLabel;
    }

    final hadServingBefore = _supportsPortions;
    setState(() {
      _savingServing = true;
      _servingError = null;
    });

    bool ok = false;
    try {
      ok = await saver(nextSize, nextLabel);
    } catch (_) {
      ok = false;
    }

    if (!mounted) return;
    if (!ok) {
      setState(() {
        _savingServing = false;
        _servingError = 'Impossible d’enregistrer la portion.';
      });
      return;
    }

    double? notifyGrams;
    setState(() {
      _savingServing = false;
      _editingServing = false;
      _servingWeightG = nextSize;
      _servingLabel = nextLabel;

      if (nextSize == null || nextSize <= 0) {
        _isPortionsMode = false;
        _portions = 1.0;
        _controller.text = _formatInput(_quantityG);
      } else if (!hadServingBefore) {
        _isPortionsMode = true;
        if (isSimpleServingMultiple(_quantityG, nextSize)) {
          _portions = snapPortionValue(_quantityG, nextSize);
        } else {
          _portions = 1.0;
        }
        _quantityG = double.parse((_portions * nextSize).toStringAsFixed(1));
        _controller.text = _formatInput(_portions);
        notifyGrams = _quantityG;
      } else if (_isPortionsMode) {
        _quantityG = double.parse((_portions * nextSize).toStringAsFixed(1));
        notifyGrams = _quantityG;
      } else {
        _portions = _quantityG / nextSize;
      }
    });

    if (notifyGrams != null) {
      widget.onQuantityChanged(notifyGrams!);
    }
  }

  String _portionInputLabel() {
    if (_isGenericLabel(_servingLabel)) {
      return 'Nombre de portions';
    }
    final trimmed = _servingLabel!.trim();
    if (_startsWithDigit(trimmed)) {
      return 'Nombre ($trimmed)';
    }
    return 'Nombre de ${_pluralizeFrenchWord(trimmed)}';
  }

  String _portionSuffixText() {
    if (_isGenericLabel(_servingLabel)) return 'part';
    final trimmed = _servingLabel!.trim();
    if (_startsWithDigit(trimmed)) return '×';
    final word = formatServingUnitWord(_portions, trimmed);
    return word.length <= 10 ? word : 'part';
  }

  @override
  Widget build(BuildContext context) {
    final sw = _servingWeightG;
    final canEditServing = !widget.isRecipe && widget.onSaveServing != null;

    final textField = TextField(
      controller: _controller,
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      textInputAction:
          widget.onSubmitted != null ? TextInputAction.done : null,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: AppTheme.numericStyle(fontSize: 16, fontWeight: FontWeight.w700),
      decoration: InputDecoration(
        labelText: _isPortionsMode ? _portionInputLabel() : 'Quantité (g)',
        hintText: (!_isPortionsMode && widget.allowEmptyInitial)
            ? 'Optionnel'
            : null,
        suffixText: _isPortionsMode ? _portionSuffixText() : 'g',
      ),
      onChanged: _onTextChanged,
      onSubmitted: widget.onSubmitted != null ? (_) => widget.onSubmitted!() : null,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_supportsPortions) ...[
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _ModePill(
                    label: formatServingPillTitle(_servingLabel),
                    selected: _isPortionsMode,
                    onTap: () => _switchMode(true),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _ModePill(
                    label: 'Grammes (g)',
                    selected: !_isPortionsMode,
                    onTap: () => _switchMode(false),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (widget.trailingBesideInput != null)
          Row(
            children: [
              Expanded(flex: 3, child: textField),
              const SizedBox(width: 12),
              Expanded(flex: 2, child: widget.trailingBesideInput!),
            ],
          )
        else
          textField,
        if (_supportsPortions && sw != null) ...[
          const SizedBox(height: 8),
          _buildEquivalenceBanner(sw, canEditServing: canEditServing),
          if (canEditServing) _buildAnimatedServingEditor(),
          if (_isPortionsMode) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _quickPortions.map((p) {
                final selected = (_portions - p).abs() < 0.015;
                return ChoiceChip(
                  label: Text(formatFrNumber(p, decimals: 1)),
                  selected: selected,
                  showCheckmark: false,
                  selectedColor: AppColors.calories,
                  backgroundColor: AppColors.surfaceElevated,
                  side: BorderSide(
                    color: selected ? AppColors.calories : AppColors.border,
                  ),
                  labelStyle: AppTheme.numericStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? AppColors.background
                        : AppColors.textPrimary,
                  ),
                  onSelected: (_) => _setPortions(p),
                );
              }).toList(),
            ),
          ] else if (widget.showGramQuickChips) ...[
            const SizedBox(height: 10),
            _buildGramChips(),
          ],
        ] else ...[
          if (widget.showGramQuickChips) ...[
            const SizedBox(height: 10),
            _buildGramChips(),
          ],
          if (canEditServing) ...[
            const SizedBox(height: 8),
            if (!_editingServing)
              Align(
                alignment: Alignment.centerLeft,
                child: InkWell(
                  onTap: _openServingEditor,
                  borderRadius: BorderRadius.circular(8),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          LucideIcons.plus,
                          size: 14,
                          color: _accentCyan,
                        ),
                        SizedBox(width: 4),
                        Text(
                          'Définir une portion',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: _accentCyan,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            _buildAnimatedServingEditor(),
          ],
        ],
      ],
    );
  }

  Widget _buildGramChips() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: _quickGrams.map((g) {
        final selected = (_quantityG - g).abs() < 0.01;
        return ChoiceChip(
          label: Text('${g}g'),
          selected: selected,
          showCheckmark: false,
          selectedColor: AppColors.calories,
          backgroundColor: AppColors.surfaceElevated,
          side: BorderSide(
            color: selected ? AppColors.calories : AppColors.border,
          ),
          labelStyle: AppTheme.numericStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: selected ? AppColors.background : AppColors.textPrimary,
          ),
          onSelected: (_) => _setGrams(g.toDouble()),
        );
      }).toList(),
    );
  }

  Widget _buildAnimatedServingEditor() {
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      child: _editingServing
          ? Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _accentCyan.withValues(alpha: 0.4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _supportsPortions
                        ? 'Modifier la portion par défaut'
                        : 'Définir une portion par défaut',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _editSizeController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          style: AppTheme.numericStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Poids (g)',
                            hintText: 'ex. 30',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: _editLabelController,
                          textCapitalization: TextCapitalization.none,
                          style: const TextStyle(fontSize: 14),
                          decoration: const InputDecoration(
                            labelText: 'Nom (optionnel)',
                            hintText: 'galette, pot, tranche...',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_servingError != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      _servingError!,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      if (_supportsPortions)
                        TextButton(
                          onPressed: _savingServing
                              ? null
                              : () => _submitServingEditor(clear: true),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            foregroundColor: AppColors.error,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          child: const Text(
                            'Supprimer',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      const Spacer(),
                      TextButton(
                        onPressed: _savingServing
                            ? null
                            : () => setState(() => _editingServing = false),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        child: const Text(
                          'Annuler',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                      const SizedBox(width: 6),
                      ElevatedButton(
                        onPressed:
                            _savingServing ? null : () => _submitServingEditor(),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _accentCyan,
                          foregroundColor: AppColors.background,
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                        ),
                        child: _savingServing
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.background,
                                ),
                              )
                            : const Text(
                                'Enregistrer',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                      ),
                    ],
                  ),
                ],
              ),
            )
          : const SizedBox.shrink(),
    );
  }

  Widget _buildEquivalenceBanner(double sw, {required bool canEditServing}) {
    final refText = formatSingleServingReference(sw, _servingLabel);
    late final String primaryText;
    late final String secondaryText;

    if (_isPortionsMode) {
      primaryText = '= ${formatGramsText(_quantityG)}';
      if (widget.isRecipe) {
        final portionsStr = formatFrNumber(_portions, decimals: 2);
        final totalPortionsStr =
            widget.servingsCount != null && widget.servingsCount! > 0
                ? formatFrNumber(widget.servingsCount!, decimals: 1)
                : null;
        final totalWeightStr =
            widget.totalWeightG != null && widget.totalWeightG! > 0
                ? formatGramsText(widget.totalWeightG!)
                : null;
        final detailParts = <String>[
          if (totalPortionsStr != null)
            '$portionsStr / $totalPortionsStr de la recette',
          if (totalWeightStr != null) '$totalWeightStr au total',
        ];
        secondaryText =
            detailParts.isNotEmpty ? '(${detailParts.join(' — ')})' : '($refText)';
      } else {
        secondaryText = '($refText)';
      }
    } else {
      final equivPortions = sw > 0 ? (_quantityG / sw) : 0.0;
      final trimmedLabel = (_servingLabel ?? '').trim();
      if (trimmedLabel.isNotEmpty && _startsWithDigit(trimmedLabel)) {
        primaryText =
            '≈ ${formatFrNumber(equivPortions, decimals: 2, trimTrailingZero: false)} × $trimmedLabel';
      } else {
        final unit = formatServingUnitWord(equivPortions, _servingLabel);
        primaryText =
            '≈ ${formatFrNumber(equivPortions, decimals: 2, trimTrailingZero: false)} $unit';
      }
      secondaryText = '($refText)';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: _accentCyan.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _accentCyan.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 2,
              children: [
                Text(
                  primaryText,
                  style: AppTheme.numericStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: _accentCyan,
                  ),
                ),
                Text(
                  secondaryText,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (canEditServing) ...[
            const SizedBox(width: 6),
            InkWell(
              onTap: () {
                if (_editingServing) {
                  setState(() => _editingServing = false);
                } else {
                  _openServingEditor();
                }
              },
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  _editingServing ? LucideIcons.x : LucideIcons.pencil,
                  size: 14,
                  color: _accentCyan,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ModePill extends StatelessWidget {
  const _ModePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF22D3EE) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: selected ? AppColors.background : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}
