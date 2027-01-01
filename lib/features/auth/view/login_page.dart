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
    if (session == null) return;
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
    final dimensions = context.dimensions;
    final colors = context.colors;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: IntrinsicHeight(
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _hero(dimensions, colors),
                        SizedBox(height: dimensions.height(39)),
                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: dimensions.width(17),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                AppInfo.appName,
                                style: TextStyle(
                                  color: colors.textSecondary,
                                  fontSize: dimensions.font(13),
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              SizedBox(height: dimensions.height(7)),
                              Text(
                                'Welcome back',
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontSize: dimensions.font(24),
                                  height: 1.12,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.25,
                                ),
                              ),
                              SizedBox(height: dimensions.height(5)),
                              Text(
                                'Sign in to your quarry account',
                                style: TextStyle(
                                  color: colors.textSecondary,
                                  fontSize: dimensions.font(15),
                                ),
                              ),
                              SizedBox(height: dimensions.height(27)),
                              _fieldLabel('Phone number', dimensions, colors),
                              SizedBox(height: dimensions.height(6)),
                              TextFormField(
                                controller: _phoneController,
                                keyboardType: TextInputType.phone,
                                inputFormatters: const [phoneInputFormatter],
                                textInputAction: TextInputAction.next,
                                enabled: !_submitting,
                                autofillHints: const [
                                  AutofillHints.telephoneNumber,
                                ],
                                validator: FormValidators.validatePhone,
                                style: TextStyle(fontSize: dimensions.font(16)),
                                decoration: _fieldDecoration(
                                  hintText: 'e.g. 98470 00000',
                                  dimensions: dimensions,
                                  colors: colors,
                                ),
                              ),
                              SizedBox(height: dimensions.height(17)),
                              _fieldLabel('Password', dimensions, colors),
                              SizedBox(height: dimensions.height(6)),
                              TextFormField(
                                controller: _passwordController,
                                obscureText: _obscurePassword,
                                textInputAction: TextInputAction.done,
                                enabled: !_submitting,
                                autofillHints: const [AutofillHints.password],
                                validator: _validatePassword,
                                onFieldSubmitted: (_) => _submit(),
                                style: TextStyle(fontSize: dimensions.font(16)),
                                decoration: _fieldDecoration(
                                  hintText: 'Enter your password',
                                  dimensions: dimensions,
                                  colors: colors,
                                  suffixIcon: IconButton(
                                    tooltip: _obscurePassword
                                        ? 'Show password'
                                        : 'Hide password',
                                    icon: Icon(
                                      _obscurePassword
                                          ? Icons.visibility_outlined
                                          : Icons.visibility_off_outlined,
                                      size: dimensions.scale(21),
                                    ),
                                    onPressed: _submitting
                                        ? null
                                        : () => setState(
                                            () => _obscurePassword =
                                                !_obscurePassword,
                                          ),
                                  ),
                                ),
                              ),
                              SizedBox(height: dimensions.height(24)),
                              SizedBox(
                                height: dimensions.touchHeight(50),
                                child: ElevatedButton(
                                  onPressed: _submitting ? null : _submit,
                                  child: _submitting
                                      ? SizedBox(
                                          width: dimensions.scale(22),
                                          height: dimensions.scale(22),
                                          child: CircularProgressIndicator(
                                            strokeWidth: dimensions.scale(2.4),
                                            valueColor:
                                                const AlwaysStoppedAnimation<
                                                  Color
                                                >(AppColors.onAccent),
                                          ),
                                        )
                                      : const Text('Sign In'),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Padding(
                          padding: dimensions.insets(
                            left: 17,
                            right: 17,
                            top: 28,
                            bottom: 22,
                          ),
                          child: TextButton(
                            onPressed: _submitting ? null : _contactAdmin,
                            style: TextButton.styleFrom(
                              minimumSize: Size(
                                double.infinity,
                                dimensions.touchHeight(48),
                              ),
                            ),
                            child: Text.rich(
                              TextSpan(
                                text: 'Forgot password? ',
                                style: TextStyle(
                                  color: colors.textSecondary,
                                  fontSize: dimensions.font(15),
                                  fontWeight: FontWeight.w400,
                                ),
                                children: [
                                  TextSpan(
                                    text: 'Contact admin',
                                    style: TextStyle(
                                      color: colors.textPrimary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  InputDecoration _fieldDecoration({
    required String hintText,
    required ResponsiveDimensions dimensions,
    required AppThemeColors colors,
    Widget? suffixIcon,
  }) {
    OutlineInputBorder border(Color color, [double width = 1]) {
      return OutlineInputBorder(
        borderRadius: BorderRadius.circular(dimensions.scale(12)),
        borderSide: BorderSide(color: color, width: width),
      );
    }

    return InputDecoration(
      hintText: hintText,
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
      suffixIcon: suffixIcon,
    );
  }

  Widget _hero(ResponsiveDimensions dimensions, AppThemeColors colors) {
    return SizedBox(
      height: dimensions.height(192),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Image.asset(
              'assets/images/login_quarry.png',
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                color: AppColors.primaryLight,
                alignment: Alignment.center,
                child: Icon(
                  Icons.landscape_rounded,
                  size: dimensions.scale(72),
                  color: Colors.white.withValues(alpha: 0.35),
                ),
              ),
            ),
          ),
          Positioned(
            left: dimensions.width(17),
            bottom: -dimensions.height(28),
            child: Container(
              width: dimensions.scale(52),
              height: dimensions.scale(52),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(dimensions.scale(12)),
                border: Border.all(
                  color: colors.card,
                  width: dimensions.scale(3),
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.16),
                    blurRadius: dimensions.scale(8),
                    offset: Offset(0, dimensions.height(3)),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(dimensions.scale(10)),
                child: Image.asset(
                  'assets/icons/quarry_manager_app_icon.jpeg',
                  fit: BoxFit.cover,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fieldLabel(
    String text,
    ResponsiveDimensions dimensions,
    AppThemeColors colors,
  ) {
    return Text(
      text,
      style: TextStyle(
        color: colors.textPrimary,
        fontSize: dimensions.font(13),
        fontWeight: FontWeight.w700,
      ),
    );
  }
}
