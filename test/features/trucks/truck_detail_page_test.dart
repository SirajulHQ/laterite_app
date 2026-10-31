import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/trucks/model/truck.dart';
import 'package:laterite_app/features/trucks/view/truck_detail_page.dart';

import '../../helpers/fake_data_source.dart';

void main() {
  Future<void> seedOneTruck() async {
    final seeder = await buildTestRepository(canWrite: true);
    await seeder.saveTruck(
      Truck(id: 't1', number: 'KL-01-AB-1234', createdAt: DateTime(2025, 1, 1)),
    );
  }

  testWidgets('read-only session hides the edit and delete icons', (
    tester,
  ) async {
    await seedOneTruck();
    final repo = await buildTestRepository(canWrite: false, resetPrefs: false);

    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.user,
        child: const TruckDetailPage(truckId: 't1'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
  });

  testWidgets('superuser session shows the edit and delete icons', (
    tester,
  ) async {
    await seedOneTruck();
    final repo = await buildTestRepository(canWrite: true, resetPrefs: false);

    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.superuser,
        child: const TruckDetailPage(truckId: 't1'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
  });
}
