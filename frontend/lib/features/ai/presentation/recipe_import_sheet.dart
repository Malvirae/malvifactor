import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/ai/data/ai_repository.dart';
import 'package:malvifactor/features/food_logger/presentation/meal_ai_estimate_sheet.dart';

Future<RecipeImportResponseModel?> showRecipeImportSheet(
  BuildContext context,
) {
  return showModalBottomSheet<RecipeImportResponseModel>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => const _RecipeImportSheet(),
  );
}

class _RecipeImportSheet extends ConsumerStatefulWidget {
  const _RecipeImportSheet();

  @override
  ConsumerState<_RecipeImportSheet> createState() => _RecipeImportSheetState();
}

class _RecipeImportSheetState extends ConsumerState<_RecipeImportSheet> {
  final _textController = TextEditingController();
  final _picker = ImagePicker();
  Uint8List? _imageBytes;
  String _imageName = 'recipe.jpg';
  bool _isLoading = false;
  String? _error;
  CancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel();
    _textController.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 80,
      );
      if (picked == null || !mounted) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        _imageBytes = bytes;
        _imageName = picked.name.isNotEmpty ? picked.name : 'recipe.jpg';
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Impossible de charger l’image ($e).');
    }
  }

  Future<void> _submit() async {
    final text = _textController.text.trim();
    final bytes = _imageBytes;
    if (text.isEmpty && (bytes == null || bytes.isEmpty)) {
      setState(() {
        _error = 'Colle le texte d’une recette ou ajoute une photo / capture.';
      });
      return;
    }

    _cancelToken?.cancel();
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final result = await ref.read(aiRepositoryProvider).importRecipe(
            text: text.isNotEmpty ? text : null,
            imageBytes: bytes,
            filename: _imageName,
            cancelToken: token,
          );
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) return;
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = extractAiToolErrorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canSubmit = !_isLoading &&
        (_textController.text.trim().isNotEmpty || _imageBytes != null);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.90,
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          18,
          12,
          18,
          computeEdgeToEdgeBottomPadding(
            context,
            closedExtra: 20,
            minClosedPadding: 28,
            keyboardExtra: 14,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    gradient: kAiPrimaryGradient,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(
                    LucideIcons.sparkles,
                    size: 18,
                    color: AppColors.background,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Importer une recette avec l’IA',
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      SizedBox(height: 1),
                      Text(
                        'Conversion auto en grammes + correspondance Ciqual / Foyer',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Fermer',
                  onPressed: _isLoading
                      ? null
                      : () => Navigator.of(context).pop(),
                  icon: const Icon(LucideIcons.x, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _textController,
              enabled: !_isLoading,
              minLines: 4,
              maxLines: 7,
              onChanged: (_) => setState(() => _error = null),
              decoration: InputDecoration(
                labelText: 'Texte ou liste d’ingrédients',
                alignLabelWithHint: true,
                hintText:
                    'Ex : Pour 4 parts — 300g de blanc de poulet, 200g de riz basmati, 2 c.à.s d’huile d’olive, 150ml de crème…',
                hintStyle: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textMuted,
                ),
                filled: true,
                fillColor: AppColors.surfaceElevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: AppColors.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: AppColors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(
                    color: kAiAccentIndigo,
                    width: 1.4,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed:
                        _isLoading ? null : () => _pickImage(ImageSource.camera),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.textPrimary,
                      side: const BorderSide(color: AppColors.border),
                      backgroundColor: AppColors.surfaceElevated,
                      minimumSize: const Size.fromHeight(44),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(LucideIcons.camera, size: 17),
                    label: const Text(
                      'Photo',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isLoading
                        ? null
                        : () => _pickImage(ImageSource.gallery),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.textPrimary,
                      side: const BorderSide(color: AppColors.border),
                      backgroundColor: AppColors.surfaceElevated,
                      minimumSize: const Size.fromHeight(44),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(LucideIcons.image, size: 17),
                    label: const Text(
                      'Capture / Galerie',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
            if (_imageBytes != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: kAiAccentIndigo.withValues(alpha: 0.45),
                  ),
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(
                        _imageBytes!,
                        width: 58,
                        height: 58,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _imageName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            'Image prête pour l’extraction IA',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: kAiAccentCyan,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Retirer l’image',
                      onPressed: _isLoading
                          ? null
                          : () => setState(() => _imageBytes = null),
                      icon: const Icon(
                        LucideIcons.trash2,
                        size: 17,
                        color: AppColors.error,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.error.withValues(alpha: 0.40),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      LucideIcons.circleAlert,
                      size: 17,
                      color: AppColors.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _error!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textPrimary,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: canSubmit ? kAiPrimaryGradient : null,
                color: canSubmit ? null : AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(14),
                border: canSubmit
                    ? null
                    : Border.all(color: AppColors.border),
              ),
              child: ElevatedButton.icon(
                onPressed: canSubmit ? _submit : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  disabledBackgroundColor: Colors.transparent,
                  shadowColor: Colors.transparent,
                  foregroundColor: AppColors.background,
                  disabledForegroundColor: AppColors.textMuted,
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: _isLoading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: kAiAccentCyan,
                        ),
                      )
                    : const Icon(LucideIcons.sparkles, size: 18),
                label: Text(
                  _isLoading
                      ? 'Extraction des ingrédients…'
                      : 'Analyser et importer',
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
