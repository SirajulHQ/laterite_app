import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/model/auth_session.dart';
import '../controller/admin_api.dart';
import '../model/admin_user.dart';
import '../utils/admin_validators.dart';
import 'credentials_dialog.dart';

/// Bottom sheet of actions for one user: change role, reset password,
/// activate/deactivate — each behind its own confirmation. Pops itself
/// (with no particular result value) after a successful action so the
/// caller (`QuarryDetailPage`) knows to refetch the user list.
///
/// [isSelf] hides "change role" and "deactivate" — an admin cannot touch
/// either on their own account, and the server refuses both too
/// (`change-user-role`/`set-user-active`, docs/backend.md §9) in case this
/// row is ever reached for the signed-in admin's own account anyway (in
/// practice `list-users` never returns one — admin profiles have no
/// quarry — so this is defence in depth, not a path expected to trigger).
class UserActionsSheet extends StatefulWidget {
  const UserActionsSheet({super.key, required this.user, required this.isSelf});

  final AdminUser user;
  final bool isSelf;

  @override
  State<UserActionsSheet> createState() => _UserActionsSheetState();
}

class _UserActionsSheetState extends State<UserActionsSheet> {
  // Lazy on purpose — only ever touched from a button tap, inside its own
  // try/catch; see QuarryFormPage's identical field for the full reason.
  late final AdminApi _api = AdminApi(Supabase.instance.client);
  bool _busy = false;

  Future<void> _changeRole() async {
    final user = widget.user;
    final makingSuperuser = user.role != AppRole.superuser;
    final newRole = makingSuperuser ? 'superuser' : 'user';
    final confirmed = await confirmDialog(
      context,
      title: 'Change role?',
      message:
          'Make "${user.name}" a ${makingSuperuser ? 'superuser' : 'read-only user'}? '
          'They will be signed out on every device and need to sign in '
          'again for the new role to take effect.',
      confirmLabel: 'Change role',
      destructive: false,
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    try {
      await _api.changeUserRole(userId: user.id, role: newRole);
      if (!mounted) return;
      ToastificationHelper.showSuccess(context, 'Role updated');
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<void> _resetPassword() async {
    final newPassword = await _promptNewPassword();
    if (newPassword == null || !mounted) return;

    setState(() => _busy = true);
    try {
      final result = await _api.resetUserPassword(
        userId: widget.user.id,
        password: newPassword,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      await showCredentialsDialog(
        context,
        title: 'Password reset',
        phone: result.phone,
        tempPassword: result.tempPassword,
        extraWarning:
            'This signs "${widget.user.name}" out on every device — they '
            'must use this new password to sign in again.',
      );
      if (!mounted) return;
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<String?> _promptNewPassword() async {
    final controller = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        builder: (dialogContext) {
          // StatefulBuilder gives us setState inside the dialog without a
          // dedicated widget class — just the obscure toggle.
          bool obscure = true;
          return StatefulBuilder(
            builder: (dialogContext, setDialogState) => AlertDialog(
              title: const Text('Reset password'),
              // SingleChildScrollView keeps the content reachable when the
              // keyboard is up (checklist can otherwise be pushed off screen).
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'This signs "${widget.user.name}" out on every device. '
                      'They will need the new password to sign in again.',
                      style: TextStyle(
                        color: dialogContext.colors.textSecondary,
                      ),
                    ),
                    SizedBox(height: (Dimensions.height10 * 1.2)),
                    PasswordChecklist(controller: controller),
                    SizedBox(height: (Dimensions.height10 * 1.2)),
                    TextField(
                      controller: controller,
                      autofocus: true,
                      obscureText: obscure,
                      decoration: InputDecoration(
                        labelText: 'New temporary password',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          icon: Icon(
                            obscure
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          onPressed: () =>
                              setDialogState(() => obscure = !obscure),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () {
                    final error = validateNewPassword(controller.text);
                    if (error != null) {
                      ToastificationHelper.showWarning(dialogContext, error);
                      return;
                    }
                    Navigator.pop(dialogContext, controller.text);
                  },
                  child: const Text('Reset'),
                ),
              ],
            ),
          );
        },
      );
    } finally {
      controller.dispose();
    }
  }

  Future<void> _toggleActive() async {
    final user = widget.user;
    final makeActive = !user.isActive;
    final confirmed = await confirmDialog(
      context,
      title: makeActive ? 'Reactivate user?' : 'Deactivate user?',
      message: makeActive
          ? '"${user.name}" will be able to sign in again.'
          : 'This locks "${user.name}" out immediately, on every device.',
      confirmLabel: makeActive ? 'Reactivate' : 'Deactivate',
      destructive: !makeActive,
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    try {
      final result = await _api.setUserActive(
        userId: user.id,
        isActive: makeActive,
      );
      if (!mounted) return;
      if (result.warning != null) {
        ToastificationHelper.showWarning(context, result.warning!);
      } else {
        ToastificationHelper.showSuccess(
          context,
          makeActive ? 'User reactivated' : 'User deactivated',
        );
      }
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    final colors = context.colors;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                InitialsAvatar(name: user.name),
                SizedBox(width: (Dimensions.width10 * 1.2)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user.name.isEmpty ? user.phone : user.name,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                      Text(
                        user.phone,
                        style: TextStyle(color: colors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            if (_busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              if (!widget.isSelf)
                ListTile(
                  leading: const Icon(Icons.swap_horiz),
                  title: Text(
                    user.role == AppRole.superuser
                        ? 'Make read-only user'
                        : 'Make superuser',
                  ),
                  onTap: _changeRole,
                ),
              ListTile(
                leading: const Icon(Icons.password_outlined),
                title: const Text('Reset password'),
                onTap: _resetPassword,
              ),
              if (!widget.isSelf)
                ListTile(
                  leading: Icon(
                    user.isActive
                        ? Icons.block_outlined
                        : Icons.check_circle_outline,
                    color: user.isActive ? AppColors.warn : AppColors.ok,
                  ),
                  title: Text(user.isActive ? 'Deactivate' : 'Reactivate'),
                  onTap: _toggleActive,
                ),
            ],
          ],
        ),
      ),
    );
  }
}
