import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../admin/utils/admin_validators.dart';
import '../controller/auth_controller.dart';
import '../controller/auth_scope.dart';
import '../utils/password_validator.dart';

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
  void initState() {
    super.initState();
    // Live strength meter / match indicator / rules card.
    _newController.addListener(_onChanged);
    _confirmController.addListener(_onChanged);
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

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
    final dimensions = context.dimensions;
    final colors = context.colors;
    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        appBar: SlateAppBar(
          title: 'Change Password',
          toolbarHeight: dimensions.touchHeight(56),
          actions: [
            TextButton(
              onPressed: _submitting ? null : _submit,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.accent,
                disabledForegroundColor: AppColors.accent.withValues(
                  alpha: 0.5,
                ),
                textStyle: TextStyle(
                  fontSize: dimensions.font(15),
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('Save'),
            ),
          ],
        ),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: dimensions.insets(
              left: 16,
              top: 15,
              right: 16,
              bottom: 30,
            ),
            children: [
              _label('Current password'),
              _passwordField(
                controller: _currentController,
                obscure: _obscureCurrent,
                onToggle: () =>
                    setState(() => _obscureCurrent = !_obscureCurrent),
                autofillHint: AutofillHints.password,
                validator: (v) => (v == null || v.isEmpty)
                    ? 'Enter your current password'
                    : null,
              ),
              SizedBox(height: dimensions.height(15)),
              _label('New password'),
              _passwordField(
                controller: _newController,
                obscure: _obscureNew,
                onToggle: () => setState(() => _obscureNew = !_obscureNew),
                autofillHint: AutofillHints.newPassword,
                validator: validateNewPassword,
              ),
              SizedBox(height: dimensions.height(6)),
              _StrengthMeter(password: _newController.text),
              SizedBox(height: dimensions.height(15)),
              _label('Confirm new password'),
              _passwordField(
                controller: _confirmController,
                obscure: _obscureConfirm,
                onToggle: () =>
                    setState(() => _obscureConfirm = !_obscureConfirm),
                autofillHint: AutofillHints.newPassword,
                onSubmitted: (_) => _submit(),
                validator: (v) => (v != _newController.text)
                    ? 'Passwords do not match'
                    : null,
              ),
              _matchIndicator(),
              SizedBox(height: dimensions.height(20)),
              _RulesCard(password: _newController.text),
            ],
          ),
        ),
        bottomNavigationBar: _bottomBar(colors, dimensions),
      ),
    );
  }

  // ── Pieces ────────────────────────────────────────────────────────────

  Widget _bottomBar(AppThemeColors colors, ResponsiveDimensions dimensions) {
    return Container(
      decoration: BoxDecoration(
        color: colors.background,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: SafeArea(
        minimum: dimensions.insets(left: 16, top: 8, right: 16, bottom: 12),
        child: SizedBox(
          height: dimensions.touchHeight(52),
          child: ElevatedButton(
            onPressed: _submitting ? null : _submit,
            child: _submitting
                ? SizedBox(
                    width: dimensions.scale(22),
                    height: dimensions.scale(22),
                    child: CircularProgressIndicator(
                      strokeWidth: dimensions.scale(2.4),
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        AppColors.onAccent,
                      ),
                    ),
                  )
                : const Text('Save Password'),
          ),
        ),
      ),
    );
  }

  Widget _label(String text) {
    final dimensions = context.dimensions;
    return Padding(
      padding: EdgeInsets.only(bottom: dimensions.height(5)),
      child: Text(
        text,
        style: TextStyle(
          fontSize: dimensions.font(13.6),
          fontWeight: FontWeight.w600,
          color: context.colors.textPrimary,
        ),
      ),
    );
  }

  Widget _matchIndicator() {
    final dimensions = context.dimensions;
    final confirm = _confirmController.text;
    if (confirm.isEmpty) return const SizedBox.shrink();
    final matches = confirm == _newController.text;
    final color = matches ? AppColors.success : AppColors.error;
    return Padding(
      padding: EdgeInsets.only(top: dimensions.height(5)),
      child: Row(
        children: [
          Icon(
            matches ? Icons.check_circle : Icons.error_outline,
            size: dimensions.scale(15.2),
            color: color,
          ),
          SizedBox(width: dimensions.width(5)),
          Text(
            matches ? 'Passwords match' : 'Passwords do not match',
            style: TextStyle(
              fontSize: dimensions.font(12.8),
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _passwordField({
    required TextEditingController controller,
    required bool obscure,
    required VoidCallback onToggle,
    required String? Function(String?) validator,
    String? autofillHint,
    void Function(String)? onSubmitted,
  }) {
    final dimensions = context.dimensions;
    final colors = context.colors;

    OutlineInputBorder border(Color color, [double width = 1]) {
      return OutlineInputBorder(
        borderRadius: BorderRadius.circular(dimensions.scale(12)),
        borderSide: BorderSide(color: color, width: width),
      );
    }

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
        fillColor: colors.card,
        contentPadding: EdgeInsets.symmetric(
          horizontal: dimensions.width(16),
          vertical: dimensions.height(14),
        ),
        border: border(colors.textTertiary),
        enabledBorder: border(colors.textTertiary),
        focusedBorder: border(AppColors.primary, 1.5),
        errorBorder: border(AppColors.error),
        focusedErrorBorder: border(AppColors.error, 1.5),
        suffixIcon: IconButton(
          tooltip: obscure ? 'Show password' : 'Hide password',
          icon: Icon(
            obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
            size: dimensions.scale(21),
          ),
          onPressed: onToggle,
        ),
      ),
    );
  }
}

/// Four-segment password strength meter with a label.
class _StrengthMeter extends StatelessWidget {
  const _StrengthMeter({required this.password});

  final String password;

  int get _level {
    final v = password;
    if (v.isEmpty) return 0;
    int score = 0;
    if (v.length >= kMinPasswordLength) score++;
    if (RegExp(r'[a-z]').hasMatch(v) && RegExp(r'[A-Z]').hasMatch(v)) {
      score++;
    } else if (RegExp(r'[a-zA-Z]').hasMatch(v)) {
      // a single-case letter still contributes once length is also long
      if (v.length >= 12) score++;
    }
    if (RegExp(r'[0-9]').hasMatch(v)) score++;
    if (RegExp(r'[^a-zA-Z0-9 ]').hasMatch(v)) score++;
    return score.clamp(0, 4);
  }

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final level = _level;
    final color = _colorFor(level, colors);
    const labels = ['', 'Weak', 'Fair', 'Good', 'Strong'];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: List.generate(4, (i) {
            final filled = i < level;
            return Expanded(
              child: Container(
                height: dimensions.height(6),
                margin: EdgeInsets.only(right: i < 3 ? dimensions.width(6) : 0),
                decoration: BoxDecoration(
                  color: filled ? color : colors.surfaceLight,
                  borderRadius: BorderRadius.circular(AppRadii.full),
                ),
              ),
            );
          }),
        ),
        SizedBox(height: dimensions.height(4)),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Password strength',
              style: TextStyle(
                fontSize: dimensions.font(12.48),
                color: colors.textSecondary,
              ),
            ),
            Text(
              labels[level],
              style: TextStyle(
                fontSize: dimensions.font(12.48),
                fontWeight: FontWeight.w700,
                color: level == 0 ? colors.textTertiary : color,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Color _colorFor(int level, AppThemeColors colors) {
    switch (level) {
      case 1:
        return AppColors.error;
      case 2:
        return AppColors.accent;
      case 3:
        return const Color(0xFF2E7D32);
      case 4:
        return AppColors.success;
      default:
        return colors.border;
    }
  }
}

/// Live "Password rules" card. Each rule mirrors the real [validateNewPassword]
/// checks so the card can never disagree with what submit enforces.
class _RulesCard extends StatelessWidget {
  const _RulesCard({required this.password});

  final String password;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final v = password;
    return Container(
      padding: EdgeInsets.all(dimensions.width(16)),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Password rules',
            style: TextStyle(
              fontSize: dimensions.font(15.2),
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          SizedBox(height: dimensions.height(8)),
          _rule(
            context,
            v.length >= kMinPasswordLength,
            'At least 8 characters',
          ),
          _rule(
            context,
            RegExp(r'[a-zA-Z]').hasMatch(v),
            'Includes a letter (a–z, A–Z)',
          ),
          _rule(
            context,
            RegExp(r'[0-9]').hasMatch(v),
            'Includes at least one number (0–9)',
          ),
          _rule(
            context,
            RegExp(r'[^a-zA-Z0-9 ]').hasMatch(v),
            'Includes a special character (@, #, \$, !)',
          ),
        ],
      ),
    );
  }

  Widget _rule(BuildContext context, bool met, String label) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: dimensions.height(3.5)),
      child: Row(
        children: [
          Icon(
            met ? Icons.check_circle : Icons.circle_outlined,
            size: dimensions.scale(16.8),
            color: met ? AppColors.success : colors.textTertiary,
          ),
          SizedBox(width: dimensions.width(9)),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: dimensions.font(13.6),
                color: met ? colors.textPrimary : colors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
