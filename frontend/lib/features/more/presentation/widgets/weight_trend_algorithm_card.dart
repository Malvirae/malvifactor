import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/analytics/providers/analytics_provider.dart';
import 'package:malvifactor/features/dashboard/providers/dashboard_provider.dart';
import 'package:malvifactor/features/profile/data/profile_repository.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';
import 'package:malvifactor/features/strategy/presentation/strategy_screen.dart';

class WeightTrendAlgorithmCard extends ConsumerStatefulWidget {
  const WeightTrendAlgorithmCard({super.key, required this.profile});

  final UserProfileModel profile;

  @override
  ConsumerState<WeightTrendAlgorithmCard> createState() =>
      _WeightTrendAlgorithmCardState();
}

class _WeightTrendAlgorithmCardState
    extends ConsumerState<WeightTrendAlgorithmCard> {
  late String _mode;
  late bool _useGoal;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _mode = widget.profile.weightTrendMode;
    _useGoal = widget.profile.weightTrendUseGoal;
  }

  @override
  void didUpdateWidget(covariant WeightTrendAlgorithmCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_saving &&
        (oldWidget.profile.weightTrendMode != widget.profile.weightTrendMode ||
            oldWidget.profile.weightTrendUseGoal !=
                widget.profile.weightTrendUseGoal)) {
      _mode = widget.profile.weightTrendMode;
      _useGoal = widget.profile.weightTrendUseGoal;
    }
  }

  Future<void> _saveSettings({
    required String newMode,
    required bool newUseGoal,
  }) async {
    final prevMode = _mode;
    final prevUseGoal = _useGoal;
    setState(() {
      _mode = newMode;
      _useGoal = newUseGoal;
      _saving = true;
    });

    try {
      await ref.read(profileRepositoryProvider).updateWeightTrendSettings(
            mode: newMode,
            useGoal: newUseGoal,
          );
      ref.invalidate(profileProvider);
      ref.invalidate(dashboardProvider);
      ref.invalidate(fullMetricContextProvider);
      ref.invalidate(strategyProvider);
      if (!mounted) return;
      setState(() => _saving = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _mode = prevMode;
        _useGoal = prevUseGoal;
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible d’enregistrer le réglage ($e)'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isV2 = _mode != 'v1';
    final disableAnim = MediaQuery.disableAnimationsOf(context);

    return Container(
      decoration: AppTheme.matteCardDecoration(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: AppColors.weight.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(
                  LucideIcons.trendingDown,
                  size: 16,
                  color: AppColors.weight,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Algorithme Tendance de poids',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              if (_saving)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.weight,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          SlidingSegmentedControl(
            labels: const ['V2 (Recommandé)', 'V1 (Classique)'],
            selectedIndex: isV2 ? 0 : 1,
            height: 40,
            borderRadius: 20,
            trackColor: AppColors.background,
            activePillColor: AppColors.weight,
            activeTextColor: AppColors.background,
            inactiveTextColor: AppColors.textSecondary,
            fontSize: 12.5,
            onChanged: (idx) {
              if (_saving) return;
              final nextMode = idx == 0 ? 'v2' : 'v1';
              if (nextMode != _mode) {
                _saveSettings(newMode: nextMode, newUseGoal: _useGoal);
              }
            },
          ),
          const SizedBox(height: 9),
          Text(
            isV2
                ? 'V2 réduit le retard et affine rétroactivement la courbe.'
                : 'V1 utilise un lissage exponentiel classique (EWMA).',
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
              height: 1.35,
            ),
          ),
          AnimatedSize(
            duration: disableAnim
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: isV2
                ? Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        child: SwitchListTile.adaptive(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 2,
                          ),
                          dense: true,
                          activeTrackColor: AppColors.weight,
                          title: const Text(
                            'Intégrer mon objectif au lissage',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          subtitle: const Text(
                            'Affine la trajectoire selon ton rythme cible',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          value: _useGoal,
                          onChanged: _saving
                              ? null
                              : (val) => _saveSettings(
                                    newMode: _mode,
                                    newUseGoal: val,
                                  ),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
