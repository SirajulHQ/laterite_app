import 'package:flutter/material.dart';
import 'package:toastification/toastification.dart';

import 'core/apptheme/apptheme.dart';
import 'core/apptheme/theme_controller.dart';
import 'core/constants/app_constants.dart';
import 'core/data/local_data_source.dart';
import 'core/data/quarry_data_source.dart';
import 'core/data/remote_data_source.dart';
import 'core/network/api_client.dart';
import 'core/network/api_config.dart';
import 'core/utils/dimensions.dart';
import 'core/data/local_store.dart';
import 'features/loading/controller/quarry_controller.dart';
import 'features/loading/controller/repository_provider.dart';
import 'features/splash/view/splash_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Select the data source from a single flag. Today the app runs on local
  // storage; when the backend is ready, flip `ApiConfig.useRemoteApi` to true
  // (see lib/core/network/api_config.dart) and nothing else needs to change.
  final QuarryDataSource dataSource;
  if (ApiConfig.useRemoteApi) {
    dataSource = RemoteDataSource(ApiClient());
  } else {
    final store = await LocalStore.create();
    dataSource = LocalDataSource(store);
  }

  final repository = QuarryRepository(dataSource);
  await repository.init();

  // Restore the saved theme preference (defaults to "follow system").
  await ThemeController.instance.load();

  runApp(LateriteApp(repository: repository));
}

class LateriteApp extends StatelessWidget {
  const LateriteApp({super.key, required this.repository});

  final QuarryRepository repository;

  @override
  Widget build(BuildContext context) {
    return RepositoryScope(
      repository: repository,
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
    );
  }
}
