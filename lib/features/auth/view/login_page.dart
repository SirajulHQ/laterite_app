import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/form_validators.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../admin/view/admin_shell_page.dart';
import '../../main_navigation/view/main_navigation_page.dart';
import '../controller/auth_controller.dart';
import '../controller/auth_scope.dart';
import '../model/auth_session.dart';

/// Real sign-in: phone + password against Supabase Auth. There is
/// deliberately no sign-up link anywhere on this screen — accounts exist only
/// because an admin created one (docs/backend.md §2) — and "Forgot password"
/// points at the admin rather than a self-service reset, because the login
/// identifier maps to a synthetic email that receives no mail.
///
/// On success this navigates straight to `AdminShellPage` or
/// `MainNavigationPage` — it does not need to know anything about building a
/// `QuarryRepository`. `RepositoryGate`, above this page's `Navigator`,
/// already reacted to the same `AuthController.login()` call and has the
/// right `RepositoryScope` ready by the time `MainNavigationPage` mounts.
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _obscurePassword = true;
  bool _submitting = false;

  @override
  void dispose() {
    _phoneController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  String? _validatePassword(String? value) {
    // Deliberately not FormValidators.validatePassword: that enforces
    // strength rules appropriate for *choosing* a password, not for a login
    // field, where the only thing worth checking client-side is that
    // something was typed at all — the server decides if it's correct.
    if (value == null || value.isEmpty) return 'Password is required';
    return null;
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) return;

    setState(() => _submitting = true);

    try {
      await AuthScope.read(
        context,
      ).login(_phoneController.text, _passwordController.text);
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ToastificationHelper.showError(
        context,
        error is AuthFailure
            ? error.message
            : 'Something went wrong. Please try again.',
      );
      return;
    }

    if (!mounted) return;
    setState(() => _submitting = false);

    final session = AuthScope.read(context).session;
    if (session == null) return; // login() throws before leaving a null session

    final Widget destination = session.role == AppRole.admin
        ? const AdminShellPage()
        : const MainNavigationPage();

    Navigator.of(
      context,
    ).pushReplacement(MaterialPageRoute(builder: (_) => destination));
  }

  void _contactAdmin() {
    ToastificationHelper.showInfo(
      context,
      'Passwords are reset by your admin — there is no self-service reset. '
      'Contact them directly.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: (Dimensions.width10 * 2.4),
              vertical: (Dimensions.height20 * 1.2),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeader(colors),
                    SizedBox(height: (Dimensions.height30 * 1.1)),
                    Text(
                      'Sign in',
                      style: TextStyle(
                        fontSize: (Dimensions.font20 * 1.05),
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
                    ),
                    SizedBox(height: (Dimensions.height10 * 0.4)),
                    Text(
                      'Enter your phone number and password to continue',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: (Dimensions.font16 * 0.85),
                      ),
                    ),
                    SizedBox(height: (Dimensions.height20 * 1.1)),
                    TextFormField(
                      controller: _phoneController,
                      keyboardType: TextInputType.phone,
                      inputFormatters: const [phoneInputFormatter],
                      textInputAction: TextInputAction.next,
                      enabled: !_submitting,
                      autofillHints: const [AutofillHints.telephoneNumber],
                      validator: FormValidators.validatePhone,
                      decoration: const InputDecoration(
                        labelText: 'Phone number',
                        hintText: '98470 00000',
                        prefixIcon: Icon(Icons.phone_outlined),
                      ),
                    ),
                    SizedBox(height: (Dimensions.height15)),
                    TextFormField(
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      textInputAction: TextInputAction.done,
                      enabled: !_submitting,
                      autofillHints: const [AutofillHints.password],
                      validator: _validatePassword,
                      onFieldSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        labelText: 'Password',
                        hintText: '••••••••',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: _submitting ? null : _contactAdmin,
                        child: const Text(
                          'Forgot password? Contact your admin',
                        ),
                      ),
                    ),
                    SizedBox(height: (Dimensions.height10 * 0.6)),
                    SizedBox(
                      height: (Dimensions.height45 * 1.1),
                      child: ElevatedButton(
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
                            : const Text('Sign in'),
                      ),
                    ),
                    SizedBox(height: (Dimensions.height20 * 1.4)),
                    Text(
                      '${AppInfo.businessName} • ${AppInfo.businessAddress}',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: colors.textTertiary,
                        fontSize: (Dimensions.font16 * 0.72),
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

  Widget _buildHeader(AppThemeColors colors) {
    return Column(
      children: [
        Container(
          width: (Dimensions.radius30 * 2.2),
          height: (Dimensions.radius30 * 2.2),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.terrain_rounded,
            size: (Dimensions.radius30 * 1.2),
            color: AppColors.primary,
          ),
        ),
        SizedBox(height: (Dimensions.height15)),
        Text(
          AppInfo.businessName,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: (Dimensions.font20 * 1.1),
            fontWeight: FontWeight.w700,
            color: colors.textPrimary,
          ),
        ),
        SizedBox(height: (Dimensions.height10 * 0.3)),
        Text(
          AppInfo.businessTagline,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: colors.textSecondary,
            fontSize: (Dimensions.font16 * 0.82),
          ),
        ),
      ],
    );
  }
}
