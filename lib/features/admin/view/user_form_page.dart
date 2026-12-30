import 'dart:math';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_form_widgets.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/controller/auth_scope.dart';
import '../../auth/model/auth_session.dart';
import '../../auth/model/permissions.dart';
import '../controller/admin_api.dart';
import '../model/admin_quarry.dart';
import '../model/admin_user.dart';
import '../model/admin_user_filters.dart';
import '../utils/admin_validators.dart';
import '../widgets/admin_user_widgets.dart';
import '../widgets/credentials_dialog.dart';

/// Add a user, or edit one ([editing]). Pops `true` after a save.
class UserFormPage extends StatefulWidget {
  const UserFormPage({
    super.key,
    this.editing,
    this.initialQuarryId,
    this.quarries,
  });

  final AdminUser? editing;

  /// Preselected quarry when adding from a quarry's page.
  final String? initialQuarryId;

  /// Quarries to assign from; loaded here when not passed in.
  final List<AdminQuarry>? quarries;

  @override
  State<UserFormPage> createState() => _UserFormPageState();
}

class _UserFormPageState extends State<UserFormPage>
    with AdminOnlyGuard<UserFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final AdminApi _api = AdminApi(Supabase.instance.client);

  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _password;

  /// The role applied to every selected quarry, unless [_perQuarryRoles]
  /// overrides it. Also the single-quarry role.
  late AppRole _role;

  /// Quarries the user belongs to, home quarry first. Each carries its role.
  late List<_QuarryRoleChoice> _assignments;
  late bool _active;
  bool _obscure = false;
  bool _submitting = false;
  bool _quarryMissing = false;

  List<AdminQuarry>? _quarries;
  bool _quarriesRequested = false;

  bool get _isEdit => widget.editing != null;
  bool get _isAdminAccount => widget.editing?.role == AppRole.admin;
  bool get _multiple => _assignments.length > 1;

  /// What the shared role selector shows: Admin for an admin account, the
  /// common role when every quarry has the same one, nothing when they differ.
  AppRole? get _selectorRole {
    if (_isAdminAccount) return AppRole.admin;
    if (_assignments.isEmpty) return _role;
    final first = _assignments.first.role;
    return _assignments.every((a) => a.role == first) ? first : null;
  }

  bool _isSelf(BuildContext context) =>
      widget.editing != null &&
      AuthScope.of(context).session?.userId == widget.editing!.id;

  @override
  void initState() {
    super.initState();
    final user = widget.editing;
    _name = TextEditingController(text: user?.name ?? '');
    _phone = TextEditingController(text: user?.phone ?? '');
    _password = TextEditingController(
      text: user == null ? _suggestPassword() : '',
    );
    _role = user?.role ?? AppRole.user;
    if (_role == AppRole.admin) _role = AppRole.user;
    _active = user?.isActive ?? true;
    _quarries = widget.quarries;

    _assignments = [
      if (user != null && user.role != AppRole.admin)
        for (final m in user.memberships) _QuarryRoleChoice(m.quarryId, m.role)
      else if (widget.initialQuarryId != null)
        _QuarryRoleChoice(widget.initialQuarryId!, _role),
    ];
    if (_assignments.isNotEmpty) _role = _assignments.first.role;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_quarries != null || _quarriesRequested || _isAdminAccount) return;
    if (!Permissions.of(context).isAdmin) return;
    _quarriesRequested = true;
    _loadQuarries();
  }

  Future<void> _loadQuarries() async {
    try {
      final quarries = await _api.listQuarries();
      if (mounted) setState(() => _quarries = quarries);
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _password.dispose();
    super.dispose();
  }

  /// A readable temporary password that meets the server's rules: a word,
  /// a symbol and four digits, e.g. "Laterite#4821".
  static String _suggestPassword() {
    const words = ['Laterite', 'Quarry', 'Crusher', 'Kerala', 'Granite'];
    final random = Random.secure();
    final digits = (1000 + random.nextInt(9000)).toString();
    return '${words[random.nextInt(words.length)]}#$digits';
  }

  AdminQuarry? _quarryById(String id) =>
      _quarries?.where((q) => q.id == id).firstOrNull;

  String _quarryName(String id) {
    final q = _quarryById(id);
    if (q == null) return 'Quarry';
    return q.name.isEmpty ? 'Unnamed quarry' : q.name;
  }

  Future<void> _pickQuarries() async {
    final quarries = _quarries;
    if (quarries == null) return;
    if (quarries.isEmpty) {
      ToastificationHelper.showError(context, 'Create a quarry first.');
      return;
    }
    final picked = await showAssignQuarrySheet(
      context,
      quarries: quarries,
      selectedIds: [for (final a in _assignments) a.quarryId],
    );
    if (picked == null || !mounted) return;
    setState(() {
      // Keep the roles already chosen; new quarries take the shared role.
      final existing = {for (final a in _assignments) a.quarryId: a.role};
      _assignments = [
        for (final id in picked) _QuarryRoleChoice(id, existing[id] ?? _role),
      ];
      if (_assignments.length == 1) _role = _assignments.first.role;
      _quarryMissing = _assignments.isEmpty;
    });
  }

  void _setSharedRole(AppRole role) => setState(() {
    _role = role;
    for (final a in _assignments) {
      a.role = role;
    }
  });

  // ── Save ──────────────────────────────────────────────────────────────────

  List<AdminMembership> get _memberships => [
    for (final a in _assignments)
      AdminMembership(quarryId: a.quarryId, role: a.role),
  ];

  Future<void> _save() async {
    if (_submitting) return;
    final formOk = _formKey.currentState!.validate();
    final quarryOk = _isAdminAccount || _assignments.isNotEmpty;
    setState(() => _quarryMissing = !quarryOk);
    if (!formOk || !quarryOk) return;

    setState(() => _submitting = true);
    try {
      final saved = _isEdit ? await _saveEdit() : await _saveNew();
      if (!mounted) return;
      if (saved) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<bool> _saveNew() async {
    final password = _password.text;
    final result = await _api.createUser(
      quarries: _memberships,
      name: _name.text.trim(),
      phone: _phone.text.trim(),
      password: password,
    );
    var warning = result.warning;
    if (!_active) {
      try {
        await _api.setUserActive(userId: result.user.id, isActive: false);
      } catch (_) {
        warning =
            'The account was created but could not be switched off. '
            'Deactivate it from the user page.';
      }
    }
    if (!mounted) return false;
    await showCredentialsDialog(
      context,
      title: 'User added',
      phone: result.user.phone,
      tempPassword: password,
      extraWarning: warning,
    );
    return true;
  }

  bool get _membershipsChanged {
    final before = widget.editing!.memberships;
    if (before.length != _assignments.length) return true;
    for (final a in _assignments) {
      final match = before.where((m) => m.quarryId == a.quarryId).firstOrNull;
      if (match == null || match.role != a.role) return true;
    }
    return false;
  }

  Future<bool> _saveEdit() async {
    final user = widget.editing!;
    final self = _isSelf(context);
    final name = _name.text.trim();
    final warnings = <String>[];

    final nameChanged = name != user.name;
    final quarriesChanged = !_isAdminAccount && _membershipsChanged;
    if (nameChanged || quarriesChanged) {
      final result = await _api.updateUser(
        userId: user.id,
        name: nameChanged ? name : null,
        quarries: quarriesChanged ? _memberships : null,
      );
      if (result.warning != null) warnings.add(result.warning!);
    }
    if (!self && !_isAdminAccount && _active != user.isActive) {
      final result = await _api.setUserActive(
        userId: user.id,
        isActive: _active,
      );
      if (result.warning != null) warnings.add(result.warning!);
    }
    final password = _password.text;
    if (password.isNotEmpty) {
      final result = await _api.resetUserPassword(
        userId: user.id,
        password: password,
      );
      if (!mounted) return false;
      await showCredentialsDialog(
        context,
        title: 'Password reset',
        phone: result.phone,
        tempPassword: result.tempPassword,
        extraWarning: self
            ? null
            : 'This signs "$name" out on every device. They must use the '
                  'new password to sign in again.',
      );
    }
    if (!mounted) return false;
    if (warnings.isNotEmpty) {
      ToastificationHelper.showWarning(context, warnings.join(' '));
    } else {
      ToastificationHelper.showSuccess(context, 'User updated');
    }
    return true;
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final self = _isSelf(context);
    final lockedRole = self || _isAdminAccount;
    final showActive = !self && !_isAdminAccount;

    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        backgroundColor: context.colors.background,
        appBar: SlateAppBar(
          title: _isEdit ? 'Edit User' : 'Add User',
          titleFontSize: 17,
          titleSpacing: 0,
          toolbarHeight: d.height(56, minScale: 0.9),
          actions: [
            AppFormSaveAction(submitting: _submitting, onPressed: _save),
            SizedBox(width: d.width(8)),
          ],
        ),
        bottomNavigationBar: AppFormSubmitBar(
          submitting: _submitting,
          onPressed: _save,
          label: 'Save User',
        ),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: d.insets(left: 16, top: 16, right: 16, bottom: 24),
            children: [
              const AppFormLabel('Full name'),
              TextFormField(
                key: const ValueKey('user-form-name'),
                controller: _name,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.words,
                decoration: _decoration(context, hint: 'e.g. Anwar K.'),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Enter a name' : null,
              ),
              SizedBox(height: d.height(14)),
              const AppFormLabel('Phone number'),
              TextFormField(
                key: const ValueKey('user-form-phone'),
                controller: _phone,
                // The phone is the login id; it cannot change once created.
                enabled: !_submitting && !_isEdit,
                keyboardType: TextInputType.phone,
                inputFormatters: const [phoneInputFormatter],
                decoration: _decoration(context, hint: 'e.g. 98470 12345'),
                validator: _isEdit ? null : validateRequiredAdminPhone,
              ),
              SizedBox(height: d.height(14)),
              AppFormLabel(_isEdit ? 'New password' : 'Temporary password'),
              TextFormField(
                key: const ValueKey('user-form-password'),
                controller: _password,
                enabled: !_submitting,
                obscureText: _obscure,
                decoration: _decoration(
                  context,
                  hint: _isEdit ? 'Leave blank to keep the current one' : null,
                  suffix: IconButton(
                    tooltip: _obscure ? 'Show password' : 'Hide password',
                    onPressed: () => setState(() => _obscure = !_obscure),
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                  ),
                ),
                validator: (v) => (_isEdit && (v == null || v.isEmpty))
                    ? null
                    : validateNewPassword(v),
              ),
              SizedBox(height: d.height(14)),
              AppFormLabel(_multiple ? 'Role in each quarry' : 'Role'),
              _RoleSelector(
                value: _selectorRole,
                enabled: !_submitting && !lockedRole,
                onChanged: _setSharedRole,
                lockedReason: _isAdminAccount
                    ? 'Admin accounts keep the Admin role.'
                    : self
                    ? 'You cannot change your own role.'
                    : null,
              ),
              if (_multiple && !lockedRole) ...[
                SizedBox(height: d.height(6)),
                Text(
                  'Sets the role for every quarry. Adjust any below.',
                  style: TextStyle(
                    color: context.colors.textSecondary,
                    fontSize: d.font(13),
                  ),
                ),
              ],
              SizedBox(height: d.height(14)),
              AppFormLabel(_multiple ? 'Assigned quarries' : 'Assign quarry'),
              if (_isAdminAccount)
                _InfoBox(text: 'Admins can manage every quarry.')
              else ...[
                _QuarryField(
                  count: _assignments.length,
                  summary: _assignments.length == 1
                      ? _quarryName(_assignments.first.quarryId)
                      : null,
                  loading: _quarries == null,
                  error: _quarryMissing,
                  enabled: !_submitting,
                  onTap: _pickQuarries,
                ),
                if (_multiple) ...[
                  SizedBox(height: d.height(10)),
                  for (final (i, a) in _assignments.indexed) ...[
                    if (i > 0) SizedBox(height: d.height(8)),
                    _QuarryRoleRow(
                      name: _quarryName(a.quarryId),
                      role: a.role,
                      enabled: !_submitting && !lockedRole,
                      onChanged: (role) => setState(() => a.role = role),
                    ),
                  ],
                ],
                SizedBox(height: d.height(6)),
                Text(
                  _quarryMissing
                      ? 'Choose at least one quarry for this user'
                      : 'Tap to choose the quarries this user works at',
                  style: TextStyle(
                    color: _quarryMissing
                        ? AppColors.error
                        : context.colors.textSecondary,
                    fontSize: d.font(13),
                  ),
                ),
              ],
              if (showActive) ...[
                SizedBox(height: d.height(18)),
                AppOutlinedCard(
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Active account',
                              style: TextStyle(
                                color: context.colors.textPrimary,
                                fontSize: d.font(16),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            SizedBox(height: d.height(2)),
                            Text(
                              _isEdit
                                  ? 'Allow user to sign in'
                                  : 'Allow user to sign in immediately',
                              style: TextStyle(
                                color: context.colors.textSecondary,
                                fontSize: d.font(13),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        key: const ValueKey('user-form-active'),
                        value: _active,
                        onChanged: _submitting
                            ? null
                            : (v) => setState(() => _active = v),
                        activeThumbColor: Colors.white,
                        activeTrackColor: AppColors.accent,
                      ),
                    ],
                  ),
                ),
              ],
              if (_isEdit && widget.editing!.createdAt != null) ...[
                SizedBox(height: d.height(14)),
                Text(
                  'Joined ${Fmt.quarryDate(widget.editing!.createdAt!)}',
                  style: TextStyle(
                    color: context.colors.textSecondary,
                    fontSize: d.font(12.5),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  InputDecoration _decoration(
    BuildContext context, {
    String? hint,
    Widget? suffix,
  }) => appFormInputDecoration(
    context,
    hint: hint,
    suffix: suffix,
    radius: 12,
    outline: context.colors.textSecondary,
  );
}

/// A quarry the user is being assigned to, with its mutable role.
class _QuarryRoleChoice {
  _QuarryRoleChoice(this.quarryId, this.role);
  final String quarryId;
  AppRole role;
}

// ── Role selector ─────────────────────────────────────────────────────────────

class _RoleSelector extends StatelessWidget {
  const _RoleSelector({
    required this.value,
    required this.enabled,
    required this.onChanged,
    this.lockedReason,
  });

  /// Null when the quarries have different roles.
  final AppRole? value;
  final bool enabled;
  final ValueChanged<AppRole> onChanged;
  final String? lockedReason;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Row(
      children: [
        for (final (i, role) in const [
          AppRole.user,
          AppRole.superuser,
          AppRole.admin,
        ].indexed) ...[
          if (i > 0) SizedBox(width: d.width(8)),
          Expanded(
            child: _RoleBox(
              label: AdminUserFilters.roleLabel(role),
              selected: value == role,
              // A new admin is never minted from the app (see create-user).
              dimmed: role == AppRole.admin && value != AppRole.admin,
              onTap: () {
                if (lockedReason != null) {
                  ToastificationHelper.showWarning(context, lockedReason!);
                } else if (role == AppRole.admin) {
                  ToastificationHelper.showWarning(
                    context,
                    'Admin accounts are created by the platform owner.',
                  );
                } else if (enabled) {
                  onChanged(role);
                }
              },
            ),
          ),
        ],
      ],
    );
  }
}

class _RoleBox extends StatelessWidget {
  const _RoleBox({
    required this.label,
    required this.selected,
    required this.dimmed,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final radius = BorderRadius.circular(AppRadii.md);
    final fg = selected ? Colors.white : colors.textPrimary;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? AppColors.primary : colors.card,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: selected ? AppColors.primary : colors.textSecondary,
          ),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: SizedBox(
            height: d.touchHeight(48),
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  color: dimmed ? fg.withValues(alpha: 0.45) : fg,
                  fontSize: d.font(13.5),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Per-quarry role row (only when more than one quarry) ────────────────────────

class _QuarryRoleRow extends StatelessWidget {
  const _QuarryRoleRow({
    required this.name,
    required this.role,
    required this.enabled,
    required this.onChanged,
  });

  final String name;
  final AppRole role;
  final bool enabled;
  final ValueChanged<AppRole> onChanged;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return Container(
      padding: d.insets(left: 14, top: 12, right: 12, bottom: 12),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.cardOutline),
      ),
      child: Row(
        children: [
          AdminQuarryIcon(size: 32),
          SizedBox(width: d.width(12)),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: d.font(14.5),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          SizedBox(width: d.width(8)),
          _RoleToggle(role: role, enabled: enabled, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// Compact Manager / Observer toggle for one quarry row.
class _RoleToggle extends StatelessWidget {
  const _RoleToggle({
    required this.role,
    required this.enabled,
    required this.onChanged,
  });

  final AppRole role;
  final bool enabled;
  final ValueChanged<AppRole> onChanged;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final radius = BorderRadius.circular(AppRadii.full);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: radius,
        border: Border.all(color: AppColors.cardOutline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final r in const [AppRole.superuser, AppRole.user])
            GestureDetector(
              onTap: enabled ? () => onChanged(r) : null,
              child: Container(
                padding: d.insets(left: 12, top: 6, right: 12, bottom: 6),
                decoration: BoxDecoration(
                  color: role == r ? AppColors.primary : Colors.transparent,
                  borderRadius: radius,
                ),
                child: Text(
                  r.label,
                  style: TextStyle(
                    color: role == r ? Colors.white : colors.textSecondary,
                    fontSize: d.font(12.5),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ── Quarry field ──────────────────────────────────────────────────────────────

class _QuarryField extends StatelessWidget {
  const _QuarryField({
    required this.count,
    required this.summary,
    required this.loading,
    required this.error,
    required this.enabled,
    required this.onTap,
  });

  final int count;

  /// The single quarry's name, when exactly one is selected.
  final String? summary;
  final bool loading;
  final bool error;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final radius = BorderRadius.circular(AppRadii.md);
    final label = loading
        ? 'Loading quarries…'
        : count == 0
        ? 'Select quarries'
        : count == 1
        ? (summary ?? 'One quarry')
        : '$count quarries selected';
    return Material(
      key: const ValueKey('user-form-quarry'),
      color: colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: error ? AppColors.error : colors.textSecondary),
      ),
      child: InkWell(
        borderRadius: radius,
        onTap: enabled && !loading ? onTap : null,
        child: Padding(
          padding: d.insets(left: 16, top: 14, right: 12, bottom: 14),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: count == 0
                        ? colors.textTertiary
                        : colors.textPrimary,
                    fontSize: d.font(14.5),
                  ),
                ),
              ),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: d.scale(22),
                color: colors.textPrimary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoBox extends StatelessWidget {
  const _InfoBox({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Container(
      width: double.infinity,
      padding: d.insets(left: 16, top: 14, right: 16, bottom: 14),
      decoration: BoxDecoration(
        color: context.colors.card,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.cardOutline),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: context.colors.textSecondary,
          fontSize: d.font(14),
        ),
      ),
    );
  }
}
