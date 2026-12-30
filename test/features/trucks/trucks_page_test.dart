import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/trucks/model/truck.dart';
import 'package:quarry_manager/features/trucks/view/trucks_page.dart';

import '../../helpers/fake_data_source.dart';

void main() {
  group('TrucksPage with at least one truck', () {
    Future<void> seedOneTruck() async {
      final seeder = await buildTestRepository(canWrite: true);
      await seeder.saveTruck(
        Truck(
          id: 't1',
          number: 'KL-01-AB-1234',
          createdAt: DateTime(2025, 1, 1),
        ),
      );
    }

    testWidgets('read-only session hides the add-truck FAB', (tester) async {
      await seedOneTruck();
      final repo = await buildTestRepository(
        canWrite: false,
        resetPrefs: false,
      );

      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.user,
          child: const TrucksPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.text('KL-01-AB-1234'), findsOneWidget);
    });

    testWidgets('superuser session shows the add-truck FAB', (tester) async {
      await seedOneTruck();
      final repo = await buildTestRepository(canWrite: true, resetPrefs: false);

      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.superuser,
          child: const TrucksPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FloatingActionButton), findsOneWidget);
    });
  });

  group('TrucksPage with no trucks', () {
    testWidgets('read-only session shows "No trucks yet" with no add action', (
      tester,
    ) async {
      final repo = await buildTestRepository(canWrite: false);

      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.user,
          child: const TrucksPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No trucks yet'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Add Truck'), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
    });

    testWidgets('superuser session shows the "Add Truck" empty-state action', (
      tester,
    ) async {
      final repo = await buildTestRepository(canWrite: true);

      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.superuser,
          child: const TrucksPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ElevatedButton, 'Add Truck'), findsOneWidget);
    });
  });
}
