import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/customers/model/customer.dart';
import 'package:quarry_manager/features/payments/model/payment.dart';
import 'package:quarry_manager/features/payments/view/payments_page.dart';

import '../../helpers/fake_data_source.dart';

void main() {
  Future<void> seedOnePayment() async {
    final seeder = await buildTestRepository(canWrite: true);
    await seeder.saveCustomer(
      Customer(id: 'c1', name: 'Cust', createdAt: DateTime(2025, 1, 1)),
    );
    final load = await seeder.createLoad(
      customerId: 'c1',
      truckId: 't1',
      productId: 'p1',
      driverName: '',
      driverPhone: '',
      quantity: 1,
      unit: 'truckLoad',
      rate: 1000,
      totalAmount: 1000,
      paymentStatus: PaymentStatus.credit,
      paymentMethod: PaymentMethod.cash,
      paidAmount: 0,
      loadedAt: DateTime(2025, 1, 1),
    );
    await seeder.recordPayment(
      Payment(
        id: 'pay1',
        customerId: 'c1',
        loadId: load.id,
        amount: 500,
        method: PaymentMethod.cash,
        paidAt: DateTime(2025, 1, 2),
      ),
    );
  }

  testWidgets(
    'a read-only session removes the Dismissible wrapper — swipe is disabled',
    (tester) async {
      await seedOnePayment();
      final repo = await buildTestRepository(
        canWrite: false,
        resetPrefs: false,
      );

      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.user,
          child: const PaymentsPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Dismissible), findsNothing);
      expect(find.text('Cust'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
    },
  );

  testWidgets(
    'a superuser session keeps the Dismissible wrapper — swipe is enabled',
    (tester) async {
      await seedOnePayment();
      final repo = await buildTestRepository(canWrite: true, resetPrefs: false);

      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.superuser,
          child: const PaymentsPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Dismissible), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
    },
  );

  testWidgets('a read-only session can still read, filter and page the list', (
    tester,
  ) async {
    await seedOnePayment();
    final repo = await buildTestRepository(canWrite: false, resetPrefs: false);

    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.user,
        child: const PaymentsPage(),
      ),
    );
    await tester.pumpAndSettle();

    // The filter entry point is available; search lives in its sheet.
    expect(find.byIcon(Icons.tune_rounded), findsOneWidget);
    // One page, fully loaded: the end-of-list row is showing.
    expect(find.text('— end of list —'), findsOneWidget);
  });

  testWidgets(
    'the total collected card counts every payment, not the loaded page',
    (tester) async {
      final seeder = await buildTestRepository(canWrite: true);
      await seeder.saveCustomer(
        Customer(id: 'c1', name: 'Cust', createdAt: DateTime(2025, 1, 1)),
      );
      final load = await seeder.createLoad(
        customerId: 'c1',
        truckId: 't1',
        productId: 'p1',
        driverName: '',
        driverPhone: '',
        quantity: 1,
        unit: 'truckLoad',
        rate: 3000,
        totalAmount: 3000,
        paymentStatus: PaymentStatus.credit,
        paymentMethod: PaymentMethod.cash,
        paidAmount: 0,
        loadedAt: DateTime(2025, 1, 1),
      );
      for (var i = 0; i < 25; i++) {
        await seeder.recordPayment(
          Payment(
            id: 'pay-$i',
            customerId: 'c1',
            loadId: load.id,
            amount: 100,
            method: PaymentMethod.cash,
            paidAt: DateTime(2025, 1, 2).add(Duration(hours: i)),
          ),
        );
      }

      final repo = await buildTestRepository(canWrite: true, resetPrefs: false);

      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.superuser,
          child: const PaymentsPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Total Received (All time)'), findsOneWidget);
      expect(find.text('25 entries'), findsOneWidget);
      expect(find.text('— end of list —'), findsNothing);
      expect(
        tester.widgetList<Dismissible>(find.byType(Dismissible)).length,
        lessThan(25),
      );
    },
  );

  testWidgets(
    'the filter sheet opens with the real customers in its dropdown',
    (tester) async {
      await seedOnePayment();
      final repo = await buildTestRepository(canWrite: true, resetPrefs: false);

      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.superuser,
          child: const PaymentsPage(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.tune_rounded));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Filters'), findsOneWidget);
      expect(find.text('Any customer'), findsOneWidget);

      await tester.tap(find.text('Any customer'));
      await tester.pumpAndSettle();
      expect(find.text('Cust'), findsWidgets);
    },
  );

  testWidgets(
    'returning from the customer screen reloads the list and the total',
    (tester) async {
      await seedOnePayment();
      final repo = await buildTestRepository(canWrite: true, resetPrefs: false);

      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.superuser,
          child: const PaymentsPage(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 entry'), findsOneWidget);

      // Open the customer screen from the tile, as a user would.
      await tester.tap(find.text('Cust'));
      await tester.pumpAndSettle();
      expect(find.text('Receive Payment'), findsOneWidget);

      // Stand in for "Record Payment" there: a write through the repository.
      final load = (await repo.fetchLoadsPage(
        offset: 0,
        limit: 1,
        customerId: 'c1',
      )).single;
      await repo.recordPayment(
        Payment(
          id: 'pay2',
          customerId: 'c1',
          loadId: load.id,
          amount: 300,
          method: PaymentMethod.upi,
          paidAt: DateTime(2025, 1, 3),
        ),
      );
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Without the reload this would still say "1 entry".
      expect(find.text('2 entries'), findsOneWidget);
    },
  );
}
