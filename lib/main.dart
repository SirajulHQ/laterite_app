import 'package:flutter/material.dart';

import 'core/apptheme/apptheme.dart';
import 'core/constants/app_constants.dart';
import 'core/utils/dimensions.dart';
import 'features/loading/controllers/local_store.dart';
import 'features/loading/controllers/quarry_repository.dart';
import 'features/loading/controllers/repository_provider.dart';
import 'features/main_navigation/view/main_navigation_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await LocalStore.create();
  final repository = QuarryRepository(store);
  await repository.init();
  runApp(LateriteApp(repository: repository));
}

class LateriteApp extends StatelessWidget {
  const LateriteApp({super.key, required this.repository});

  final QuarryRepository repository;

  @override
  Widget build(BuildContext context) {
    return RepositoryScope(
      repository: repository,
      child: MaterialApp(
        title: AppInfo.appName,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: ThemeMode.system,
        builder: (context, child) {
          // Initialise responsive tokens once MediaQuery is available, and
          // keep them fresh on rotation / window resize.
          Dimensions.init(context);
          return child ?? const SizedBox.shrink();
        },
        home: const MainNavigationPage(),
      ),
    );
  }
}
