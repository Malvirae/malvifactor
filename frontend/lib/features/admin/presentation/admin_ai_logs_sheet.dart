import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/admin/data/admin_repository.dart';
import 'package:malvifactor/features/admin/presentation/admin_formatters.dart';

const Color _kLogsAccent = Color(0xFF818CF8);

const List<String> _kKnownFeatures = [
  'food_estimate',
  'label_scan',
  'menu_scan',
  'recipe_import',
  'recipe_optimize',
  'diagnostic_30d',
];

Future<void> showAdminAiLogsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => const _AdminAiLogsSheet(),
  );
}

class _AdminAiLogsSheet extends ConsumerStatefulWidget {
  const _AdminAiLogsSheet();

  @override
  ConsumerState<_AdminAiLogsSheet> createState() => _AdminAiLogsSheetState();
}

class _AdminAiLogsSheetState extends ConsumerState<_AdminAiLogsSheet> {
  String? _statusFilter;
  String? _featureFilter;
  bool _loading = true;
  String? _error;
  AdminAiLogsPageModel _page = const AdminAiLogsPageModel(total: 0, items: []);

  @override
  void initState() {
    super.initState();
    _loadLogs();
  }

  Future<void> _loadLogs() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await ref.read(adminRepositoryProvider).fetchAiLogs(
            limit: 80,
            feature: _featureFilter,
            status: _statusFilter,
          );
      if (!mounted) return;
      setState(() {
        _page = result;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = extractAdminErrorMessage(e);
      });
    }
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'ok':
        return AppColors.carbs;
      case 'quota_blocked':
        return AppColors.warning;
      default:
        return AppColors.error;
    }
  }

  String _statusBadgeLabel(String status) {
    switch (status) {
      case 'ok':
        return 'OK';
      case 'quota_blocked':
        return 'QUOTA';
      default:
        return 'ERR';
    }
  }

  Future<void> _showLogDetailDialog(AdminAiLogModel log) async {
    final badgeColor = _statusColor(log.status);
    final formattedDate =
        DateFormat('dd/MM/yyyy HH:mm:ss').format(log.createdAt.toLocal());
    final userLabel = log.username != null
        ? '${log.displayName ?? log.username} (@${log.username})'
        : 'Compte supprimé';
    final totalTokens =
        (log.promptTokens ?? 0) + (log.responseTokens ?? 0);

    await showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: badgeColor.withValues(alpha: 0.5)),
              ),
              child: Text(
                _statusBadgeLabel(log.status),
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: badgeColor,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                formatAiFeatureLabel(log.feature),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _DetailRow(label: 'Date', value: formattedDate),
              _DetailRow(label: 'Utilisateur', value: userLabel),
              _DetailRow(label: 'Modèle', value: log.model),
              _DetailRow(label: 'Latence', value: '${log.latencyMs} ms'),
              _DetailRow(
                label: 'Tokens',
                value: log.promptTokens != null || log.responseTokens != null
                    ? '${formatCompactCountFr(totalTokens)} (↑${log.promptTokens ?? 0} · ↓${log.responseTokens ?? 0})'
                    : 'Non remontés',
              ),
              if (log.errorMessage != null &&
                  log.errorMessage!.trim().isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text(
                  'Détail erreur / quota',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border:
                        Border.all(color: badgeColor.withValues(alpha: 0.35)),
                  ),
                  child: SelectableText(
                    log.errorMessage!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textPrimary,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Fermer'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.88;
    return SizedBox(
      height: maxHeight,
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.border,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 10, 8),
            child: Row(
              children: [
                const Icon(LucideIcons.scrollText, size: 19, color: _kLogsAccent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Journal IA',
                        style: TextStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        '${formatCompactCountFr(_page.total)} entrée${_page.total > 1 ? 's' : ''} correspondante${_page.total > 1 ? 's' : ''}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Actualiser',
                  onPressed: _loading ? null : _loadLogs,
                  icon: const Icon(LucideIcons.refreshCw, size: 17),
                ),
                IconButton(
                  tooltip: 'Fermer',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(LucideIcons.x, size: 19),
                ),
              ],
            ),
          ),

          // Status filter row
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                _FilterPill(
                  label: 'Tous statuts',
                  selected: _statusFilter == null,
                  accent: _kLogsAccent,
                  onTap: () {
                    setState(() => _statusFilter = null);
                    _loadLogs();
                  },
                ),
                const SizedBox(width: 6),
                _FilterPill(
                  label: 'OK',
                  selected: _statusFilter == 'ok',
                  accent: AppColors.carbs,
                  onTap: () {
                    setState(() => _statusFilter = 'ok');
                    _loadLogs();
                  },
                ),
                const SizedBox(width: 6),
                _FilterPill(
                  label: 'ERR',
                  selected: _statusFilter == 'error',
                  accent: AppColors.error,
                  onTap: () {
                    setState(() => _statusFilter = 'error');
                    _loadLogs();
                  },
                ),
                const SizedBox(width: 6),
                _FilterPill(
                  label: 'QUOTA',
                  selected: _statusFilter == 'quota_blocked',
                  accent: AppColors.warning,
                  onTap: () {
                    setState(() => _statusFilter = 'quota_blocked');
                    _loadLogs();
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),

          // Feature filter row
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                _FilterPill(
                  label: 'Toutes fonctions',
                  selected: _featureFilter == null,
                  accent: AppColors.calories,
                  onTap: () {
                    setState(() => _featureFilter = null);
                    _loadLogs();
                  },
                ),
                for (final feat in _kKnownFeatures) ...[
                  const SizedBox(width: 6),
                  _FilterPill(
                    label: formatAiFeatureLabel(feat),
                    selected: _featureFilter == feat,
                    accent: AppColors.calories,
                    onTap: () {
                      setState(() => _featureFilter = feat);
                      _loadLogs();
                    },
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          const Divider(height: 1, color: AppColors.border),

          // Logs list
          Expanded(
            child: _loading
                ? ListView(
                    padding: const EdgeInsets.all(16),
                    children: const [
                      ShimmerBox(height: 64, borderRadius: 14),
                      SizedBox(height: 8),
                      ShimmerBox(height: 64, borderRadius: 14),
                      SizedBox(height: 8),
                      ShimmerBox(height: 64, borderRadius: 14),
                    ],
                  )
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 12),
                              ElevatedButton(
                                onPressed: _loadLogs,
                                child: const Text('Réessayer'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : _page.items.isEmpty
                        ? const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  LucideIcons.sparkles,
                                  size: 32,
                                  color: AppColors.textMuted,
                                ),
                                SizedBox(height: 10),
                                Text(
                                  'Aucun appel IA trouvé pour ces filtres.',
                                  style: TextStyle(
                                    color: AppColors.textSecondary,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            padding: EdgeInsets.fromLTRB(
                              16,
                              12,
                              16,
                              computeEdgeToEdgeBottomPadding(
                                context,
                                closedExtra: 18,
                                minClosedPadding: 26,
                              ),
                            ),
                            itemCount: _page.items.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 8),
                            itemBuilder: (_, idx) {
                              final log = _page.items[idx];
                              final color = _statusColor(log.status);
                              final badge = _statusBadgeLabel(log.status);
                              final dateStr = DateFormat('dd/MM HH:mm:ss')
                                  .format(log.createdAt.toLocal());
                              final userText = log.username != null
                                  ? '@${log.username}'
                                  : 'Compte supprimé';
                              final hasTokens = log.promptTokens != null ||
                                  log.responseTokens != null;
                              final totalTok = (log.promptTokens ?? 0) +
                                  (log.responseTokens ?? 0);

                              return PressableScale(
                                onTap: () => _showLogDetailDialog(log),
                                scale: 0.985,
                                borderRadius: BorderRadius.circular(14),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.surfaceElevated,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: Colors.white
                                          .withValues(alpha: 0.06),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 2.5,
                                            ),
                                            decoration: BoxDecoration(
                                              color:
                                                  color.withValues(alpha: 0.16),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              border: Border.all(
                                                color: color.withValues(
                                                    alpha: 0.45),
                                                width: 0.8,
                                              ),
                                            ),
                                            child: Text(
                                              badge,
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w800,
                                                color: color,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              formatAiFeatureLabel(log.feature),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            '${log.latencyMs} ms',
                                            style: AppTheme.numericStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 5),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              '$userText · $dateStr${hasTokens ? ' · ${formatCompactCountFr(totalTok)} tok' : ''}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: AppTheme.numericStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w500,
                                                color: AppColors.textMuted,
                                              ),
                                            ),
                                          ),
                                          const Icon(
                                            LucideIcons.chevronRight,
                                            size: 14,
                                            color: AppColors.textMuted,
                                          ),
                                        ],
                                      ),
                                      if (log.errorMessage != null &&
                                          log.errorMessage!
                                              .trim()
                                              .isNotEmpty) ...[
                                        const SizedBox(height: 5),
                                        Text(
                                          log.errorMessage!,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: color.withValues(alpha: 0.9),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: 0.18)
              : AppColors.surfaceElevated,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? accent.withValues(alpha: 0.65)
                : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            color: selected ? accent : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 86,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: AppTheme.numericStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
