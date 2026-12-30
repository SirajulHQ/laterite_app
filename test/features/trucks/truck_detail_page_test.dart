import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/trucks/model/truck.dart';
import 'package:quarry_manager/features/trucks/view/truck_detail_page.dart';
import 'package:quarry_manager/features/trucks/view/truck_form_page.dart';

import '../../helpers/fake_data_source.dart';

/// Write controls on the truck detail: the pencil is the only one. Delete
/// moved to the bottom of Edit Truck.
void main() {
  final truck = Truck(
    id: 't1',
    number: 'KL-01-AB-1234',
    createdAt: DateTime(2025, 1, 1),
  );

  Future<void> seedOneTruck() async {
    final seeder = await buildTestRepository(canWrite: true);
    await seeder.saveTruck(truck);
  }

  testWidgets('read-only session hides the pencil', (tester) async {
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

  testWidgets('superuser session shows the pencil, which opens Edit Truck '
      'filled in; there is no delete icon on the detail', (tester) async {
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
    expect(find.byIcon(Icons.delete_outline), findsNothing);

    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();

    final form = tester.widget<TruckFormPage>(find.byType(TruckFormPage));
    expect(form.truck?.id, 't1');
    expect(find.text('Edit Truck'), findsOneWidget);
  });
}
