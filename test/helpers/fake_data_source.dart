import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:laterite_app/core/apptheme/apptheme.dart';
import 'package:laterite_app/core/data/local_data_source.dart';
import 'package:laterite_app/core/utils/dimensions.dart';
import 'package:laterite_app/core/data/local_store.dart';
import 'package:laterite_app/features/auth/controller/auth_controller.dart';
import 'package:laterite_app/features/auth/controller/auth_scope.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/loading/controller/repository_provider.dart';

/// Builds a real [QuarryRepository] backed by [LocalDataSource], with
/// `shared_preferences` mocked to an in-memory map — no device plugin, no
/// network, safe to construct fresh in every test.
///
/// This stands in for a hand-rolled fake: [LocalDataSource] already
/// implements the full [QuarryDataSource] contract against a real backing
/// store, so reusing it here exercises the same read/write/soft-delete code
/// path production local installs use, rather than a second, drifting
/// implementation of the same interface.
///
/// [resetPrefs] defaults to true (a fresh, empty mock store), but a test
/// that needs to seed data first — build a `canWrite: true` repository,
/// save some rows, then build the actual repository-under-test as
/// `canWrite: false` against the same data — should pass `resetPrefs: false`
/// on that second call, or the seeded rows would be wiped by a second
/// `setMockInitialValues` call before this one ever reads them back.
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

/// Wraps [child] with the same ancestor scopes every real page depends on:
/// an [AuthScope] seeded with [role] (via [AuthController.forTesting], so no
/// Supabase client or network call is involved) and a [RepositoryScope]
/// wrapping [repository] — both placed above [MaterialApp], exactly like the
/// production tree in `lib/main.dart`, since a route pushed with
/// `Navigator.push` only sees ancestors of the `Navigator`, not ancestors of
/// the specific route that pushed it.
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
      // `theme`/`darkTheme` matter here, not just cosmetics — every page
      // reads its colors via `context.colors`, which looks up the
      // `AppThemeColors` `ThemeExtension` registered on these, and throws a
      // null-check failure building the real `ThemeData()` default would
      // use instead. `builder` mirrors `lib/main.dart`'s own, the only
      // place `Dimensions.init` is called — every page's
      // `Dimensions.height10`/`width10`/etc. getters read static fields
      // that stay uninitialized without it.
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
