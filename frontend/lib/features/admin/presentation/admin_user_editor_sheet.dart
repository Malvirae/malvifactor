import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:malvifactor/core/theme/app_theme.dart';
import 'package:malvifactor/core/widgets/motion_widgets.dart';
import 'package:malvifactor/features/admin/data/admin_repository.dart';
import 'package:malvifactor/features/admin/presentation/admin_formatters.dart';

const Color _kEditorAccent = Color(0xFF818CF8);

enum _AiQuotaMode { defaultLimit, unlimited, custom }

String generateReadableAdminPassword() {
  const letters = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz';
  const digits = '23456789';
  final rng = math.Random.secure();
  String pick(String pool, int count) =>
      List.generate(count, (_) => pool[rng.nextInt(pool.length)]).join();
  return '${pick(letters, 4)}-${pick(digits, 4)}-${pick(letters, 2)}';
}

/// Returns `true` when the user record was updated, deleted, or had sessions/password mutated.
Future<bool> showAdminUserEditorSheet(
  BuildContext context, {
  required AdminUserModel user,
  required List<AdminHouseholdModel> households,
  required int defaultAiDailyLimit,
  required bool isSelf,
  required Future<void> Function({
    required String title,
    required String username,
    required String password,
    String? householdName,
  }) onShowCredentials,
  required void Function(String message, {bool isError}) onNotify,
}) async {
  final changed = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => _AdminUserEditorSheet(
      user: user,
      households: households,
      defaultAiDailyLimit: defaultAiDailyLimit,
      isSelf: isSelf,
      onShowCredentials: onShowCredentials,
      onNotify: onNotify,
    ),
  );
  return changed == true;
}

class _AdminUserEditorSheet extends ConsumerStatefulWidget {
  const _AdminUserEditorSheet({
    required this.user,
    required this.households,
    required this.defaultAiDailyLimit,
    required this.isSelf,
    required this.onShowCredentials,
    required this.onNotify,
  });

  final AdminUserModel user;
  final List<AdminHouseholdModel> households;
  final int defaultAiDailyLimit;
  final bool isSelf;
  final Future<void> Function({
    required String title,
    required String username,
    required String password,
    String? householdName,
  }) onShowCredentials;
  final void Function(String message, {bool isError}) onNotify;

  @override
  ConsumerState<_AdminUserEditorSheet> createState() =>
      _AdminUserEditorSheetState();
}

class _AdminUserEditorSheetState extends ConsumerState<_AdminUserEditorSheet> {
  late final TextEditingController _displayNameCtrl;
  late final TextEditingController _usernameCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _customQuotaCtrl;

  int? _selectedHouseholdId;
  late bool _isAdmin;
  late bool _isActive;
  late _AiQuotaMode _quotaMode;
  bool _saving = false;
  bool _busySecurity = false;
  String? _inlineError;

  @override
  void initState() {
    super.initState();
    final u = widget.user;
    _displayNameCtrl = TextEditingController(text: u.displayName);
    _usernameCtrl = TextEditingController(text: u.username);
    _emailCtrl = TextEditingController(text: u.email);
    _selectedHouseholdId = u.householdId ??
        (widget.households.isNotEmpty ? widget.households.first.id : null);
    _isAdmin = u.isAdmin;
    _isActive = u.isActive;

    if (u.aiDailyLimitOverride == null) {
      _quotaMode = _AiQuotaMode.defaultLimit;
      _customQuotaCtrl =
          TextEditingController(text: widget.defaultAiDailyLimit.toString());
    } else if (u.aiDailyLimitOverride == 0) {
      _quotaMode = _AiQuotaMode.unlimited;
      _customQuotaCtrl =
          TextEditingController(text: widget.defaultAiDailyLimit.toString());
    } else {
      _quotaMode = _AiQuotaMode.custom;
      _customQuotaCtrl =
          TextEditingController(text: u.aiDailyLimitOverride.toString());
    }
  }

