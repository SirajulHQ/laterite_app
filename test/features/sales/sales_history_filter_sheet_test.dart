import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/customers/model/customer.dart';
import 'package:laterite_app/features/products/model/product.dart';
import 'package:laterite_app/features/sales/view/sales_history_page.dart';

import '../../helpers/fake_data_source.dart';

/// The Sales History filter sheet builds its customer and product dropdowns
/// from the repository. It once threw a _TypeError on a real device (a
/// dropdown item of type Object is not a subtype of the String? item the
/// dropdown expects) because the repository reached the sheet typed as
/// `dynamic`, which drops the type the dropdown builder needs. Nothing opened
/// the sheet in a test, so it went unnoticed.
void main() {
  Future<void> seed() async {
    final repo = await buildTestRepository(canWrite: true);
    await repo.saveCustomer(
      Customer(
        id: 'c1',
        name: 'Alpha Traders',
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    await repo.saveProduct(
      Product(
        id: 'p1',
        name: 'Laterite',
        unit: MeasurementUnit.truckLoad,
        defaultRate: 100,
        createdAt: DateTime(2026, 1, 1),
      ),
    );
  }

  for (final role in [AppRole.superuser, AppRole.user]) {
    testWidgets('the filter sheet opens with real customers and products '
        '(${role.name})', (tester) async {
      await seed();
      final repo = await buildTestRepository(
        canWrite: role == AppRole.superuser,
        resetPrefs: false,
      );
      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: role,
          child: const SalesHistoryPage(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.filter_list_outlined));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Filters'), findsOneWidget);
      expect(find.text('Any customer'), findsOneWidget);
      expect(find.text('Any product'), findsOneWidget);

      // The dropdowns really hold the data, not just the placeholder.
      await tester.tap(find.text('Any customer'));
      await tester.pumpAndSettle();
      expect(find.text('Alpha Traders'), findsWidgets);
    });
  }
}
