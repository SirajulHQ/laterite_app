import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/formatters.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/customers/model/customer.dart';
import 'package:quarry_manager/features/customers/view/customer_detail_page.dart';
import 'package:quarry_manager/features/expenses/model/expense.dart';
import 'package:quarry_manager/features/expenses/view/expenses_page.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/payments/model/payment.dart';
import 'package:quarry_manager/features/payments/view/payments_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

/// Pull-to-refresh behavior across list screens.
void main() {
  Future<void> pull(WidgetTester tester) async {
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pumpAndSettle();
  }

  Future<void> flushToast(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 4));

  Future<void> pumpScreen(
    WidgetTester tester,
    QuarryRepository repo,
    Widget screen,
  ) async {
    await tester.pumpWidget(
      wrapWithScopes(repository: repo, role: AppRole.superuser, child: screen),
    );
    await tester.pumpAndSettle();
  }

  Future<void> addCustomer(QuarryRepository repo, String id, String name) =>
      repo.saveCustomer(
        Customer(id: id, name: name, createdAt: DateTime(2026, 1, 1)),
      );

  final paymentLoad = Expando<Map<String, String>>();

  Future<void> addPayment(
    QuarryRepository repo,
    String id,
    String customerId, {
    double amount = 100,
  }) async {
    final byCustomer = paymentLoad[repo] ??= <String, String>{};
    var loadId = byCustomer[customerId];
    if (loadId == null) {
      final load = await repo.createLoad(
        customerId: customerId,
        truckId: 't1',
        productId: 'p1',
        driverName: '',
        driverPhone: '',
        quantity: 1,
        unit: 'truckLoad',
        rate: amount + 150,
        totalAmount: amount + 150,
        paymentStatus: PaymentStatus.credit,
        paymentMethod: PaymentMethod.cash,
        paidAmount: 0,
        loadedAt: DateTime(2026, 3, 31),
      );
      loadId = load.id;
      byCustomer[customerId] = loadId;
    }
    await repo.recordPayment(
      Payment(
        id: id,
        customerId: customerId,
        loadId: loadId,
        amount: amount,
        method: PaymentMethod.cash,
        paidAt: DateTime(2026, 4, 1),
      ),
    );
  }

  Future<void> addExpense(
    QuarryRepository repo,
    String id, {
    String title = '',
    double amount = 100,
  }) => repo.createExpense(
    Expense(
      id: id,
      category: ExpenseCategory.fuel,
      title: title,
      amount: amount,
      spentAt: DateTime(2026, 4, 1),
      createdAt: DateTime(2026, 4, 1),
    ),
  );

  group('Payments', () {
    testWidgets('pulls on an empty list and picks up what arrived elsewhere', (
      tester,
    ) async {
      final (repo, ds) = await buildFlakyRepository();
      await addCustomer(repo, 'c1', 'Alpha Traders');
      await pumpScreen(tester, repo, const PaymentsPage());
      expect(find.text('No payments yet'), findsOneWidget);

      await addPayment(repo, 'p1', 'c1');
      await pull(tester);

      expect(find.text('No payments yet'), findsNothing);
      expect(find.text('1 entry'), findsOneWidget);
      expect(ds.paymentsPageCalls, greaterThanOrEqualTo(2));
    });

    testWidgets('pulls out of the error state, and a pull that still fails '
        'shows ONE toast and stays on the error state', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await addCustomer(repo, 'c1', 'Alpha Traders');
      await addPayment(repo, 'p1', 'c1');
      ds.failPagedReads = true;
      await pumpScreen(tester, repo, const PaymentsPage());
      expect(find.text('Could not load'), findsOneWidget);

      await pull(tester);
      expect(find.text('simulated outage'), findsOneWidget);
      expect(find.text('Could not load'), findsOneWidget);
      await flushToast(tester);

      ds.failPagedReads = false;
      await pull(tester);
      expect(find.text('Could not load'), findsNothing);
      expect(find.text('1 entry'), findsOneWidget);
    });

    testWidgets('a failed pull keeps the rows and the total, with ONE toast', (
      tester,
    ) async {
      final (repo, ds) = await buildFlakyRepository();
      await addCustomer(repo, 'c1', 'Alpha Traders');
      await addPayment(repo, 'p1', 'c1', amount: 500);
      await pumpScreen(tester, repo, const PaymentsPage());
      expect(find.text('Alpha Traders'), findsOneWidget);
      expect(find.text(Fmt.money(500)), findsWidgets);

      ds.failPagedReads = true;
      await pull(tester);

      expect(find.text('Alpha Traders'), findsOneWidget);
      expect(find.text(Fmt.money(500)), findsWidgets);
      expect(find.text('1 entry'), findsOneWidget);
      expect(find.text('simulated outage'), findsOneWidget);
      await flushToast(tester);
    });

    testWidgets('when the list loads but the total fails: the old total stays '
        'and the one toast is about the total', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await addCustomer(repo, 'c1', 'Alpha Traders');
      await addPayment(repo, 'p1', 'c1', amount: 500);
      await pumpScreen(tester, repo, const PaymentsPage());

      ds.failSummaryReads = true;
      await pull(tester);

      expect(find.text('1 entry'), findsOneWidget, reason: 'total kept');
      expect(find.text('Total unavailable'), findsNothing);
      expect(find.text('simulated total outage'), findsOneWidget);
      await flushToast(tester);
    });

    testWidgets('when the list AND the total both fail there is still only '
        'ONE toast (the list\'s)', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await addCustomer(repo, 'c1', 'Alpha Traders');
      await addPayment(repo, 'p1', 'c1');
      await pumpScreen(tester, repo, const PaymentsPage());
      final summariesBefore = ds.summaryCalls;

      ds.failPagedReads = true;
      ds.failSummaryReads = true;
      await pull(tester);

      expect(find.text('simulated outage'), findsOneWidget);
      expect(find.text('simulated total outage'), findsNothing);
      expect(
        ds.summaryCalls,
        summariesBefore,
        reason: 'no point reading the total once the list has failed',
      );
      await flushToast(tester);
    });
  });

  group('Expenses', () {
    testWidgets('pulls on an empty list and picks up what arrived elsewhere', (
      tester,
    ) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpScreen(tester, repo, const ExpensesPage());
      expect(find.text('No expenses yet'), findsOneWidget);

      await addExpense(repo, 'e1', title: 'Diesel - 40L');
      await pull(tester);

      expect(find.text('No expenses yet'), findsNothing);
      expect(find.text('Diesel - 40L'), findsOneWidget);
      expect(find.text('1 entry'), findsOneWidget);
    });

    testWidgets('pulls out of the error state, and a pull that still fails '
        'shows ONE toast and stays on the error state', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await addExpense(repo, 'e1', title: 'Diesel - 40L');
      ds.failPagedReads = true;
      await pumpScreen(tester, repo, const ExpensesPage());
      expect(find.text('Could not load'), findsOneWidget);

      await pull(tester);
      expect(find.text('simulated outage'), findsOneWidget);
      expect(find.text('Could not load'), findsOneWidget);
      await flushToast(tester);

      ds.failPagedReads = false;
      await pull(tester);
      expect(find.text('Could not load'), findsNothing);
      expect(find.text('Diesel - 40L'), findsOneWidget);
    });

    testWidgets('a failed pull keeps the rows and the total, with ONE toast', (
      tester,
    ) async {
      final (repo, ds) = await buildFlakyRepository();
      await addExpense(repo, 'e1', title: 'Diesel - 40L', amount: 750);
      await pumpScreen(tester, repo, const ExpensesPage());
      expect(find.text('1 entry'), findsOneWidget);

      ds.failPagedReads = true;
      await pull(tester);

      expect(find.text('Diesel - 40L'), findsOneWidget);
      expect(find.text('1 entry'), findsOneWidget);
      expect(find.text(Fmt.money(750)), findsWidgets);
      expect(find.text('simulated outage'), findsOneWidget);
      await flushToast(tester);
    });

    testWidgets('when the repository reload fails, that is the one toast and '
        'nothing else is attempted', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await addExpense(repo, 'e1', title: 'Diesel - 40L');
      await pumpScreen(tester, repo, const ExpensesPage());
      final pagesBefore = ds.expensesPageCalls;

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.text('Diesel - 40L'), findsOneWidget);
      expect(
        ds.expensesPageCalls,
        pagesBefore,
        reason: 'stopped at the first failure',
      );
      await flushToast(tester);
    });

    testWidgets(
      'when the list loads but the total fails: the old total stays',
      (tester) async {
        final (repo, ds) = await buildFlakyRepository();
        await addExpense(repo, 'e1', title: 'Diesel - 40L', amount: 750);
        await pumpScreen(tester, repo, const ExpensesPage());

        ds.failSummaryReads = true;
        await pull(tester);

        expect(find.text(Fmt.money(750)), findsWidgets, reason: 'total kept');
        expect(find.text('Total unavailable'), findsNothing);
        expect(find.text('simulated total outage'), findsOneWidget);
        await flushToast(tester);
      },
    );
  });

  group('Customer ledger', () {
    testWidgets('pulls on a customer with no history and picks up a new '
        'payment', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await repo.saveCustomer(
        Customer(
          id: 'c1',
          name: 'Alpha Traders',
          openingBalance: 250,
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      await pumpScreen(
        tester,
        repo,
        const CustomerDetailPage(customerId: 'c1'),
      );
      // The merged view lives on the Ledger tab (the default Loads tab shows
      // only loads).
      await tester.tap(find.text('Ledger'));
      await tester.pumpAndSettle();
      expect(find.text('No transactions yet.'), findsOneWidget);

      await addPayment(repo, 'p1', 'c1');
      await pull(tester);

      expect(find.text('No transactions yet.'), findsNothing);
      expect(find.textContaining('Payment #'), findsOneWidget);
      expect(find.text(Fmt.money(150)), findsWidgets);
    });

    testWidgets('a failed pull keeps the ledger and the balance, with ONE '
        'toast', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.saveCustomer(
        Customer(
          id: 'c1',
          name: 'Alpha Traders',
          openingBalance: 250,
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      await addPayment(repo, 'p1', 'c1');
      await pumpScreen(
        tester,
        repo,
        const CustomerDetailPage(customerId: 'c1'),
      );
      await tester.tap(find.text('Ledger'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Payment #'), findsOneWidget);
      expect(find.text(Fmt.money(150)), findsWidgets);

      ds.failPagedReads = true;
      await pull(tester);

      expect(find.textContaining('Payment #'), findsOneWidget);
      expect(find.text(Fmt.money(150)), findsWidgets);
      expect(find.text('simulated outage'), findsOneWidget);
      expect(find.textContaining('Balance unavailable'), findsNothing);
      await flushToast(tester);
    });

    testWidgets('when the ledger loads but the balance fails: the old balance '
        'stays and the one toast is about the balance', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.saveCustomer(
        Customer(
          id: 'c1',
          name: 'Alpha Traders',
          openingBalance: 250,
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      await addPayment(repo, 'p1', 'c1');
      await pumpScreen(
        tester,
        repo,
        const CustomerDetailPage(customerId: 'c1'),
      );

      ds.failSummaryReads = true;
      await pull(tester);

      expect(find.text(Fmt.money(150)), findsWidgets, reason: 'balance kept');
      expect(find.textContaining('Balance unavailable'), findsNothing);
      expect(find.text('simulated total outage'), findsOneWidget);
      await flushToast(tester);
    });

    testWidgets('pulls out of a ledger error state', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.saveCustomer(
        Customer(
          id: 'c1',
          name: 'Alpha Traders',
          openingBalance: 250,
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      await addPayment(repo, 'p1', 'c1');
      ds.failPagedReads = true;
      await pumpScreen(
        tester,
        repo,
        const CustomerDetailPage(customerId: 'c1'),
      );
      expect(find.text('Could not load'), findsOneWidget);

      // Move to the Ledger tab (still failing, so still the error state), then
      // recover with a pull.
      await tester.tap(find.text('Ledger'));
      await tester.pumpAndSettle();

      ds.failPagedReads = false;
      await pull(tester);

      expect(find.text('Could not load'), findsNothing);
      expect(find.textContaining('Payment #'), findsOneWidget);
    });
  });
}
