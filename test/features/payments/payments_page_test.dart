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
      final repo = await buildTestRepository(
        canWrite: true,
        resetPrefs: false,
      );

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
}
