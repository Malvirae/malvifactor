import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/profile/data/profile_repository.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';

/// Format a natural French list of recipient names (e.g. `Éloïse`, `Éloïse et Léo`).
String formatHouseholdNamesList(List<String> names) {
  final clean = names.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  if (clean.isEmpty) return 'le foyer';
  if (clean.length == 1) return clean.first;
  if (clean.length == 2) return '${clean[0]} et ${clean[1]}';
  return '${clean.sublist(0, clean.length - 1).join(', ')} et ${clean.last}';
}

/// Format SnackBar confirmation when adding new food(s) in `👥 Foyer` mode.
String formatHouseholdAddedMessage(List<String> sharedWithNames) {
  final clean =
      sharedWithNames.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  if (clean.isEmpty) return 'Ajouté pour toi et le foyer';
  if (clean.length == 1) return 'Ajouté pour toi et ${clean.first}';
  return 'Ajouté pour toi, ${formatHouseholdNamesList(clean)}';
}

/// Format SnackBar confirmation when copying existing log(s) to the household.
String formatHouseholdCopiedMessage(
  List<String> sharedWithNames, {
  int? sourceItemCount,
}) {
  final target = formatHouseholdNamesList(sharedWithNames);
  if (sourceItemCount != null && sourceItemCount > 1) {
    return '$sourceItemCount aliments copiés pour $target';
  }
  return 'Copié pour $target';
}

/// Fixed compact pill width ensuring zero horizontal layout shift between `Moi` and `Foyer`.
const double kHouseholdSharePillWidth = 76.0;

/// Discrete fixed-width OLED toggle pill `👤 Moi` ↔ `👥 Foyer` placed beside Date/Time selectors.
///
/// Renders nothing (`SizedBox.shrink()`) when the user is solo (`householdMembersCount <= 1`).
class HouseholdSharePill extends ConsumerWidget {
  const HouseholdSharePill({
    super.key,
    required this.shareWithHousehold,
    required this.onChanged,
    this.compact = false,
    this.membersCountOverride,
    this.otherMembersOverride,
  });

  final bool shareWithHousehold;
  final ValueChanged<bool> onChanged;
  final bool compact;
  final int? membersCountOverride;
  final List<HouseholdMemberModel>? otherMembersOverride;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = membersCountOverride == null
        ? ref.watch(profileProvider).valueOrNull
        : null;
    final membersCount =
        membersCountOverride ?? (profile?.householdMembersCount ?? 1);
    if (membersCount <= 1) {
      return const SizedBox.shrink();
    }

    final others = otherMembersOverride ??
        (profile?.otherHouseholdMembers ?? const <HouseholdMemberModel>[]);
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final label = shareWithHousehold ? 'Foyer' : 'Moi';
    final peerNames = formatHouseholdNamesList(
      others
          .map((m) => m.displayName.isNotEmpty ? m.displayName : m.username)
          .toList(),
    );

    return Tooltip(
      message: shareWithHousehold
          ? 'Partagé avec $peerNames'
          : 'Pour moi uniquement (appuyer pour partager avec $peerNames)',
      child: Semantics(
        button: true,
        toggled: shareWithHousehold,
        label: shareWithHousehold
            ? 'Partage foyer activé ($peerNames)'
            : 'Pour moi uniquement',
        child: PressableScale(
          onTap: () {
            HapticFeedback.selectionClick();
            onChanged(!shareWithHousehold);
          },
          scale: 0.94,
          haptic: false,
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            width: kHouseholdSharePillWidth,
            height: compact ? 38 : 34,
            child: AnimatedContainer(
              duration: disableAnim
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: shareWithHousehold
                    ? AppColors.calories.withValues(alpha: 0.16)
                    : AppColors.surface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: shareWithHousehold
                      ? AppColors.calories.withValues(alpha: 0.58)
                      : Colors.white.withValues(alpha: 0.10),
                  width: 1,
                ),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      shareWithHousehold
                          ? Icons.groups_rounded
                          : Icons.person_outline_rounded,
                      size: 14,
                      color: shareWithHousehold
                          ? AppColors.calories
                          : AppColors.textSecondary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: shareWithHousehold
                            ? AppColors.calories
                            : AppColors.textPrimary,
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
