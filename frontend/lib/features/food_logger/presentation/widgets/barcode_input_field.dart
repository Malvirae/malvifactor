import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/features/food_logger/presentation/barcode_scanner_screen.dart';

/// Optional barcode text input with inline Clear (`×`) and Scan (`Icons.qr_code_scanner`)
/// actions for creating or editing custom foods.
class BarcodeInputField extends StatelessWidget {
  const BarcodeInputField({
    super.key,
    required this.controller,
    this.enabled = true,
    this.onChanged,
  });

  final TextEditingController controller;
  final bool enabled;
  final ValueChanged<String>? onChanged;

  Future<void> _scanBarcode(BuildContext context) async {
    final scanned =
        await Navigator.of(context, rootNavigator: true).push<String>(
      MaterialPageRoute(
        builder: (_) => const BarcodeScannerScreen(returnRawCodeOnly: true),
      ),
    );
    if (scanned == null || scanned.trim().isEmpty) return;
    final clean = scanned.trim();
    HapticFeedback.lightImpact();
    controller.value = TextEditingValue(
      text: clean,
      selection: TextSelection.collapsed(offset: clean.length),
    );
    onChanged?.call(clean);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final hasText = value.text.isNotEmpty;
        return TextField(
          controller: controller,
          enabled: enabled,
          keyboardType: TextInputType.text,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9]')),
            LengthLimitingTextInputFormatter(32),
          ],
          style: AppTheme.numericStyle(fontSize: 14),
          onChanged: onChanged,
          decoration: InputDecoration(
            labelText: 'Code-barres (optionnel)',
            hintText: 'Ex. 3017620422003',
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasText)
                  IconButton(
                    tooltip: 'Effacer le code-barres',
                    visualDensity: VisualDensity.compact,
                    onPressed: enabled
                        ? () {
                            controller.clear();
                            onChanged?.call('');
                          }
                        : null,
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: AppColors.textSecondary,
                    ),
                  ),
                IconButton(
                  tooltip: 'Scanner un code-barres',
                  visualDensity: VisualDensity.compact,
                  onPressed: enabled ? () => _scanBarcode(context) : null,
                  icon: const Icon(
                    Icons.qr_code_scanner,
                    size: 19,
                    color: AppColors.calories,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