  @override
  void dispose() {
    _displayNameCtrl.dispose();
    _usernameCtrl.dispose();
    _emailCtrl.dispose();
    _customQuotaCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveUser() async {
    final display = _displayNameCtrl.text.trim();
    final username = _usernameCtrl.text.trim();
    final email = _emailCtrl.text.trim();

    if (display.isEmpty) {
      setState(() => _inlineError = 'Le nom affiché est requis.');
      return;
    }
    if (username.length < 2) {
      setState(
        () => _inlineError = 'L’identifiant doit contenir au moins 2 caractères.',
      );
      return;
    }
    if (!email.contains('@') || !email.split('@').last.contains('.')) {
      setState(() => _inlineError = 'Adresse email invalide.');
      return;
    }

    int? quotaOverride;
    switch (_quotaMode) {
      case _AiQuotaMode.defaultLimit:
        quotaOverride = null;
      case _AiQuotaMode.unlimited:
        quotaOverride = 0;
      case _AiQuotaMode.custom:
        final parsed = int.tryParse(_customQuotaCtrl.text.trim());
        if (parsed == null || parsed < 1) {
          setState(
            () => _inlineError =
                'Indiquez un quota journalier entier supérieur ou égal à 1.',
          );
          return;
        }
        quotaOverride = parsed;
    }

    setState(() {
      _saving = true;
      _inlineError = null;
    });

    try {
      await ref.read(adminRepositoryProvider).updateUser(
            widget.user.id,
            displayName: display,
            username: username,
            email: email,
            householdId: _selectedHouseholdId,
            isAdmin: widget.isSelf ? null : _isAdmin,
            isActive: widget.isSelf ? null : _isActive,
            aiDailyLimitOverride: quotaOverride,
            includeAiDailyLimitOverride: true,
          );
      if (!mounted) return;
      widget.onNotify('Compte « $username » mis à jour.');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _inlineError = extractAdminErrorMessage(e);
      });
    }
  }

  Future<void> _resetPassword() async {
    final pwdCtrl = TextEditingController(text: generateReadableAdminPassword());
    var obscure = false;
    String? dialogError;

    final newPwd = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text('Mot de passe · @${widget.user.username}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'La réinitialisation déconnectera immédiatement toutes les sessions actives de cet utilisateur.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 12),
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
                      () => pwdCtrl.text = generateReadableAdminPassword(),
                    ),
                    icon: const Icon(LucideIcons.dices, size: 18),
                  ),
                ],
              ),
              if (dialogError != null) ...[
                const SizedBox(height: 8),
                Text(
                  dialogError!,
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
                    () => dialogError = 'Minimum 6 caractères requis.',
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
    pwdCtrl.dispose();
    if (newPwd == null || !mounted) return;

    setState(() => _busySecurity = true);
    try {
      await ref
          .read(adminRepositoryProvider)
          .resetPassword(widget.user.id, newPwd);
      if (!mounted) return;
      Navigator.of(context).pop(true);
      await widget.onShowCredentials(
        title: 'Mot de passe réinitialisé',
        username: widget.user.username,
        password: newPwd,
        householdName: widget.user.householdName,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _busySecurity = false);
      widget.onNotify(extractAdminErrorMessage(e), isError: true);
    }
  }

  Future<void> _revokeSessions() async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Révoquer toutes les sessions ?'),
        content: Text(
          'Tous les appareils connectés au compte « @${widget.user.username} » seront immédiatement déconnectés et devront se reconnecter.',
          style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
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
            child: const Text('Révoquer'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busySecurity = true);
    try {
      final msg =
          await ref.read(adminRepositoryProvider).revokeSessions(widget.user.id);
      if (!mounted) return;
      widget.onNotify(msg);
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busySecurity = false);
      widget.onNotify(extractAdminErrorMessage(e), isError: true);
    }
  }

  Future<void> _deleteAccountWithUsernameConfirm() async {
    final confirmCtrl = TextEditingController();
    final targetUsername = widget.user.username;

    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final matches = confirmCtrl.text.trim() == targetUsername;
          return AlertDialog(
            backgroundColor: AppColors.surface,
            title: const Row(
              children: [
                Icon(LucideIcons.triangleAlert, color: AppColors.error, size: 20),
                SizedBox(width: 8),
                Expanded(child: Text('Supprimer ce compte ?')),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Cette action est irréversible. Le compte « ${widget.user.displayName} » (@$targetUsername), son journal alimentaire, ses pesées et ses check-ins seront définitivement supprimés.',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Saisissez « $targetUsername » pour confirmer :',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: confirmCtrl,
                  autofocus: true,
                  autocorrect: false,
                  onChanged: (_) => setDialogState(() {}),
                  decoration: InputDecoration(
                    hintText: targetUsername,
                  ),
                ),
              ],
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
                onPressed: matches ? () => Navigator.of(ctx).pop(true) : null,
                child: const Text('Supprimer définitivement'),
              ),
            ],
          );
        },
      ),
    );
    confirmCtrl.dispose();
    if (confirmed != true || !mounted) return;

    setState(() => _busySecurity = true);
    try {
      await ref.read(adminRepositoryProvider).deleteUser(widget.user.id);
      if (!mounted) return;
      widget.onNotify('Compte « @$targetUsername » supprimé.');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busySecurity = false);
      widget.onNotify(extractAdminErrorMessage(e), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.user;
    final busy = _saving || _busySecurity;
    final createdStr = DateFormat('dd/MM/yyyy').format(u.createdAt.toLocal());
    final defaultLabel = widget.defaultAiDailyLimit <= 0
        ? 'Défaut (∞)'
        : 'Défaut (${widget.defaultAiDailyLimit}/j)';

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.92,
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          18,
          10,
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

            // Header
            Row(
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: u.isAdmin
                      ? _kEditorAccent.withValues(alpha: 0.22)
                      : AppColors.surfaceElevated,
                  child: Text(
                    u.displayName.isNotEmpty
                        ? u.displayName[0].toUpperCase()
                        : '?',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color:
                          u.isAdmin ? _kEditorAccent : AppColors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.isSelf
                            ? '${u.displayName} (vous)'
                            : u.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        formatRelativeActivityFr(
                          u.lastActiveAt,
                          u.lastActivityDate,
                        ),
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  icon: const Icon(LucideIcons.x, size: 19),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Compact meta metrics
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _MetaBadge(
                  icon: LucideIcons.calendar,
                  text: 'Inscrit $createdStr',
                ),
                _MetaBadge(
                  icon: LucideIcons.utensils,
                  text: '${formatCompactCountFr(u.foodLogsCount)} logs',
                ),
                _MetaBadge(
                  icon: Icons.auto_awesome,
                  text:
                      'IA : ${formatUserAiQuotaSummary(usedToday: u.aiCallsToday, overrideLimit: u.aiDailyLimitOverride, defaultLimit: widget.defaultAiDailyLimit)} (7j : ${u.aiCalls7d})',
                ),
                _MetaBadge(
                  icon: LucideIcons.keyRound,
                  text: 'Session v${u.tokenVersion}',
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Identity fields
            const _SectionTitle('Identité & Foyer'),
            const SizedBox(height: 8),
            TextField(
              controller: _displayNameCtrl,
              enabled: !busy,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Nom affiché'),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _usernameCtrl,
                    enabled: !busy,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'Username',
                      prefixText: '@',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _emailCtrl,
                    enabled: !busy,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(labelText: 'Email'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (widget.households.isNotEmpty)
              DropdownButtonFormField<int>(
                initialValue: widget.households
                        .any((h) => h.id == _selectedHouseholdId)
                    ? _selectedHouseholdId
                    : widget.households.first.id,
                dropdownColor: AppColors.surfaceElevated,
                decoration: const InputDecoration(labelText: 'Foyer assigné'),
                items: widget.households
                    .map(
                      (h) => DropdownMenuItem<int>(
                        value: h.id,
                        child: Text(
                          '${h.name} (${h.membersCount} membre${h.membersCount > 1 ? 's' : ''})',
                        ),
                      ),
                    )
                    .toList(),
                onChanged: busy
                    ? null
                    : (v) => setState(() => _selectedHouseholdId = v),
              ),

            const SizedBox(height: 16),
            const _SectionTitle('Quota IA journalier'),
            const SizedBox(height: 8),
            SlidingSegmentedControl(
              labels: [defaultLabel, 'Illimité', 'Perso'],
              selectedIndex: _quotaMode.index,
              activePillColor: _kEditorAccent,
              activeTextColor: AppColors.background,
              trackColor: AppColors.background,
              onChanged: (idx) {
                if (busy) return;
                setState(() => _quotaMode = _AiQuotaMode.values[idx]);
              },
            ),
            if (_quotaMode == _AiQuotaMode.custom) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _customQuotaCtrl,
                enabled: !busy,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Limite personnalisée (appels IA / jour)',
                  hintText: 'ex. 30',
                ),
              ),
            ],

            const SizedBox(height: 16),
            const _SectionTitle('Rôle & Statut'),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(14),
                border:
                    Border.all(color: Colors.white.withValues(alpha: 0.06)),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  children: [
                    SwitchListTile.adaptive(
                    activeThumbColor: _kEditorAccent,
                    title: Row(
                      children: [
                        const Text(
                          'Administrateur',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (widget.isSelf) ...[
                          const SizedBox(width: 6),
                          const Icon(
                            LucideIcons.lock,
                            size: 13,
                            color: AppColors.textMuted,
                          ),
                        ],
                      ],
                    ),
                    subtitle: Text(
                      widget.isSelf
                          ? 'Verrouillé sur votre propre compte (garde-fou).'
                          : 'Accès complet à la Console Admin',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                    value: _isAdmin,
                    onChanged: (busy || widget.isSelf)
                        ? null
                        : (val) => setState(() => _isAdmin = val),
                  ),
                  const Divider(height: 1, color: AppColors.border),
                  SwitchListTile.adaptive(
                    activeThumbColor: AppColors.carbs,
                    title: Row(
                      children: [
                        const Text(
                          'Compte actif',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (widget.isSelf) ...[
                          const SizedBox(width: 6),
                          const Icon(
                            LucideIcons.lock,
                            size: 13,
                            color: AppColors.textMuted,
                          ),
                        ],
                      ],
                    ),
                    subtitle: Text(
                      widget.isSelf
                          ? 'Impossible de désactiver votre propre compte.'
                          : 'Désactiver suspend le compte et révoque ses sessions',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                    value: _isActive,
                    onChanged: (busy || widget.isSelf)
                        ? null
                        : (val) => setState(() => _isActive = val),
                  ),
                ],
                ),
              ),
            ),

            if (_inlineError != null) ...[
              const SizedBox(height: 12),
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
                  _inlineError!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],

            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: busy ? null : _saveUser,
              style: ElevatedButton.styleFrom(
                backgroundColor: _kEditorAccent,
                foregroundColor: AppColors.background,
              ),
              icon: _saving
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
                _saving ? 'Enregistrement...' : 'Enregistrer les modifications',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),

            const SizedBox(height: 20),
            const _SectionTitle('Sécurité des sessions'),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : _resetPassword,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      side: const BorderSide(color: AppColors.border),
                      foregroundColor: AppColors.textPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(LucideIcons.keyRound, size: 15),
                    label: const Text(
                      'Mot de passe',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : _revokeSessions,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      side: BorderSide(
                        color: AppColors.warning.withValues(alpha: 0.45),
                      ),
                      foregroundColor: AppColors.warning,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(LucideIcons.logOut, size: 15),
                    label: const Text(
                      'Révoquer sessions',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5),
                    ),
                  ),
                ),
              ],
            ),

            if (!widget.isSelf) ...[
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppColors.error.withValues(alpha: 0.30),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Row(
                      children: [
                        Icon(
                          LucideIcons.triangleAlert,
                          size: 15,
                          color: AppColors.error,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Zone danger',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.error,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed:
                          busy ? null : _deleteAccountWithUsernameConfirm,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(42),
                        foregroundColor: AppColors.error,
                        side: BorderSide(
                          color: AppColors.error.withValues(alpha: 0.5),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                      icon: const Icon(LucideIcons.trash2, size: 15),
                      label: const Text(
                        'Supprimer le compte',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w800,
        color: AppColors.textSecondary,
        letterSpacing: 0.2,
      ),
    );
  }
}

class _MetaBadge extends StatelessWidget {
  const _MetaBadge({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11.5, color: AppColors.textMuted),
          const SizedBox(width: 5),
          Text(
            text,
            style: AppTheme.numericStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
