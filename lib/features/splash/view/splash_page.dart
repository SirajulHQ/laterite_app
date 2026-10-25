import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/utils/dimensions.dart';
import '../../admin/view/admin_shell_page.dart';
import '../../auth/controller/auth_scope.dart';
import '../../auth/model/auth_session.dart';
import '../../auth/view/login_page.dart';
import '../../main_navigation/view/main_navigation_page.dart';

/// Branded splash screen shown on launch. After a short cosmetic delay it
/// routes based on the session `main.dart` already restored and verified
/// (`AuthController.restoreSession`, awaited before `runApp`):
///   no session       -> LoginPage
///   AppRole.admin     -> AdminShellPage
///   superuser / user  -> MainNavigationPage (its QuarryRepository is
///                        already provided by RepositoryGate, above this
///                        page's Navigator — see that class's doc comment)
class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fade;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _fade = CurvedAnimation(parent: _controller, curve: Curves.easeOut);
    _scale = Tween<double>(
      begin: 0.85,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutBack));
    _controller.forward();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    // Keep the splash visible briefly so the branding registers.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;

    final session = AuthScope.read(context).session;

    final Widget destination;
    if (session == null) {
      destination = const LoginPage();
    } else if (session.role == AppRole.admin) {
      destination = const AdminShellPage();
    } else {
      destination = const MainNavigationPage();
    }

    Navigator.of(
      context,
    ).pushReplacement(MaterialPageRoute(builder: (_) => destination));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [AppColors.primary, AppColors.primaryLight],
          ),
        ),
        child: SafeArea(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Spacer(),
              FadeTransition(
                opacity: _fade,
                child: ScaleTransition(
                  scale: _scale,
                  child: Column(
                    children: [
                      Container(
                        width: (Dimensions.radius30 * 3.2),
                        height: (Dimensions.radius30 * 3.2),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.terrain_rounded,
                          size: (Dimensions.radius30 * 1.8),
                          color: Colors.white,
                        ),
                      ),
                      SizedBox(height: (Dimensions.height20 * 1.2)),
                      Text(
                        AppInfo.businessName,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: (Dimensions.font26 * 0.9),
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.3,
                        ),
                      ),
                      SizedBox(height: (Dimensions.height10 * 0.6)),
                      Text(
                        AppInfo.businessTagline,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
                          fontSize: (Dimensions.font16 * 0.85),
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              SizedBox(
                width: (Dimensions.radius15 * 1.6),
                height: (Dimensions.radius15 * 1.6),
                child: const CircularProgressIndicator(
                  strokeWidth: 2.4,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ),
              SizedBox(height: (Dimensions.height30)),
            ],
          ),
        ),
      ),
    );
  }
}
