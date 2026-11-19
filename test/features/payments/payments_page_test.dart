import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/customers/model/customer.dart';
import 'package:laterite_app/features/payments/model/payment.dart';
import 'package:laterite_app/features/payments/view/payments_page.dart';

import '../../helpers/fake_data_source.dart';

void main() {
  Future<void> seedOnePayment() async {
    final seeder = await buildTestRepository(canWrite: true);
    await seeder.saveCustomer(
      Customer(id: 'c1', name: 'Cust', createdAt: DateTime(2025, 1, 1)),
    );
    await seeder.recordPayment(
      Payment(
        id: 'pay1',
        customerId: 'c1',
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

    // The filter entry point and the search field are both available.
    expect(find.byIcon(Icons.filter_list_outlined), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    // One page, fully loaded: the end-of-list row is showing.
    expect(find.text('— end of list —'), findsOneWidget);
  });

  testWidgets(
    'the total collected card counts every payment, not the loaded page',
    (tester) async {
      // 25 payments: the first page holds 20, so a card that summed the
      // loaded rows would say 20 and show a smaller amount.
      final seeder = await buildTestRepository(canWrite: true);
      await seeder.saveCustomer(
        Customer(id: 'c1', name: 'Cust', createdAt: DateTime(2025, 1, 1)),
      );
      for (var i = 0; i < 25; i++) {
        await seeder.recordPayment(
          Payment(
            id: 'pay-$i',
            customerId: 'c1',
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

      expect(find.text('Total collected'), findsOneWidget);
      expect(find.text('25 payments'), findsOneWidget);

      // ...while the list itself is still on its first page: the end-of-list
      // row is absent, so the card is plainly not describing loaded rows.
      expect(find.text('— end of list —'), findsNothing);
      // Only a page's worth has been fetched (and a lazy ListView has built
      // fewer still), far short of the 25 the card is reporting.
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

      await tester.tap(find.byIcon(Icons.filter_list_outlined));
      await tester.pumpAndSettle();

      // Regression: the sheet used to throw a _TypeError building this
      // dropdown on a real device (the repository reached it as `dynamic`).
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
      expect(find.text('1 payments'), findsOneWidget);

      // Open the customer screen from the tile, as a user would.
      await tester.tap(find.text('Cust'));
      await tester.pumpAndSettle();
      expect(find.text('Outstanding balance'), findsOneWidget);

      // Stand in for "Record Payment" there: a write through the repository.
      await repo.recordPayment(
        Payment(
          id: 'pay2',
          customerId: 'c1',
          amount: 300,
          method: PaymentMethod.upi,
          paidAt: DateTime(2025, 1, 3),
        ),
      );
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Without the reload this would still say "1 payments".
      expect(find.text('2 payments'), findsOneWidget);
    },
  );
}
