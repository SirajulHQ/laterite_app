import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:laterite_app/core/data/local_data_source.dart';
import 'package:laterite_app/core/data/local_store.dart';
import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/core/utils/formatters.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/customers/model/customer.dart';
import 'package:laterite_app/features/customers/view/customer_detail_page.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/payments/model/payment.dart';
import 'package:laterite_app/features/products/model/product.dart';

import '../../helpers/fake_data_source.dart';

/// A LocalDataSource whose balance read fails, to check the card says so
/// instead of showing a number it cannot vouch for.
class _BalanceFails extends LocalDataSource {
  _BalanceFails(super.store);

  @override
  Future<Map<String, dynamic>?> readCustomerBalance(String customerId) =>
      throw StateError('balance unavailable');
}

void main() {
  const opening = 250.0;

  Future<void> seed({int loads = 0, int payments = 0}) async {
    final repo = await buildTestRepository(canWrite: true);
    await repo.saveCustomer(
      Customer(
        id: 'c1',
        name: 'Alpha Traders',
        openingBalance: opening,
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
    for (var i = 0; i < loads; i++) {
      await repo.createLoad(
        customerId: 'c1',
        truckId: 't1',
        productId: 'p1',
        driverName: '',
        driverPhone: '',
        quantity: 1,
        unit: 'truckLoad',
        rate: 100,
        totalAmount: 100,
        paymentStatus: PaymentStatus.credit,
        paymentMethod: PaymentMethod.cash,
        paidAmount: 0,
        loadedAt: DateTime(2026, 4, 1).add(Duration(hours: i * 5)),
      );
    }
    for (var i = 0; i < payments; i++) {
      await repo.recordPayment(
        Payment(
          id: 'pay-$i',
          customerId: 'c1',
          amount: 10,
          method: PaymentMethod.upi,
          paidAt: DateTime(2026, 4, 1).add(Duration(hours: i * 5 + 2)),
        ),
      );
    }
  }

  Future<QuarryRepository> pumpPage(
    WidgetTester tester, {
    required bool canWrite,
    required AppRole role,
    QuarryRepository? repository,
  }) async {
    final repo =
        repository ??
        await buildTestRepository(canWrite: canWrite, resetPrefs: false);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: role,
        child: const CustomerDetailPage(customerId: 'c1'),
      ),
    );
    await tester.pumpAndSettle();
    return repo;
  }

  testWidgets('a read-only session can read and filter the ledger but has no '
      'write controls', (tester) async {
    await seed(loads: 1, payments: 1);
    await pumpPage(tester, canWrite: false, role: AppRole.user);

    expect(find.text('Alpha Traders'), findsOneWidget);
    expect(find.text('Laterite'), findsOneWidget);
    expect(find.textContaining('Payment · UPI'), findsOneWidget);
    expect(find.text('— end of list —'), findsOneWidget);

    // Reading and filtering stay available...
    expect(find.byIcon(Icons.filter_list_outlined), findsOneWidget);
    // ...writing does not.
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.text('New Load'), findsNothing);
    expect(find.text('Record Payment'), findsNothing);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
  });

  testWidgets('a superuser keeps New Load, Record Payment, edit and delete', (
    tester,
  ) async {
    await seed(loads: 1);
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);

    expect(find.text('New Load'), findsOneWidget);
    expect(find.text('Record Payment'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    expect(find.byIcon(Icons.filter_list_outlined), findsOneWidget);
  });

  testWidgets('the header balance is the server\'s, not a sum of the loaded '
      'rows', (tester) async {
    // 25 loads of 100: the first page holds 20, so a header summed from the
    // loaded rows would show 250 + 2000, not 250 + 2500.
    await seed(loads: 25);
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);

    expect(find.text(Fmt.money(opening + 2500)), findsOneWidget);
    expect(find.text('Billed'), findsOneWidget);
    expect(find.text(Fmt.money(2500)), findsOneWidget);

    // The ledger itself has not reached the end of the list yet.
    expect(find.text('— end of list —'), findsNothing);
    expect(find.textContaining('Bal '), findsWidgets);
  });

  testWidgets('the balance card says so when the balance cannot be read', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.create();
    final repo = QuarryRepository(_BalanceFails(store), canWrite: true);
    await repo.init();
    await repo.saveCustomer(
      Customer(
        id: 'c1',
        name: 'Alpha Traders',
        openingBalance: opening,
        createdAt: DateTime(2026, 1, 1),
      ),
    );

    await pumpPage(
      tester,
      canWrite: true,
      role: AppRole.superuser,
      repository: repo,
    );

    // No guess from the in-memory lists: a dash and an explanation.
    expect(find.text('—'), findsOneWidget);
    expect(find.textContaining('Balance unavailable'), findsOneWidget);
    expect(find.text(Fmt.money(opening)), findsNothing);
  });

  testWidgets('returning from Record Payment reloads the ledger and the '
      'balance from the top', (tester) async {
    await seed(loads: 1);
    final repo = await pumpPage(
      tester,
      canWrite: true,
      role: AppRole.superuser,
    );
    expect(find.text(Fmt.money(opening + 100)), findsOneWidget);
    expect(find.textContaining('Payment · UPI'), findsNothing);

    await tester.tap(find.text('Record Payment'));
    await tester.pumpAndSettle();

    // The form is open. Stand in for its save: write through the repository,
    // exactly as the form does, then come back.
    await repo.recordPayment(
      Payment(
        id: 'new-pay',
        customerId: 'c1',
        amount: 60,
        method: PaymentMethod.upi,
        paidAt: DateTime(2026, 4, 5),
      ),
    );
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.textContaining('Payment · UPI'), findsOneWidget);
    expect(find.text(Fmt.money(opening + 100 - 60)), findsWidgets);
  });

  testWidgets('the type filter narrows the ledger and shows an active chip', (
    tester,
  ) async {
    await seed(loads: 1, payments: 1);
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);
    expect(find.text('Laterite'), findsOneWidget);
    expect(find.textContaining('Payment · UPI'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.filter_list_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Payments'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(find.text('Laterite'), findsNothing);
    expect(find.textContaining('Payment · UPI'), findsOneWidget);
    expect(find.widgetWithText(InputChip, 'Payments'), findsOneWidget);
    // The header balance is the whole customer's, not the filtered rows'.
    expect(find.text(Fmt.money(opening + 100 - 10)), findsWidgets);
  });

  testWidgets('a filter that matches nothing says so', (tester) async {
    await seed(loads: 1);
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);

    await tester.tap(find.byIcon(Icons.filter_list_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Payments'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(find.textContaining('No matching entries'), findsOneWidget);
    expect(find.text('No transactions yet.'), findsNothing);
  });

  testWidgets('a customer with no history says so', (tester) async {
    await seed();
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);
    expect(find.text('No transactions yet.'), findsOneWidget);
  });
}
