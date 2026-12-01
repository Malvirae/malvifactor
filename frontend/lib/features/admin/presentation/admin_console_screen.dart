import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/admin/data/admin_repository.dart';
import 'package:malvifactor/features/admin/data/backup_saver.dart';
import 'package:malvifactor/features/admin/presentation/admin_ai_logs_sheet.dart';
import 'package:malvifactor/features/admin/presentation/admin_formatters.dart';
import 'package:malvifactor/features/admin/presentation/admin_user_editor_sheet.dart';
import 'package:malvifactor/features/auth/providers/auth_provider.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';

const Color _kAdminAccent = Color(0xFF818CF8);

class AdminConsoleScreen extends ConsumerStatefulWidget {
  const AdminConsoleScreen({super.key});

  @override
  ConsumerState<AdminConsoleScreen> createState() => _AdminConsoleScreenState();
}

class _AdminConsoleScreenState extends ConsumerState<AdminConsoleScreen> {
  final TextEditingController _userLimitCtrl = TextEditingController();
  final TextEditingController _globalLimitCtrl = TextEditingController();
  final TextEditingController _bannerCtrl = TextEditingController();

  bool _settingsHydrated = false;
  bool _savingSettings = false;
  bool _downloadingBackup = false;
  bool _purgingLogs = false;

  @override
  void dispose() {
    _userLimitCtrl.dispose();
    _globalLimitCtrl.dispose();
    _bannerCtrl.dispose();
    super.dispose();
  }

  void _syncSystemControllers(AdminSettingsModel s, {bool force = false}) {
    if (_settingsHydrated && !force) return;
    _settingsHydrated = true;
    _userLimitCtrl.text = s.aiDailyLimitDefault.toString();
    _globalLimitCtrl.text = s.aiGlobalDailyLimit.toString();
    _bannerCtrl.text = s.maintenanceBanner;
  }

