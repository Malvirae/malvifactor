import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/admin/data/admin_repository.dart';
import 'package:malvifactor/features/auth/providers/auth_provider.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';

const Color _kAdminAccent = Color(0xFF818CF8);

String _generateReadablePassword() {
  const letters = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz';
  const digits = '23456789';
  final rng = math.Random.secure();
  String pick(String pool, int count) =>
      List.generate(count, (_) => pool[rng.nextInt(pool.length)]).join();
  return '${pick(letters, 4)}-${pick(digits, 4)}-${pick(letters, 2)}';
}

class AdminConsoleScreen extends ConsumerStatefulWidget {
  const AdminConsoleScreen({super.key});

  @override
  ConsumerState<AdminConsoleScreen> createState() => _AdminConsoleScreenState();
}

class _AdminConsoleScreenState extends ConsumerState<AdminConsoleScreen> {
  bool _togglingRegistration = false;

  Future<void> _refresh() async {
    final _ = await ref.refresh(adminOverviewProvider.future);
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
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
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
    final passwordCtrl = TextEditingController(text: _generateReadablePassword());
    final newHouseholdCtrl = TextEditingController();

    var obscure = false;
    var createNewHousehold = households.isEmpty;
    int? selectedHouseholdId =
        households.isNotEmpty ? households.first.id : null;
    var isAdminFlag = false;
    var submitting = false;
    String? inlineError;

    final created = await showModalBottomSheet<({AdminUserModel user, String password})>(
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
                                      _generateReadablePassword();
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
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment<bool>(
                        value: false,
                        enabled: households.isNotEmpty,
                        label: const Text('Foyer existant'),
                      ),
                      const ButtonSegment<bool>(
                        value: true,
                        label: Text('+ Nouveau foyer isolé'),
                      ),
                    ],
                    selected: {createNewHousehold},
                    onSelectionChanged: submitting
                        ? null
                        : (sel) => setModalState(
                              () => createNewHousehold = sel.first,
                            ),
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
                                '${h.name} (${h.memberCount} membre${h.memberCount > 1 ? 's' : ''})',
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
                    title: const Text(
                      'Droits administrateur',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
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

  Future<void> _openChangeHouseholdDialog(
    AdminUserModel user,
    List<AdminHouseholdModel> households,
  ) async {
    int? chosenId = user.householdId ??
        (households.isNotEmpty ? households.first.id : null);

    final confirmed = await showDialog<int>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text('Foyer de ${user.displayName}'),
          content: DropdownButtonFormField<int>(
            initialValue: chosenId,
            dropdownColor: AppColors.surfaceElevated,
            decoration: const InputDecoration(labelText: 'Foyer assigné'),
            items: households
                .map(
                  (h) => DropdownMenuItem<int>(
                    value: h.id,
                    child: Text(h.name),
                  ),
                )
                .toList(),
            onChanged: (v) => setDialogState(() => chosenId = v),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Annuler'),
            ),
            ElevatedButton(
              onPressed: chosenId == null
                  ? null
                  : () => Navigator.of(ctx).pop(chosenId),
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == null || confirmed == user.householdId) return;
    try {
      await ref
          .read(adminRepositoryProvider)
          .updateUser(user.id, householdId: confirmed);
      ref.invalidate(adminOverviewProvider);
      await ref.read(authProvider.notifier).refreshCurrentUser();
      await ref.read(profileProvider.notifier).load(silent: true);
      _showSnack('Foyer mis à jour pour ${user.displayName}.');
    } catch (e) {
      _showSnack(extractAdminErrorMessage(e), isError: true);
    }
  }

  Future<void> _openResetPasswordDialog(AdminUserModel user) async {
    final pwdCtrl = TextEditingController(text: _generateReadablePassword());
    var obscure = false;
    String? error;

    final newPwd = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text('Mot de passe · ${user.username}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: pwdCtrl,
                      obscureText: obscure,
                      decoration: InputDecoration(
                        labelText: 'Nouveau mot de passe',
                        suffixIcon: IconButton(
                          onPressed: () =>
                              setDialogState(() => obscure = !obscure),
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
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: 'Générer',
                    onPressed: () => setDialogState(
                      () => pwdCtrl.text = _generateReadablePassword(),
                    ),
                    icon: const Icon(LucideIcons.dices, size: 18),
                  ),
                ],
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: const TextStyle(color: AppColors.error, fontSize: 12),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Annuler'),
            ),
            ElevatedButton(
              onPressed: () {
                if (pwdCtrl.text.length < 6) {
                  setDialogState(
                    () => error = 'Minimum 6 caractères requis.',
                  );
                  return;
                }
                Navigator.of(ctx).pop(pwdCtrl.text);
              },
              child: const Text('Réinitialiser'),
            ),
          ],
        ),
      ),
    );

    if (newPwd == null) return;
    try {
      await ref.read(adminRepositoryProvider).resetPassword(user.id, newPwd);
      if (!mounted) return;
      await _showCredentialsDialog(
        title: 'Mot de passe réinitialisé',
        username: user.username,
        password: newPwd,
        householdName: user.householdName,
      );
    } catch (e) {
      _showSnack(extractAdminErrorMessage(e), isError: true);
    }
  }

  Future<void> _toggleUserActive(AdminUserModel user) async {
    try {
      await ref
          .read(adminRepositoryProvider)
          .updateUser(user.id, isActive: !user.isActive);
      ref.invalidate(adminOverviewProvider);
      _showSnack(
        user.isActive
            ? 'Compte « ${user.username} » désactivé.'
            : 'Compte « ${user.username} » réactivé.',
      );
    } catch (e) {
      _showSnack(extractAdminErrorMessage(e), isError: true);
    }
  }

  Future<void> _confirmDeleteUser(AdminUserModel user) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Supprimer ce compte ?'),
        content: Text(
          'Le compte « ${user.displayName} » (@${user.username}) ainsi que tout son journal, ses pesées et ses objectifs seront définitivement supprimés.',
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
            child: const Text('Supprimer définitivement'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(adminRepositoryProvider).deleteUser(user.id);
      ref.invalidate(adminOverviewProvider);
      _showSnack('Compte « ${user.username} » supprimé.');
    } catch (e) {
      _showSnack(extractAdminErrorMessage(e), isError: true);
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

  Future<void> _togglePublicRegistration(bool nextValue) async {
    setState(() => _togglingRegistration = true);
    try {
      await ref
          .read(adminRepositoryProvider)
          .updateAllowPublicRegistration(nextValue);
      ref.invalidate(adminOverviewProvider);
      _showSnack(
        nextValue
            ? 'Inscriptions publiques activées.'
            : 'Inscriptions publiques verrouillées (admin uniquement).',
      );
    } catch (e) {
      _showSnack(extractAdminErrorMessage(e), isError: true);
    } finally {
      if (mounted) {
        setState(() => _togglingRegistration = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final overviewAsync = ref.watch(adminOverviewProvider);
    final currentUserId = ref.watch(authProvider).user?.id;

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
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
          bottom: const TabBar(
            indicatorColor: _kAdminAccent,
            labelColor: AppColors.textPrimary,
            unselectedLabelColor: AppColors.textSecondary,
            tabs: [
              Tab(text: 'Utilisateurs'),
              Tab(text: 'Foyers & Sécurité'),
            ],
          ),
        ),
        body: overviewAsync.when(
          loading: () => ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: const [
              ShimmerBox(height: 92, borderRadius: 18),
              SizedBox(height: 12),
              ShimmerBox(height: 112, borderRadius: 16),
              SizedBox(height: 10),
              ShimmerBox(height: 112, borderRadius: 16),
              SizedBox(height: 10),
              ShimmerBox(height: 112, borderRadius: 16),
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
          data: (overview) => TabBarView(
            children: [
              // TAB 1: UTILISATEURS
              RefreshIndicator(
                color: _kAdminAccent,
                backgroundColor: AppColors.surface,
                onRefresh: _refresh,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                  children: [
                    ElevatedButton.icon(
                      onPressed: () => _openCreateUserSheet(overview.households),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _kAdminAccent,
                        foregroundColor: AppColors.background,
                        minimumSize: const Size.fromHeight(46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(13),
                        ),
                      ),
                      icon: const Icon(LucideIcons.userPlus, size: 18),
                      label: const Text(
                        'Créer un utilisateur',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    const SizedBox(height: 14),
                    for (final user in overview.users) ...[
                      _AdminUserCard(
                        user: user,
                        isSelf: user.id == currentUserId,
                        onChangeHousehold: () => _openChangeHouseholdDialog(
                          user,
                          overview.households,
                        ),
                        onResetPassword: () => _openResetPasswordDialog(user),
                        onToggleActive: () => _toggleUserActive(user),
                        onDelete: () => _confirmDeleteUser(user),
                      ),
                      const SizedBox(height: 10),
                    ],
                  ],
                ),
              ),

              // TAB 2: FOYERS & SÉCURITÉ
              RefreshIndicator(
                color: _kAdminAccent,
                backgroundColor: AppColors.surface,
                onRefresh: _refresh,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                  children: [
                    Container(
                      decoration: AppTheme.matteCardDecoration(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        activeThumbColor: _kAdminAccent,
                        title: const Text(
                          'Autoriser les inscriptions publiques',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        subtitle: const Padding(
                          padding: EdgeInsets.only(top: 3),
                          child: Text(
                            'Désactivé : seul l’administrateur peut créer de nouveaux comptes.',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                        value: overview.allowPublicRegistration,
                        onChanged: _togglingRegistration
                            ? null
                            : _togglePublicRegistration,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Foyers (cloisonnement)',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () =>
                              _openCreateOrRenameHouseholdDialog(),
                          icon: const Icon(LucideIcons.plus, size: 16),
                          label: const Text('Nouveau foyer'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    for (final hh in overview.households) ...[
                      _AdminHouseholdCard(
                        household: hh,
                        onRename: () => _openCreateOrRenameHouseholdDialog(
                          existing: hh,
                        ),
                        onDelete: hh.memberCount == 0
                            ? () => _confirmDeleteHousehold(hh)
                            : null,
                      ),
                      const SizedBox(height: 10),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AdminUserCard extends StatelessWidget {
  const _AdminUserCard({
    required this.user,
    required this.isSelf,
    required this.onChangeHousehold,
    required this.onResetPassword,
    required this.onToggleActive,
    required this.onDelete,
  });

  final AdminUserModel user;
  final bool isSelf;
  final VoidCallback onChangeHousehold;
  final VoidCallback onResetPassword;
  final VoidCallback onToggleActive;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final activityLabel = user.lastActivityDate != null
        ? 'Activité : ${DateFormat('dd/MM/yyyy').format(user.lastActivityDate!)}'
        : 'Aucune activité enregistrée';

    return Container(
      decoration: AppTheme.matteCardDecoration(),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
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
                    color: user.isAdmin ? _kAdminAccent : AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isSelf ? '${user.displayName} (vous)' : user.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '@${user.username} · ${user.email}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                color: AppColors.surfaceElevated,
                onSelected: (action) {
                  switch (action) {
                    case 'household':
                      onChangeHousehold();
                    case 'reset_pwd':
                      onResetPassword();
                    case 'toggle_active':
                      onToggleActive();
                    case 'delete':
                      onDelete();
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'household',
                    child: Row(
                      children: [
                        Icon(LucideIcons.house, size: 16),
                        SizedBox(width: 10),
                        Text('Changer de foyer'),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'reset_pwd',
                    child: Row(
                      children: [
                        Icon(LucideIcons.keyRound, size: 16),
                        SizedBox(width: 10),
                        Text('Réinitialiser le mot de passe'),
                      ],
                    ),
                  ),
                  if (!isSelf)
                    PopupMenuItem(
                      value: 'toggle_active',
                      child: Row(
                        children: [
                          Icon(
                            user.isActive
                                ? LucideIcons.userX
                                : LucideIcons.userCheck,
                            size: 16,
                            color: user.isActive
                                ? AppColors.warning
                                : AppColors.carbs,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            user.isActive ? 'Désactiver' : 'Réactiver',
                          ),
                        ],
                      ),
                    ),
                  if (!isSelf)
                    const PopupMenuItem(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(
                            LucideIcons.trash2,
                            size: 16,
                            color: AppColors.error,
                          ),
                          SizedBox(width: 10),
                          Text(
                            'Supprimer le compte',
                            style: TextStyle(color: AppColors.error),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (user.isAdmin)
                const _PillTag(
                  label: 'ADMIN',
                  color: _kAdminAccent,
                ),
              _PillTag(
                label: user.householdName ?? 'Sans foyer',
                color: AppColors.calories,
              ),
              _PillTag(
                label: user.isActive ? 'Actif' : 'Désactivé',
                color: user.isActive ? AppColors.carbs : AppColors.error,
              ),
              _PillTag(
                label: user.onboardingCompleted
                    ? 'Onboarding OK'
                    : 'Onboarding en attente',
                color: user.onboardingCompleted
                    ? AppColors.textSecondary
                    : AppColors.fat,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            activityLabel,
            style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
          ),
        ],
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
                  '${household.memberCount} membre${household.memberCount > 1 ? 's' : ''} · ${household.recipesCount} recette${household.recipesCount > 1 ? 's' : ''} · ${household.customFoodsCount} aliment${household.customFoodsCount > 1 ? 's' : ''} perso',
                  style: const TextStyle(
                    fontSize: 11.5,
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

class _PillTag extends StatelessWidget {
  const _PillTag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4), width: 0.8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
