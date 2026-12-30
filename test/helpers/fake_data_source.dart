import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:quarry_manager/core/apptheme/apptheme.dart';
import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/utils/dimensions.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/features/auth/controller/auth_controller.dart';
import 'package:quarry_manager/features/auth/controller/auth_scope.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/loading/controller/repository_scope.dart';

/// Builds a [QuarryRepository] backed by [LocalDataSource] with in-memory prefs.
Future<QuarryRepository> buildTestRepository({
  bool canWrite = false,
  bool resetPrefs = true,
  Map<String, Object> seedPrefs = const {},
}) async {
  if (resetPrefs) {
    SharedPreferences.setMockInitialValues(seedPrefs);
  }
  final store = await LocalStore.create();
  final repository = QuarryRepository(
    LocalDataSource(store),
    canWrite: canWrite,
  );
  await repository.init();
  return repository;
}

/// Wraps [child] with [AuthScope], [RepositoryScope], theme, and [Dimensions].
Widget wrapWithScopes({
  required QuarryRepository repository,
  required AppRole role,
  required Widget child,
}) {
  final session = AuthSession(
    userId: 'test-user-id',
    name: 'Test User',
    phone: '9000000000',
    role: role,
    quarryId: 'test-quarry-id',
    quarryName: 'Test Quarry',
  );
  return AuthScope(
    controller: AuthController.forTesting(session),
    child: RepositoryScope(
      repository: repository,
      child: MaterialApp(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        builder: (context, widget) {
          Dimensions.init(context);
          return widget ?? const SizedBox.shrink();
        },
        home: child,
      ),
    ),
  );
}