  Future<void> _refresh() async {
    final overview = await ref.refresh(adminOverviewProvider.future);
    _syncSystemControllers(overview.settings, force: true);
    ref.invalidate(appConfigProvider);
    await ref.read(authProvider.notifier).refreshCurrentUser();
    await ref.read(profileProvider.notifier).load(silent: true);
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.error : AppColors.surfaceElevated,
      ),
    );
  }

  Future<void> _showCredentialsDialog({
    required String title,
    required String username,
    required String password,
    String? householdName,
  }) async {
    final summaryText = [
      'Identifiant : $username',
      'Mot de passe : $password',
      if (householdName != null && householdName.isNotEmpty)
        'Foyer : $householdName',
    ].join('\n');

    await showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Row(
          children: [
            const Icon(
              Icons.check_circle_outline_rounded,
              color: AppColors.carbs,
              size: 22,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        content: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.surfaceElevated,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.border),
          ),
          child: SelectableText(
            summaryText,
            style: AppTheme.numericStyle(
              fontSize: 13.5,
              color: AppColors.textPrimary,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Fermer'),
          ),
          ElevatedButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: summaryText));
              if (!ctx.mounted) return;
              Navigator.of(ctx).pop();
              _showSnack('Identifiants copiés dans le presse-papiers.');
            },
            icon: const Icon(LucideIcons.copy, size: 15),
            label: const Text('Copier les identifiants'),
          ),
        ],
      ),
    );
  }

  Future<void> _openCreateUserSheet(
    List<AdminHouseholdModel> households,
  ) async {
    final usernameCtrl = TextEditingController();
    final displayCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final passwordCtrl =
        TextEditingController(text: generateReadableAdminPassword());
    final newHouseholdCtrl = TextEditingController();

    var obscure = false;
    var createNewHousehold = households.isEmpty;
    int? selectedHouseholdId =
        households.isNotEmpty ? households.first.id : null;
    var isAdminFlag = false;
    var submitting = false;
    String? inlineError;

    final created =
        await showModalBottomSheet<({AdminUserModel user, String password})>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              18,
              12,
              18,
              computeEdgeToEdgeBottomPadding(
                ctx,
                closedExtra: 18,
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
                const Text(
                  'Créer un utilisateur',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Le compte démarrera directement sur l’onboarding à sa première connexion.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: usernameCtrl,
                  enabled: !submitting,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Identifiant / nom d’utilisateur *',
                    hintText: 'ex. maman',
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: displayCtrl,
                        enabled: !submitting,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'Prénom (optionnel)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: emailCtrl,
                        enabled: !submitting,
                        keyboardType: TextInputType.emailAddress,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'Email (optionnel)',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: passwordCtrl,
                        enabled: !submitting,
                        obscureText: obscure,
                        decoration: InputDecoration(
                          labelText: 'Mot de passe *',
                          suffixIcon: IconButton(
                            tooltip: obscure ? 'Afficher' : 'Masquer',
                            onPressed: () =>
                                setModalState(() => obscure = !obscure),
                            icon: Icon(
                              obscure
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 18,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: submitting
                          ? null
                          : () {
                              setModalState(() {
                                passwordCtrl.text =
                                    generateReadableAdminPassword();
                              });
                            },
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        side: const BorderSide(color: AppColors.border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(LucideIcons.dices, size: 16),
                      label: const Text('Générer'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text(
                  'Foyer (cloisonnement recettes & aliments perso)',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                SlidingSegmentedControl(
                  labels: const ['Foyer existant', '+ Nouveau foyer'],
                  selectedIndex: createNewHousehold ? 1 : 0,
                  activePillColor: _kAdminAccent,
                  activeTextColor: AppColors.background,
                  trackColor: AppColors.background,
                  onChanged: (idx) {
                    if (submitting) return;
                    if (idx == 0 && households.isEmpty) return;
                    setModalState(() => createNewHousehold = idx == 1);
                  },
                ),
                const SizedBox(height: 10),
                if (!createNewHousehold && households.isNotEmpty)
                  DropdownButtonFormField<int>(
                    initialValue: selectedHouseholdId,
                    dropdownColor: AppColors.surfaceElevated,
                    decoration: const InputDecoration(
                      labelText: 'Choisir un foyer',
                    ),
                    items: households
                        .map(
                          (h) => DropdownMenuItem<int>(
                            value: h.id,
                            child: Text(
                              '${h.name} (${h.membersCount} membre${h.membersCount > 1 ? 's' : ''})',
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: submitting
                        ? null
                        : (val) =>
                            setModalState(() => selectedHouseholdId = val),
                  )
                else
                  TextField(
                    controller: newHouseholdCtrl,
                    enabled: !submitting,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Nom du nouveau foyer isolé *',
                      hintText: 'Ex. : Foyer Maman',
                    ),
                  ),
                const SizedBox(height: 8),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: _kAdminAccent,
                  title: const Text(
                    'Droits administrateur',
                    style:
                        TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text(
                    'Donne accès à la Console Admin',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                  value: isAdminFlag,
                  onChanged: submitting
                      ? null
                      : (val) => setModalState(() => isAdminFlag = val),
                ),
                if (inlineError != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.error.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppColors.error.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Text(
                      inlineError!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kAdminAccent,
                    foregroundColor: AppColors.background,
                  ),
                  onPressed: submitting
                      ? null
                      : () async {
                          final u = usernameCtrl.text.trim();
                          final pwd = passwordCtrl.text;
                          final newHh = newHouseholdCtrl.text.trim();
                          if (u.length < 2) {
                            setModalState(
                              () => inlineError =
                                  'Identifiant requis (minimum 2 caractères).',
                            );
                            return;
                          }
                          if (pwd.length < 6) {
                            setModalState(
                              () => inlineError =
                                  'Mot de passe trop court (minimum 6 caractères).',
                            );
                            return;
                          }
                          if (createNewHousehold && newHh.isEmpty) {
                            setModalState(
                              () => inlineError =
                                  'Indiquez le nom du nouveau foyer isolé.',
                            );
                            return;
                          }
                          setModalState(() {
                            submitting = true;
                            inlineError = null;
                          });
                          try {
                            final createdUser = await ref
                                .read(adminRepositoryProvider)
                                .createUser(
                                  username: u,
                                  email: emailCtrl.text.trim(),
                                  displayName: displayCtrl.text.trim(),
                                  password: pwd,
                                  householdId: createNewHousehold
                                      ? null
                                      : selectedHouseholdId,
                                  newHouseholdName:
                                      createNewHousehold ? newHh : null,
                                  isAdmin: isAdminFlag,
                                );
                            if (!ctx.mounted) return;
                            Navigator.of(ctx).pop(
                              (user: createdUser, password: pwd),
                            );
                          } catch (e) {
                            if (!ctx.mounted) return;
                            setModalState(() {
                              submitting = false;
                              inlineError = extractAdminErrorMessage(e);
                            });
                          }
                        },
                  child: submitting
                      ? const SizedBox(
                          height: 18,
                          width: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.background,
                          ),
                        )
                      : const Text('Créer le compte'),
                ),
              ],
            ),
          );
        },
      ),
    );

    usernameCtrl.dispose();
    displayCtrl.dispose();
    emailCtrl.dispose();
    passwordCtrl.dispose();
    newHouseholdCtrl.dispose();

    if (created != null && mounted) {
      ref.invalidate(adminOverviewProvider);
      await _showCredentialsDialog(
        title: 'Compte créé',
        username: created.user.username,
        password: created.password,
        householdName: created.user.householdName,
      );
    }
  }

  Future<void> _openUserEditor(
    AdminUserModel user,
    AdminOverviewModel overview,
    String? currentUserId,
  ) async {
    final changed = await showAdminUserEditorSheet(
      context,
      user: user,
      households: overview.households,
      defaultAiDailyLimit: overview.settings.aiDailyLimitDefault,
      isSelf: user.id == currentUserId,
      onShowCredentials: _showCredentialsDialog,
      onNotify: _showSnack,
    );
    if (changed && mounted) {
      ref.invalidate(adminOverviewProvider);
      await ref.read(authProvider.notifier).refreshCurrentUser();
      await ref.read(profileProvider.notifier).load(silent: true);
    }
  }

  Future<void> _openCreateOrRenameHouseholdDialog({
    AdminHouseholdModel? existing,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final result = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          existing == null ? 'Nouveau foyer' : 'Renommer le foyer',
        ),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Nom du foyer',
            hintText: 'Ex. : Foyer Maman',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () {
              final clean = nameCtrl.text.trim();
              if (clean.isEmpty) return;
              Navigator.of(ctx).pop(clean);
            },
            child: Text(existing == null ? 'Créer' : 'Enregistrer'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    if (result == null) return;
    try {
      final repo = ref.read(adminRepositoryProvider);
      if (existing == null) {
        await repo.createHousehold(result);
        _showSnack('Foyer « $result » créé.');
      } else {
        await repo.renameHousehold(existing.id, result);
        await ref.read(authProvider.notifier).refreshCurrentUser();
        await ref.read(profileProvider.notifier).load(silent: true);
        _showSnack('Foyer renommé en « $result ».');
      }
      ref.invalidate(adminOverviewProvider);
    } catch (e) {
      _showSnack(extractAdminErrorMessage(e), isError: true);
    }
  }

  Future<void> _confirmDeleteHousehold(AdminHouseholdModel hh) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Supprimer ce foyer ?'),
        content: Text(
          'Le foyer vide « ${hh.name} » ainsi que ses éventuelles recettes/aliments orphelins seront supprimés.',
          style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(adminRepositoryProvider).deleteHousehold(hh.id);
      ref.invalidate(adminOverviewProvider);
      _showSnack('Foyer « ${hh.name} » supprimé.');
    } catch (e) {
      _showSnack(extractAdminErrorMessage(e), isError: true);
    }
  }

  Future<void> _toggleSetting({
    bool? allowPublicRegistration,
    bool? aiEnabled,
  }) async {
    setState(() => _savingSettings = true);
    try {
      await ref.read(adminRepositoryProvider).updateSettings(
            allowPublicRegistration: allowPublicRegistration,
            aiEnabled: aiEnabled,
          );
      ref.invalidate(adminOverviewProvider);
      ref.invalidate(appConfigProvider);
      if (allowPublicRegistration != null) {
        _showSnack(
          allowPublicRegistration
              ? 'Inscriptions publiques activées.'
              : 'Inscriptions publiques verrouillées.',
        );
      } else if (aiEnabled != null) {
        _showSnack(
          aiEnabled
              ? 'Fonctions IA réactivées globalement.'
              : 'Kill switch activé : fonctions IA suspendues.',
        );
      }
    } catch (e) {
      _showSnack(extractAdminErrorMessage(e), isError: true);
    } finally {
      if (mounted) {
        setState(() => _savingSettings = false);
      }
    }
  }

  Future<void> _saveQuotaAndBannerSettings() async {
    final userLimit = int.tryParse(_userLimitCtrl.text.trim());
    final globalLimit = int.tryParse(_globalLimitCtrl.text.trim());
    if (userLimit == null || userLimit < 0) {
      _showSnack(
        'Quota IA par utilisateur invalide (entier ≥ 0, 0 = illimité).',
        isError: true,
      );
      return;
    }
    if (globalLimit == null || globalLimit < 0) {
      _showSnack(
        'Plafond IA global invalide (entier ≥ 0, 0 = illimité).',
        isError: true,
      );
      return;
    }

    setState(() => _savingSettings = true);
    try {
      final updated = await ref.read(adminRepositoryProvider).updateSettings(
            aiDailyLimitDefault: userLimit,
            aiGlobalDailyLimit: globalLimit,
            maintenanceBanner: _bannerCtrl.text.trim(),
          );
      _syncSystemControllers(updated, force: true);
      ref.invalidate(adminOverviewProvider);
      ref.invalidate(appConfigProvider);
      ref.read(dismissedMaintenanceBannerProvider.notifier).state = null;
      _showSnack('Paramètres système enregistrés.');
    } catch (e) {
      _showSnack(extractAdminErrorMessage(e), isError: true);
    } finally {
      if (mounted) {
        setState(() => _savingSettings = false);
      }
    }
  }

  Future<void> _downloadBackup() async {
    if (_downloadingBackup) return;
    setState(() => _downloadingBackup = true);
    try {
      final archive =
          await ref.read(adminRepositoryProvider).downloadBackupArchive();
      final feedback = await saveOrShareBackupFile(
        filename: archive.filename,
        bytes: archive.bytes,
      );
      _showSnack(
        '$feedback (${formatBytesFr(archive.bytes.length)})',
      );
    } catch (e) {
      _showSnack(extractAdminErrorMessage(e), isError: true);
    } finally {
      if (mounted) {
        setState(() => _downloadingBackup = false);
      }
    }
  }

  Future<void> _confirmPurgeAiLogs() async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Purger les logs IA (> 30 j) ?'),
        content: const Text(
          'Toutes les entrées du journal IA antérieures à 30 jours seront définitivement supprimées pour alléger la base PostgreSQL.',
          style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.warning,
              foregroundColor: AppColors.background,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Purger'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _purgingLogs = true);
    try {
      final res =
          await ref.read(adminRepositoryProvider).purgeAiLogs(olderThanDays: 30);
      ref.invalidate(adminOverviewProvider);
      _showSnack(res.message);
    } catch (e) {
      _showSnack(extractAdminErrorMessage(e), isError: true);
    } finally {
      if (mounted) {
        setState(() => _purgingLogs = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final overviewAsync = ref.watch(adminOverviewProvider);
    final currentUserId = ref.watch(authProvider).user?.id;

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          title: const Row(
            children: [
              Icon(Icons.admin_panel_settings, size: 22, color: _kAdminAccent),
              SizedBox(width: 8),
              Text(
                'Console Admin',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Actualiser',
              onPressed: _refresh,
              icon: const Icon(LucideIcons.refreshCw, size: 18),
            ),
          ],
          bottom: const TabBar(
            isScrollable: false,
            indicatorColor: _kAdminAccent,
            indicatorWeight: 2.5,
            labelColor: AppColors.textPrimary,
            unselectedLabelColor: AppColors.textSecondary,
            labelPadding: EdgeInsets.symmetric(horizontal: 4),
            labelStyle: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
            unselectedLabelStyle:
                TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            tabs: [
              Tab(text: 'Cockpit'),
              Tab(text: 'Utilisateurs'),
              Tab(text: 'Foyers'),
              Tab(text: 'Système'),
            ],
          ),
        ),
        body: overviewAsync.when(
          loading: () => ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
            children: const [
              Row(
                children: [
                  Expanded(child: ShimmerBox(height: 108, borderRadius: 18)),
                  SizedBox(width: 10),
                  Expanded(child: ShimmerBox(height: 108, borderRadius: 18)),
                ],
              ),
              SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: ShimmerBox(height: 108, borderRadius: 18)),
                  SizedBox(width: 10),
                  Expanded(child: ShimmerBox(height: 108, borderRadius: 18)),
                ],
              ),
              SizedBox(height: 14),
              ShimmerBox(height: 180, borderRadius: 18),
              SizedBox(height: 12),
              ShimmerBox(height: 120, borderRadius: 18),
            ],
          ),
          error: (e, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    LucideIcons.shieldAlert,
                    size: 36,
                    color: AppColors.error,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    extractAdminErrorMessage(e),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 14),
                  ElevatedButton(
                    onPressed: () => ref.invalidate(adminOverviewProvider),
                    child: const Text('Réessayer'),
                  ),
                ],
              ),
            ),
          ),
          data: (overview) {
            _syncSystemControllers(overview.settings);
            final listBottomPad = computeEdgeToEdgeBottomPadding(
              context,
              closedExtra: 28,
              minClosedPadding: 36,
            );

            return TabBarView(
              children: [
                // TAB 1: COCKPIT
                _CockpitTab(
                  overview: overview,
                  bottomPadding: listBottomPad,
                  onRefresh: _refresh,
                  onOpenAiLogs: () => showAdminAiLogsSheet(context),
                ),

                // TAB 2: UTILISATEURS
                RefreshIndicator(
                  color: _kAdminAccent,
                  backgroundColor: AppColors.surface,
                  onRefresh: _refresh,
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(16, 14, 16, listBottomPad),
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${overview.users.length} compte${overview.users.length > 1 ? 's' : ''} · ${overview.counts.usersActive} actif${overview.counts.usersActive > 1 ? 's' : ''}',
                              style: AppTheme.numericStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                          ElevatedButton.icon(
                            onPressed: () =>
                                _openCreateUserSheet(overview.households),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _kAdminAccent,
                              foregroundColor: AppColors.background,
                              minimumSize: const Size(0, 40),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(LucideIcons.plus, size: 16),
                            label: const Text(
                              'Créer',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      for (final user in overview.users) ...[
                        _RichAdminUserCard(
                          user: user,
                          isSelf: user.id == currentUserId,
                          defaultAiDailyLimit:
                              overview.settings.aiDailyLimitDefault,
                          onTap: () => _openUserEditor(
                            user,
                            overview,
                            currentUserId,
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                    ],
                  ),
                ),

                // TAB 3: FOYERS
                RefreshIndicator(
                  color: _kAdminAccent,
                  backgroundColor: AppColors.surface,
                  onRefresh: _refresh,
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(16, 14, 16, listBottomPad),
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${overview.households.length} foyer${overview.households.length > 1 ? 's' : ''} isolé${overview.households.length > 1 ? 's' : ''}',
                              style: AppTheme.numericStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                          ElevatedButton.icon(
                            onPressed: () =>
                                _openCreateOrRenameHouseholdDialog(),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _kAdminAccent,
                              foregroundColor: AppColors.background,
                              minimumSize: const Size(0, 40),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(LucideIcons.plus, size: 16),
                            label: const Text(
                              'Nouveau foyer',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      for (final hh in overview.households) ...[
                        _AdminHouseholdCard(
                          household: hh,
                          onRename: () => _openCreateOrRenameHouseholdDialog(
                            existing: hh,
                          ),
                          onDelete: hh.membersCount == 0
                              ? () => _confirmDeleteHousehold(hh)
                              : null,
                        ),
                        const SizedBox(height: 10),
                      ],
                    ],
                  ),
                ),

                // TAB 4: SYSTÈME
                RefreshIndicator(
                  color: _kAdminAccent,
                  backgroundColor: AppColors.surface,
                  onRefresh: _refresh,
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(16, 14, 16, listBottomPad),
                    children: [
                      const _AdminSectionHeader(
                        icon: LucideIcons.slidersHorizontal,
                        title: 'Sécurité & Quotas IA',
                      ),
                      const SizedBox(height: 8),
                      Container(
                        decoration: AppTheme.matteCardDecoration(),
                        padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
                        child: Material(
                          type: MaterialType.transparency,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                            SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              activeThumbColor: _kAdminAccent,
                              title: const Text(
                                'Inscriptions publiques',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              subtitle: const Text(
                                'Désactivé : création de comptes réservée à l’admin.',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              value: overview.settings.allowPublicRegistration,
                              onChanged: _savingSettings
                                  ? null
                                  : (v) => _toggleSetting(
                                        allowPublicRegistration: v,
                                      ),
                            ),
                            const Divider(height: 1, color: AppColors.border),
                            SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              activeThumbColor: AppColors.carbs,
                              title: Row(
                                children: [
                                  const Text(
                                    'Fonctions IA actives',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  _PillTag(
                                    label: overview.settings.aiEnabled
                                        ? 'ACTIF'
                                        : 'COUPÉ',
                                    color: overview.settings.aiEnabled
                                        ? AppColors.carbs
                                        : AppColors.error,
                                  ),
                                ],
                              ),
                              subtitle: const Text(
                                'Kill switch global : coupe immédiatement tous les appels Gemini.',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              value: overview.settings.aiEnabled,
                              onChanged: _savingSettings
                                  ? null
                                  : (v) => _toggleSetting(aiEnabled: v),
                            ),
                            const Divider(height: 16, color: AppColors.border),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _userLimitCtrl,
                                    enabled: !_savingSettings,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                    ],
                                    decoration: const InputDecoration(
                                      labelText: 'Quota / utilisateur / j',
                                      helperText: '0 = illimité',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    controller: _globalLimitCtrl,
                                    enabled: !_savingSettings,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                    ],
                                    decoration: const InputDecoration(
                                      labelText: 'Plafond global / j',
                                      helperText: '0 = illimité',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              controller: _bannerCtrl,
                              enabled: !_savingSettings,
                              maxLines: 2,
                              maxLength: 500,
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Bannière de maintenance (globale)',
                                hintText:
                                    'Ex. : Maintenance serveur prévue ce soir à 23h00',
                                helperText:
                                    'Laissez vide pour n’afficher aucun bandeau.',
                              ),
                            ),
                            if (_bannerCtrl.text.trim().isNotEmpty) ...[
                              const SizedBox(height: 10),
                              const Text(
                                'Aperçu en direct',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textMuted,
                                ),
                              ),
                              const SizedBox(height: 6),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: MaintenanceBannerPreview(
                                  message: _bannerCtrl.text.trim(),
                                ),
                              ),
                            ],
                            const SizedBox(height: 14),
                            ElevatedButton.icon(
                              onPressed: _savingSettings
                                  ? null
                                  : _saveQuotaAndBannerSettings,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _kAdminAccent,
                                foregroundColor: AppColors.background,
                              ),
                              icon: _savingSettings
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: AppColors.background,
                                      ),
                                    )
                                  : const Icon(LucideIcons.save, size: 17),
                              label: Text(
                                _savingSettings
                                    ? 'Enregistrement...'
                                    : 'Enregistrer les réglages',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      const _AdminSectionHeader(
                        icon: LucideIcons.hardDriveDownload,
                        title: 'Maintenance & Backups',
                      ),
                      const SizedBox(height: 8),
                      Container(
                        decoration: AppTheme.matteCardDecoration(),
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              'Export JSON compressé complet (foyers, comptes, profils, aliments perso, recettes, journal, pesées, check-ins et historique des cibles).',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                                height: 1.35,
                              ),
                            ),
                            const SizedBox(height: 12),
                            ElevatedButton.icon(
                              onPressed:
                                  _downloadingBackup ? null : _downloadBackup,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.calories,
                                foregroundColor: AppColors.background,
                              ),
                              icon: _downloadingBackup
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: AppColors.background,
                                      ),
                                    )
                                  : const Icon(LucideIcons.download, size: 17),
                              label: Text(
                                _downloadingBackup
                                    ? 'Préparation de l’archive...'
                                    : 'Télécharger Backup (.json.gz)',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed:
                                  _purgingLogs ? null : _confirmPurgeAiLogs,
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(44),
                                foregroundColor: AppColors.warning,
                                side: BorderSide(
                                  color:
                                      AppColors.warning.withValues(alpha: 0.45),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              icon: _purgingLogs
                                  ? const SizedBox(
                                      width: 15,
                                      height: 15,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: AppColors.warning,
                                      ),
                                    )
                                  : const Icon(LucideIcons.trash2, size: 16),
                              label: const Text(
                                'Purger les logs IA (> 30 j)',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CockpitTab extends StatelessWidget {
  const _CockpitTab({
    required this.overview,
    required this.bottomPadding,
    required this.onRefresh,
    required this.onOpenAiLogs,
  });

  final AdminOverviewModel overview;
  final double bottomPadding;
  final Future<void> Function() onRefresh;
  final VoidCallback onOpenAiLogs;

  @override
  Widget build(BuildContext context) {
    final sys = overview.system;
    final counts = overview.counts;
    final ai = overview.aiTelemetry;

    final dbOk = sys.dbStatus.toLowerCase() == 'ok';
    final latencyLabel = sys.dbLatencyMs < 10
        ? '${sys.dbLatencyMs.toStringAsFixed(1).replaceAll('.', ',')} ms'
        : '${sys.dbLatencyMs.round()} ms';

    final aiQuotaRatio = ai.globalDailyLimit > 0
        ? (ai.callsToday / ai.globalDailyLimit).clamp(0.0, 1.0)
        : 0.0;
    final aiQuotaColor = !ai.aiEnabled
        ? AppColors.error
        : (aiQuotaRatio >= 0.9
            ? AppColors.error
            : (aiQuotaRatio >= 0.7 ? AppColors.warning : _kAdminAccent));

    final maxFeatureCalls = ai.byFeature.fold<int>(
      1,
      (prev, item) => math.max(prev, math.max(item.calls7d, item.calls30d)),
    );

    return RefreshIndicator(
      color: _kAdminAccent,
      backgroundColor: AppColors.surface,
      onRefresh: onRefresh,
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, 14, 16, bottomPadding),
        children: [
          // 2x2 KPI GRID
          Row(
            children: [
              Expanded(
                child: _KpiTile(
                  icon: LucideIcons.database,
                  accent: dbOk ? AppColors.carbs : AppColors.error,
                  label: 'Santé & BDD',
                  value: '${formatBytesFr(sys.dbSizeBytes)} · $latencyLabel',
                  subtitle: dbOk ? 'PostgreSQL OK' : 'Erreur BDD',
                  statusDotColor: dbOk ? AppColors.carbs : AppColors.error,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _KpiTile(
                  icon: LucideIcons.activity,
                  accent: AppColors.calories,
                  label: 'Uptime serveur',
                  value: formatUptimeFr(sys.uptimeSeconds),
                  subtitle:
                      'Py ${sys.pythonVersion} · ${sys.geminiConfigured ? 'Gemini OK' : 'Clé absente'}',
                  statusDotColor: sys.geminiConfigured
                      ? AppColors.carbs
                      : AppColors.warning,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _KpiTile(
                  icon: Icons.auto_awesome,
                  accent: aiQuotaColor,
                  label: 'Appels IA (jour)',
                  value: ai.globalDailyLimit > 0
                      ? '${ai.callsToday} / ${ai.globalDailyLimit}'
                      : '${ai.callsToday} / ∞',
                  subtitle: !ai.aiEnabled
                      ? 'IA désactivée'
                      : (ai.globalRemainingToday != null
                          ? '${ai.globalRemainingToday} restants'
                          : 'Plafond illimité'),
                  progress: ai.globalDailyLimit > 0 ? aiQuotaRatio : null,
                  progressColor: aiQuotaColor,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _KpiTile(
                  icon: LucideIcons.users,
                  accent: AppColors.weight,
                  label: 'Utilisateurs actifs',
                  value: '${counts.usersActive} / ${counts.usersTotal}',
                  subtitle:
                      '${counts.householdsTotal} foyer${counts.householdsTotal > 1 ? 's' : ''}',
                ),
              ),
            ],
          ),

          const SizedBox(height: 18),
          const _AdminSectionHeader(
            icon: Icons.auto_awesome,
            title: 'Télémétrie IA',
          ),
          const SizedBox(height: 8),
          Container(
            decoration: AppTheme.matteCardDecoration(),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    _MiniMetric(
                      label: '7 jours',
                      value: formatCompactCountFr(ai.calls7d),
                      color: _kAdminAccent,
                    ),
                    _MiniMetric(
                      label: '30 jours',
                      value: formatCompactCountFr(ai.calls30d),
                      color: AppColors.calories,
                    ),
                    _MiniMetric(
                      label: 'Erreurs 7j',
                      value:
                          '${ai.errorRate7d.toStringAsFixed(1).replaceAll('.', ',')} %',
                      color: ai.errorRate7d > 5.0
                          ? AppColors.error
                          : AppColors.carbs,
                    ),
                    _MiniMetric(
                      label: 'Tokens 7j',
                      value: formatCompactCountFr(ai.tokens7d),
                      color: AppColors.fat,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Divider(height: 1, color: AppColors.border),
                const SizedBox(height: 12),
                if (ai.byFeature.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Aucun appel IA enregistré sur les 30 derniers jours.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                  )
                else
                  for (final stat in ai.byFeature) ...[
                    _FeatureBarRow(
                      stat: stat,
                      maxCalls: maxFeatureCalls,
                    ),
                    const SizedBox(height: 10),
                  ],
                const SizedBox(height: 4),
                OutlinedButton.icon(
                  onPressed: onOpenAiLogs,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(42),
                    foregroundColor: _kAdminAccent,
                    side: BorderSide(
                      color: _kAdminAccent.withValues(alpha: 0.45),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(LucideIcons.scrollText, size: 16),
                  label: const Text(
                    'Voir le journal IA',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),
          const _AdminSectionHeader(
            icon: LucideIcons.layers,
            title: 'Volumétrie BDD',
          ),
          const SizedBox(height: 8),
          Container(
            decoration: AppTheme.matteCardDecoration(),
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Row(
                  children: [
                    _VolumetryCell(
                      label: 'Ciqual',
                      value: formatCompactCountFr(counts.foodsCiqual),
                      color: AppColors.calories,
                    ),
                    const SizedBox(width: 8),
                    _VolumetryCell(
                      label: 'OFF',
                      value: formatCompactCountFr(counts.foodsOff),
                      color: AppColors.protein,
                    ),
                    const SizedBox(width: 8),
                    _VolumetryCell(
                      label: 'Perso',
                      value: formatCompactCountFr(counts.foodsCustom),
                      color: AppColors.weight,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    _VolumetryCell(
                      label: 'Recettes',
                      value: formatCompactCountFr(counts.recipesTotal),
                      color: AppColors.bodyFat,
                    ),
                    const SizedBox(width: 8),
                    _VolumetryCell(
                      label: 'Logs repas',
                      value: formatCompactCountFr(counts.foodLogsTotal),
                      color: AppColors.carbs,
                    ),
                    const SizedBox(width: 8),
                    _VolumetryCell(
                      label: 'Pesées',
                      value: formatCompactCountFr(counts.weighInsTotal),
                      color: AppColors.fat,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _KpiTile extends StatelessWidget {
  const _KpiTile({
    required this.icon,
    required this.accent,
    required this.label,
    required this.value,
    required this.subtitle,
    this.statusDotColor,
    this.progress,
    this.progressColor,
  });

  final IconData icon;
  final Color accent;
  final String label;
  final String value;
  final String subtitle;
  final Color? statusDotColor;
  final double? progress;
  final Color? progressColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: AppTheme.matteCardDecoration(),
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 15, color: accent),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: AppTheme.numericStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          if (progress != null) ...[
            const SizedBox(height: 7),
            AnimatedMacroBar(
              value: progress!,
              color: progressColor ?? accent,
              minHeight: 4.5,
            ),
          ],
          const SizedBox(height: 6),
          Row(
            children: [
              if (statusDotColor != null) ...[
                Container(
                  width: 6.5,
                  height: 6.5,
                  decoration: BoxDecoration(
                    color: statusDotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
              ],
              Expanded(
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  const _MiniMetric({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10.5,
              color: AppColors.textMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: AppTheme.numericStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FeatureBarRow extends StatelessWidget {
  const _FeatureBarRow({
    required this.stat,
    required this.maxCalls,
  });

  final AdminAiFeatureStatModel stat;
  final int maxCalls;

  @override
  Widget build(BuildContext context) {
    final ratio =
        maxCalls > 0 ? (stat.calls30d / maxCalls).clamp(0.0, 1.0) : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                formatAiFeatureLabel(stat.feature),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Text(
              '7j: ${stat.calls7d} · 30j: ${stat.calls30d}${stat.avgLatencyMs > 0 ? ' · ${stat.avgLatencyMs} ms' : ''}',
              style: AppTheme.numericStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        AnimatedMacroBar(
          value: ratio,
          color: _kAdminAccent,
          minHeight: 5,
        ),
      ],
    );
  }
}

class _VolumetryCell extends StatelessWidget {
  const _VolumetryCell({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surfaceElevated,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.numericStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RichAdminUserCard extends StatelessWidget {
  const _RichAdminUserCard({
    required this.user,
    required this.isSelf,
    required this.defaultAiDailyLimit,
    required this.onTap,
  });

  final AdminUserModel user;
  final bool isSelf;
  final int defaultAiDailyLimit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final quotaText = formatUserAiQuotaSummary(
      usedToday: user.aiCallsToday,
      overrideLimit: user.aiDailyLimitOverride,
      defaultLimit: defaultAiDailyLimit,
    );
    final activityLabel = formatRelativeActivityFr(
      user.lastActiveAt,
      user.lastActivityDate,
    );
    final statusColor = user.isActive ? AppColors.carbs : AppColors.error;

    return PressableScale(
      onTap: onTap,
      scale: 0.985,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        decoration: AppTheme.matteCardDecoration(),
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 19,
                  backgroundColor: user.isAdmin
                      ? _kAdminAccent.withValues(alpha: 0.22)
                      : AppColors.surfaceElevated,
                  child: Text(
                    user.displayName.isNotEmpty
                        ? user.displayName[0].toUpperCase()
                        : '?',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color:
                          user.isAdmin ? _kAdminAccent : AppColors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              isSelf
                                  ? '${user.displayName} (vous)'
                                  : user.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (user.isAdmin) ...[
                            const SizedBox(width: 6),
                            const _PillTag(
                              label: 'ADMIN',
                              color: _kAdminAccent,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '@${user.username}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: _kAdminAccent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: _kAdminAccent.withValues(alpha: 0.35),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.auto_awesome,
                        size: 11,
                        color: _kAdminAccent,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        quotaText,
                        style: AppTheme.numericStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: _kAdminAccent,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(
                  LucideIcons.chevronRight,
                  size: 16,
                  color: AppColors.textMuted,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: statusColor.withValues(alpha: 0.4),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: statusColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        user.isActive ? 'Actif' : 'Suspendu',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: statusColor,
                        ),
                      ),
                    ],
                  ),
                ),
                _PillTag(
                  label: user.householdName ?? 'Sans foyer',
                  color: AppColors.calories,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    activityLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                ),
                Text(
                  '${formatCompactCountFr(user.foodLogsCount)} logs',
                  style: AppTheme.numericStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AdminHouseholdCard extends StatelessWidget {
  const _AdminHouseholdCard({
    required this.household,
    required this.onRename,
    required this.onDelete,
  });

  final AdminHouseholdModel household;
  final VoidCallback onRename;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: AppTheme.matteCardDecoration(),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AppColors.calories.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(11),
            ),
            child: const Icon(
              LucideIcons.house,
              size: 18,
              color: AppColors.calories,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  household.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${household.membersCount} membre${household.membersCount > 1 ? 's' : ''} · ${household.customFoodsCount} aliment${household.customFoodsCount > 1 ? 's' : ''} perso · ${household.recipesCount} recette${household.recipesCount > 1 ? 's' : ''}',
                  style: AppTheme.numericStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Renommer',
            visualDensity: VisualDensity.compact,
            onPressed: onRename,
            icon: const Icon(LucideIcons.pencil, size: 16),
          ),
          IconButton(
            tooltip: onDelete == null
                ? 'Impossible de supprimer un foyer contenant des membres'
                : 'Supprimer le foyer',
            visualDensity: VisualDensity.compact,
            onPressed: onDelete,
            icon: Icon(
              LucideIcons.trash2,
              size: 16,
              color: onDelete != null ? AppColors.error : AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _AdminSectionHeader extends StatelessWidget {
  const _AdminSectionHeader({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 15, color: _kAdminAccent),
        const SizedBox(width: 7),
        Text(
          title,
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _PillTag extends StatelessWidget {
  const _PillTag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4), width: 0.8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }
}

/// Reusable discrete maintenance banner preview used in Admin Console System tab
/// and matching the live shell banner styling.
class MaintenanceBannerPreview extends StatelessWidget {
  const MaintenanceBannerPreview({
    super.key,
    required this.message,
    this.onDismiss,
  });

  final String message;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    const indigo = Color(0xFF818CF8);
    const amber = Color(0xFFF59E0B);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF191928), Color(0xFF201A14)],
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ),
        border: Border(
          bottom: BorderSide(
            color: amber.withValues(alpha: 0.36),
            width: 1,
          ),
        ),
      ),
      child: Row(
        children: [
          const Icon(LucideIcons.megaphone, size: 14.5, color: indigo),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.8,
                fontWeight: FontWeight.w600,
                color: Color(0xFFE5E7EB),
                height: 1.25,
              ),
            ),
          ),
          if (onDismiss != null) ...[
            const SizedBox(width: 6),
            InkWell(
              onTap: onDismiss,
              borderRadius: BorderRadius.circular(999),
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Icon(
                  LucideIcons.x,
                  size: 14,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
