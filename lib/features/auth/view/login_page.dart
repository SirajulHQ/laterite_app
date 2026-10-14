import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../main_navigation/view/main_navigation_page.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _obscurePassword = true;
  bool _submitting = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();

    // Input validation is intentionally disabled during the development phase,
    // so any (or no) credentials sign in. Re-enable validators on the fields
    // below and gate on `_formKey.currentState!.validate()` once auth is live.
    setState(() => _submitting = true);

    // Simulate the latency of a sign-in request. Replace this block with the
    // real auth API call once the backend is ready.
    await Future<void>.delayed(const Duration(milliseconds: 600));

    if (!mounted) return;
    ToastificationHelper.showSuccess(context, 'Welcome back!');
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const MainNavigationPage()),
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
                      'Enter your credentials to continue',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: (Dimensions.font16 * 0.85),
                      ),
                    ),
                    SizedBox(height: (Dimensions.height20 * 1.1)),
                    TextFormField(
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.email],
                      decoration: const InputDecoration(
                        labelText: 'Email',
                        hintText: 'you@example.com',
                        prefixIcon: Icon(Icons.email_outlined),
                      ),
                    ),
                    SizedBox(height: (Dimensions.height15)),
                    TextFormField(
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.password],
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
                        onPressed: _submitting
                            ? null
                            : () => ToastificationHelper.showInfo(
                                context,
                                'Please contact your administrator to reset your password.',
                              ),
                        child: const Text('Forgot password?'),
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
