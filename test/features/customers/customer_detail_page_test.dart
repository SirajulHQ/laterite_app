import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/formatters.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/customers/model/customer.dart';
import 'package:quarry_manager/features/customers/view/customer_detail_page.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/payments/model/payment.dart';
import 'package:quarry_manager/features/products/model/product.dart';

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
  const opening = 0.0;

  Future<void> seed({int loads = 0, int payments = 0}) async {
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
    String? paymentLoadId;
    for (var i = 0; i < loads; i++) {
      final load = await repo.createLoad(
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
      paymentLoadId ??= load.id;
    }
    if (payments > 0 && paymentLoadId == null) {
      throw StateError('Payments in this test need a load');
    }
    for (var i = 0; i < payments; i++) {
      await repo.recordPayment(
        Payment(
          id: 'pay-$i',
          customerId: 'c1',
          loadId: paymentLoadId!,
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

  Future<void> tapTab(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('a read-only session can read every tab but has no write '
      'controls', (tester) async {
    await seed(loads: 1, payments: 1);
    await pumpPage(tester, canWrite: false, role: AppRole.user);

    expect(find.text('Alpha Traders'), findsWidgets);
    // Loads tab (default) shows the load; the payment is on another tab.
    expect(find.textContaining('Laterite'), findsOneWidget);
    expect(find.text('UPI'), findsNothing);

    // The three tabs are all available to a reader.
    expect(find.text('Loads'), findsOneWidget);
    expect(find.text('Payments'), findsOneWidget);
    expect(find.text('Ledger'), findsOneWidget);

    // The Ledger tab is a statement: a Challan row and a Payment row.
    await tapTab(tester, 'Ledger');
    expect(find.text('Particulars'), findsOneWidget);
    expect(find.textContaining('Challan #'), findsOneWidget);
    expect(find.textContaining('Payment #'), findsOneWidget);
    expect(find.text('— end of list —'), findsOneWidget);

    // Writing is not offered.
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.text('New Load'), findsNothing);
    expect(find.text('Receive Payment'), findsNothing);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
  });

  testWidgets('a superuser gets edit and Receive Payment; delete moved to the '
      'edit form', (tester) async {
    await seed(loads: 1);
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);

    expect(find.text('Receive Payment'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
    // These left the detail screen in the redesign.
    expect(find.text('New Load'), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
    expect(find.byIcon(Icons.filter_list_outlined), findsNothing);
  });

  testWidgets('the balance card shows the server figures, not a sum of the '
      'loaded rows', (tester) async {
    await seed(loads: 25);
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);

    // Three columns: Total Billed / Paid / Due. ("Due" also appears as a load
    // status chip, so the two unique labels stand in for the layout.)
    expect(find.text('Total Billed'), findsOneWidget);
    expect(find.text('Paid'), findsOneWidget);
    expect(find.text(Fmt.money(2500)), findsWidgets); // billed and due
    expect(find.text(Fmt.money(opening + 2500)), findsWidgets); // due

    // On the Ledger tab the statement has a running-balance column and the
    // list has not reached its end yet.
    await tapTab(tester, 'Ledger');
    expect(find.text('Balance'), findsOneWidget);
    expect(find.text('— end of list —'), findsNothing);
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

  testWidgets('returning from Receive Payment reloads the ledger and the '
      'balance from the top', (tester) async {
    await seed(loads: 1);
    final repo = await pumpPage(
      tester,
      canWrite: true,
      role: AppRole.superuser,
    );
    expect(find.text(Fmt.money(opening + 100)), findsWidgets);
    expect(find.textContaining('Payment #'), findsNothing);

    await tester.tap(find.text('Receive Payment'));
    await tester.pumpAndSettle();

    await repo.recordPayment(
      Payment(
        id: 'new-pay',
        customerId: 'c1',
        loadId: (await repo.fetchLoadsPage(
          offset: 0,
          limit: 1,
          customerId: 'c1',
        )).single.id,
        amount: 60,
        method: PaymentMethod.upi,
        paidAt: DateTime(2026, 4, 5),
      ),
    );
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tapTab(tester, 'Ledger');
    expect(find.textContaining('Payment #'), findsOneWidget);
    expect(find.text(Fmt.money(opening + 100 - 60)), findsWidgets);
  });

  testWidgets('the Payments tab narrows the ledger to payments', (
    tester,
  ) async {
    await seed(loads: 1, payments: 1);
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);
    expect(find.textContaining('Laterite'), findsOneWidget);
    expect(find.text('UPI'), findsNothing);

    await tapTab(tester, 'Payments');

    expect(find.textContaining('Laterite'), findsNothing);
    // The payment card titles the row by its method.
    expect(find.text('UPI'), findsOneWidget);
    // The balance card is the whole customer's, not the tab's rows.
    expect(find.text(Fmt.money(opening + 100 - 10)), findsWidgets);
  });

  testWidgets('a tab with nothing in it says so', (tester) async {
    await seed(loads: 1);
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);

    await tapTab(tester, 'Payments');

    expect(find.text('No payments yet.'), findsOneWidget);
    expect(find.text('No loads yet.'), findsNothing);
  });

  testWidgets('a customer with no history says so on the Loads tab', (
    tester,
  ) async {
    await seed();
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);
    expect(find.text('No loads yet.'), findsOneWidget);
  });
}
