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

  // Supabase holds the only identity source the app has — there is no
  // separate offline login. `DATA_SOURCE=local` only changes which
  // `QuarryDataSource` a session's data comes from (see [_buildDataSource]);
  // signing in is always real. So the two Supabase values are required
  // unconditionally, and a project that is missing them must say so loudly
  // rather than quietly run with no backend at all.
  if (!SupabaseConfig.isConfigured) {
    runApp(const _ConfigurationErrorApp());
    return;
  }

  await Supabase.initialize(
    url: SupabaseConfig.url,
    publishableKey: SupabaseConfig.publishableKey,
    // The session (and PKCE verifiers) go to the platform keychain/keystore,
    // never to shared_preferences — see SecureSessionStorage's doc comment.
    authOptions: FlutterAuthClientOptions(localStorage: SecureSessionStorage()),
  );

  final authController = AuthController(Supabase.instance.client);
  // Re-verifies any session Supabase just restored against the user's own
  // `profiles` row (role, quarry, is_active) before trusting it for anything
  // — see AuthController.restoreSession.
  await authController.restoreSession();

  // One shared LocalDataSource instance for the whole run when
  // `DATA_SOURCE=local` is passed. It is a thin, stateless wrapper over
  // shared_preferences with no per-user data of its own (unlike
  // QuarryRepository), so reusing it across sign-ins is safe — nothing about
  // it is session-scoped.
  LocalDataSource? sharedLocalDataSource;
  if (SupabaseConfig.useLocalDataSource) {
    sharedLocalDataSource = LocalDataSource(await LocalStore.create());
  }

  // Restore the saved theme preference (defaults to "follow system"). This
  // is the one thing a session is allowed to leave in shared_preferences —
  // everything else about a session lives in secure storage or in memory.
  await ThemeController.instance.load();

  runApp(
    LateriteApp(
      authController: authController,
      dataSourceBuilder: (session) {
        if (SupabaseConfig.useLocalDataSource) return sharedLocalDataSource!;
        // An admin session never reaches here — AuthSession.quarryId is null
        // for one, and AdminShellPage never constructs AuthenticatedShell.
        return SupabaseDataSource(Supabase.instance.client, session.quarryId!);
      },
    ),
  );
}

class LateriteApp extends StatelessWidget {
  const LateriteApp({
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
      // Above MaterialApp/its Navigator on purpose — see RepositoryGate's
      // doc comment for why it cannot instead wrap one specific route.
      child: RepositoryGate(
        authController: authController,
        dataSourceBuilder: dataSourceBuilder,
        // Rebuild MaterialApp whenever the user changes the theme preference.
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
                  // Initialise responsive tokens once MediaQuery is available,
                  // and keep them fresh on rotation / window resize.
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

/// Shown instead of the app when `SUPABASE_URL` / `SUPABASE_PUBLISHABLE_KEY`
/// were not supplied. There is no backend to fall back to — local storage is
/// a data-layer choice for a signed-in session (`DATA_SOURCE=local`), not a
/// substitute for auth — so a misconfigured build fails here, loudly and
/// immediately, instead of limping along with no way to sign in.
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
