import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/utils/dimensions.dart';
import '../../admin/view/admin_shell_page.dart';
import '../../auth/controller/auth_scope.dart';
import '../../auth/model/auth_session.dart';
import '../../auth/view/login_page.dart';
import '../../main_navigation/view/main_navigation_page.dart';

/// Launch splash screen. Always shown first, then routes based on the
/// restored auth session (login when signed out, dashboard/admin when in).
class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage>
    with SingleTickerProviderStateMixin {
  static const Duration _hold = Duration(milliseconds: 1600);

  late final AnimationController _controller;
  late final Animation<double> _fade;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: _hold);
    _fade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0, 0.45, curve: Curves.easeOut),
    );
    _scale = Tween<double>(begin: 0.9, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0, 0.45, curve: Curves.easeOutBack),
      ),
    );
    _controller.forward();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    // Keep the splash visible briefly so the branding registers.
    await Future<void>.delayed(_hold);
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
    final dimensions = context.dimensions;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: AppColors.primary,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: AppColors.primary,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: AppColors.primary,
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Align(
                alignment: const Alignment(0, 0.06),
                child: FadeTransition(
                  opacity: _fade,
                  child: ScaleTransition(
                    scale: _scale,
                    child: const _BrandMark(),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: EdgeInsets.only(bottom: dimensions.height(28)),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      AnimatedBuilder(
                        animation: _controller,
                        builder: (context, _) {
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(AppRadii.full),
                            child: SizedBox(
                              width: dimensions.width(170),
                              height: dimensions.height(5),
                              child: LinearProgressIndicator(
                                value: _controller.value,
                                backgroundColor: Colors.white.withValues(
                                  alpha: 0.16,
                                ),
                                valueColor: const AlwaysStoppedAnimation<Color>(
                                  AppColors.accent,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      SizedBox(height: dimensions.height(15)),
                      Text(
                        'Syncing weighbridge & challans…',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                          fontSize: dimensions.font(13),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The launch mark: the amber quarry tile and the app's name. Built in code
/// rather than from an image so it never names one particular business.
class _BrandMark extends StatelessWidget {
  const _BrandMark();

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          key: const ValueKey('splash-brand-mark'),
          width: dimensions.scale(96),
          height: dimensions.scale(96),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(dimensions.scale(22)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: dimensions.scale(24),
                offset: Offset(0, dimensions.height(8)),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(dimensions.scale(22)),
            child: Image.asset(
              'assets/icons/quarry_manager_app_icon.jpeg',
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Icon(
                Icons.terrain_rounded,
                size: dimensions.scale(40),
                color: AppColors.onAccent,
              ),
            ),
          ),
        ),
        SizedBox(height: dimensions.height(18)),
        Text(
          AppInfo.appName,
          style: TextStyle(
            color: Colors.white,
            fontSize: dimensions.font(24),
            fontWeight: FontWeight.w700,
          ),
        ),
        SizedBox(height: dimensions.height(4)),
        Text(
          'Loads, sales and payments',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.72),
            fontSize: dimensions.font(14),
          ),
        ),
      ],
    );
  }
}
