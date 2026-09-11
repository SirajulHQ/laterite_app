// Smoke test: the app boots to the dashboard with a seeded repository.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:laterite_app/app_shell.dart';
import 'package:laterite_app/core/apptheme/apptheme.dart';
import 'package:laterite_app/features/loading/controllers/local_store.dart';
import 'package:laterite_app/features/loading/controllers/quarry_repository.dart';
import 'package:laterite_app/features/loading/controllers/repository_provider.dart';

void main() {
  testWidgets('App boots to dashboard', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.create();
    final repo = QuarryRepository(store);
    await repo.init();

    await tester.pumpWidget(
      RepositoryScope(
        repository: repo,
        child: MaterialApp(theme: AppTheme.light, home: const AppShell()),
      ),
    );
    await tester.pumpAndSettle();

    // Dashboard shows the KPI labels and a New Load action.
    expect(find.text("Today's Trucks"), findsOneWidget);
    expect(find.text('New Load'), findsWidgets);
  });
}
