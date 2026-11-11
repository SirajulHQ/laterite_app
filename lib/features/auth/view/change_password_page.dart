import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../admin/utils/admin_validators.dart';
import '../controller/auth_controller.dart';
import '../controller/auth_scope.dart';
import '../utils/password_validator.dart';

/// Lets the signed-in user (any role — superuser, read-only, or admin)
/// change their own password. Reachable from `MorePage` (superuser/user) and
/// `AdminShellPage` (admin, who never sees `MorePage`) — this page depends
/// only on [AuthScope], never on `RepositoryScope`, so it works the same way
/// from either place.
///
/// Stays on this page and stays signed in after a successful change —
/// `AuthController.changePassword` never touches the session it holds.
class ChangePasswordPage extends StatefulWidget {
  const ChangePasswordPage({super.key});

  @override
  State<ChangePasswordPage> createState() => _ChangePasswordPageState();
}

class _ChangePasswordPageState extends State<ChangePasswordPage> {
  final _formKey = GlobalKey<FormState>();
  final _currentController = TextEditingController();
  final _newController = TextEditingController();
  final _confirmController = TextEditingController();

  bool _obscureCurrent = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  bool _submitting = false;

  @override
  void dispose() {
    _currentController.dispose();
    _newController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) return;

    final error = passwordChangeError(
      currentPassword: _currentController.text,
      newPassword: _newController.text,
      confirmPassword: _confirmController.text,
    );
    if (error != null) {
      ToastificationHelper.showWarning(context, error);
      return;
    }

    setState(() => _submitting = true);
    try {
      await AuthScope.read(context).changePassword(
        currentPassword: _currentController.text,
        newPassword: _newController.text,
      );
      if (!mounted) return;
      setState(() => _submitting = false);
      _currentController.clear();
      _newController.clear();
      _confirmController.clear();
      ToastificationHelper.showSuccess(context, 'Password updated.');
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ToastificationHelper.showError(
        context,
        error is AuthFailure
            ? error.message
            : 'Something went wrong. Please try again.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        appBar: AppBar(title: const Text('Change Password')),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
            children: [
              Text(
                'Choose a new password',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: (Dimensions.font16 * 0.9375),
                  color: context.colors.textPrimary,
                ),
              ),
              SizedBox(height: (Dimensions.height10 * 0.4)),
              Text(
                'Must be at least 8 characters with a letter, digit, and '
                'symbol — different from your current password.',
                style: TextStyle(
                  color: context.colors.textSecondary,
                  fontSize: (Dimensions.font16 * 0.8125),
                ),
              ),
              SizedBox(height: (Dimensions.height10 * 1.6)),
              _passwordField(
                controller: _currentController,
                label: 'Current password',
                obscure: _obscureCurrent,
                onToggle: () =>
                    setState(() => _obscureCurrent = !_obscureCurrent),
                autofillHint: AutofillHints.password,
                validator: (v) => (v == null || v.isEmpty)
                    ? 'Enter your current password'
                    : null,
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              _passwordField(
                controller: _newController,
                label: 'New password',
                obscure: _obscureNew,
                onToggle: () => setState(() => _obscureNew = !_obscureNew),
                autofillHint: AutofillHints.newPassword,
                // Full strength check — same rule as the admin-set temp
                // password, centralised in validateNewPassword.
                validator: validateNewPassword,
              ),
              SizedBox(height: (Dimensions.height10 * 0.6)),
              PasswordChecklist(controller: _newController),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              _passwordField(
                controller: _confirmController,
                label: 'Confirm new password',
                obscure: _obscureConfirm,
                onToggle: () =>
                    setState(() => _obscureConfirm = !_obscureConfirm),
                autofillHint: AutofillHints.newPassword,
                onSubmitted: (_) => _submit(),
                validator: (v) => (v != _newController.text)
                    ? 'Passwords do not match'
                    : null,
              ),
              SizedBox(height: (Dimensions.height10 * 2.4)),
              ElevatedButton(
                onPressed: _submitting ? null : _submit,
                child: _submitting
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            Colors.white,
                          ),
                        ),
                      )
                    : const Text('Update Password'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _passwordField({
    required TextEditingController controller,
    required String label,
    required bool obscure,
    required VoidCallback onToggle,
    required String? Function(String?) validator,
    String? autofillHint,
    void Function(String)? onSubmitted,
  }) {
    return TextFormField(
      controller: controller,
      obscureText: obscure,
      enabled: !_submitting,
      textInputAction: onSubmitted != null
          ? TextInputAction.done
          : TextInputAction.next,
      autofillHints: autofillHint == null ? null : [autofillHint],
      validator: validator,
      onFieldSubmitted: onSubmitted,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: const Icon(Icons.lock_outline),
        suffixIcon: IconButton(
          icon: Icon(
            obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          ),
          onPressed: onToggle,
        ),
      ),
    );
  }
}
