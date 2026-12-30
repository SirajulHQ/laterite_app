import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:toastification/toastification.dart';

import 'core/apptheme/apptheme.dart';
import 'core/apptheme/theme_controller.dart';
import 'core/constants/app_constants.dart';
import 'core/data/local_data_source.dart';
import 'core/data/local_store.dart';
import 'core/data/secure_session_storage.dart';
import 'core/data/supabase_data_source.dart';
import 'core/network/supabase_config.dart';
import 'core/utils/dimensions.dart';
import 'features/auth/controller/auth_controller.dart';
import 'features/auth/controller/auth_scope.dart';
import 'features/auth/controller/repository_gate.dart';
import 'features/auth/model/auth_session.dart';
import 'features/splash/view/splash_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (!SupabaseConfig.isConfigured) {
    runApp(const _ConfigurationErrorApp());
    return;
  }

  await Supabase.initialize(
    url: SupabaseConfig.url,
    publishableKey: SupabaseConfig.publishableKey,
    authOptions: FlutterAuthClientOptions(localStorage: SecureSessionStorage()),
  );

  final authController = AuthController(Supabase.instance.client);
  await authController.restoreSession();

  LocalDataSource? sharedLocalDataSource;
  if (SupabaseConfig.useLocalDataSource) {
    sharedLocalDataSource = LocalDataSource(await LocalStore.create());
  }

  await ThemeController.instance.load();

  runApp(
    QuarryManagerApp(
      authController: authController,
      dataSourceBuilder: (session) {
        if (SupabaseConfig.useLocalDataSource) return sharedLocalDataSource!;
        return SupabaseDataSource(Supabase.instance.client, session.quarryId!);
      },
    ),
  );
}

class QuarryManagerApp extends StatelessWidget {
  const QuarryManagerApp({
    super.key,
    required this.authController,
    required this.dataSourceBuilder,
  });

  final AuthController authController;
  final DataSourceBuilder dataSourceBuilder;

  @override
  Widget build(BuildContext context) {
    return AuthScope(
      controller: authController,
      child: RepositoryGate(
        authController: authController,
        dataSourceBuilder: dataSourceBuilder,
        child: ValueListenableBuilder<ThemeMode>(
          valueListenable: ThemeController.instance.mode,
          builder: (context, themeMode, _) {
            return ToastificationWrapper(
              child: MaterialApp(
                title: AppInfo.appName,
                debugShowCheckedModeBanner: false,
                theme: AppTheme.light,
                darkTheme: AppTheme.dark,
                themeMode: themeMode,
                builder: (context, child) {
                  Dimensions.init(context);
                  return child ?? const SizedBox.shrink();
                },
                home: const SplashPage(),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ConfigurationErrorApp extends StatelessWidget {
  const _ConfigurationErrorApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFF0D1117),
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: const [
                  Icon(
                    Icons.cloud_off_rounded,
                    color: Colors.white70,
                    size: 48,
                  ),
                  SizedBox(height: 16),
                  Text(
                    'Supabase is not configured',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 12),
                  Text(
                    'Pass --dart-define=SUPABASE_URL=... and\n'
                    '--dart-define=SUPABASE_PUBLISHABLE_KEY=... when running '
                    'or building the app.\n\n'
                    'For local/demo data only (auth is still real), also pass\n'
                    '--dart-define=DATA_SOURCE=local.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 14,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
