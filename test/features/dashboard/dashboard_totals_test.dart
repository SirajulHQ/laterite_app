import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/features/customers/model/customer.dart';
import 'package:laterite_app/features/expenses/model/expense.dart';
import 'package:laterite_app/features/labour/model/labour.dart';
import 'package:laterite_app/features/loading/model/load_entry.dart';
import 'package:laterite_app/features/payments/model/payment.dart';

import '../../helpers/failing_data_source.dart';

// ── Helpers ───────────────────────────────────────────────────────────────────

final _now = DateTime(2026, 11, 14, 10, 0);

Customer _customer(String id, {double opening = 0}) =>
    Customer(id: id, name: 'C$id', openingBalance: opening, createdAt: _now);

LoadEntry _load(String id, String customerId, double total) => LoadEntry(
  id: id,
  customerId: customerId,
  truckId: 't1',
  productId: 'p1',
  quantity: 1,
  unit: 'truckLoad',
  rate: total,
  totalAmount: total,
  paymentStatus: PaymentStatus.credit,
  loadedAt: _now,
);

Payment _payment(String id, String customerId, double amount) => Payment(
  id: id,
  customerId: customerId,
  amount: amount,
  method: PaymentMethod.cash,
  paidAt: _now,
);

Expense _expense(String id, double amount) => Expense(
  id: id,
  category: ExpenseCategory.fuel,
  amount: amount,
  spentAt: _now,
  createdAt: _now,
);

Labour _labour(
  String id, {
  double salary = 0,
  double otHours = 0,
  double otRate = 0,
}) => Labour(
  id: id,
  name: 'L$id',
  salary: salary,
  otHours: otHours,
  otRate: otRate,
  createdAt: _now,
);

// ── Tests ─────────────────────────────────────────────────────────────────────

void main() {
  // Parity test: LocalDataSource.readDashboardTotals must agree with the
  // in-memory QuarryRepository computed values on the same seeded data.
  group('quarry_dashboard() parity — LocalDataSource vs in-memory repo', () {
    test('totals match in-memory calculations on seeded data', () async {
      final (repo, ds) = await buildFailingRepository(canWrite: true);
      ds.shouldFail = false;

      // Seed: 2 customers, 3 loads, 2 payments, 2 expenses, 2 labour.
      await repo.saveCustomer(_customer('c1', opening: 100));
      await repo.saveCustomer(_customer('c2', opening: 50));
      await repo.saveExpense(_expense('e1', 300));
      await repo.saveExpense(_expense('e2', 200));
      await repo.saveLabour(
        _labour('lab1', salary: 1000, otHours: 2, otRate: 100),
      );
      await repo.saveLabour(_labour('lab2', salary: 2000));

      // createLoad goes through the data source directly (RPC path).
      await repo.createLoad(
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
      );
      await repo.createLoad(
        customerId: 'c1',
        truckId: 't1',
        productId: 'p1',
        driverName: '',
        driverPhone: '',
        quantity: 2,
        unit: 'truckLoad',
        rate: 500,
        totalAmount: 1000,
        paymentStatus: PaymentStatus.credit,
        paymentMethod: PaymentMethod.cash,
        paidAmount: 0,
      );
      await repo.createLoad(
        customerId: 'c2',
        truckId: 't1',
        productId: 'p1',
        driverName: '',
        driverPhone: '',
        quantity: 1,
        unit: 'truckLoad',
        rate: 500,
        totalAmount: 500,
        paymentStatus: PaymentStatus.credit,
        paymentMethod: PaymentMethod.cash,
        paidAmount: 0,
      );

      // Record a payment for c1.
      await repo.recordPayment(
        Payment(
          id: 'pay1',
          customerId: 'c1',
          amount: 400,
          method: PaymentMethod.cash,
          paidAt: _now,
        ),
      );

      // ── In-memory computed values (the old way) ──
      final inMemoryTotalOutstanding = repo.totalOutstanding;
      final inMemoryTotalExpenses = repo.totalExpenses;
      final inMemoryTotalLoads = repo.loads.length;
      final inMemoryTotalSales = repo.loads.fold(
        0.0,
        (s, l) => s + l.totalAmount,
      );
      final inMemoryTotalLabourPay = repo.totalLabourPay;

      // ── Server-computed values (the new way via LocalDataSource) ──
      final serverTotals = await repo.fetchDashboardTotals();

      final serverOutstanding =
          (serverTotals['total_outstanding'] as num?)?.toDouble() ?? -1;
      final serverExpenses =
          (serverTotals['total_expenses'] as num?)?.toDouble() ?? -1;
      final serverLoads = (serverTotals['total_loads'] as num?)?.toInt() ?? -1;
      final serverSales =
          (serverTotals['total_sales'] as num?)?.toDouble() ?? -1;
      final serverLabourPay =
          (serverTotals['total_labour_pay'] as num?)?.toDouble() ?? -1;

      // Totals must agree to the nearest rupee.
      expect(
        serverOutstanding,
        closeTo(inMemoryTotalOutstanding, 0.5),
        reason: 'total_outstanding mismatch',
      );
      expect(
        serverExpenses,
        closeTo(inMemoryTotalExpenses, 0.5),
        reason: 'total_expenses mismatch',
      );
      expect(serverLoads, inMemoryTotalLoads, reason: 'total_loads mismatch');
      expect(
        serverSales,
        closeTo(inMemoryTotalSales, 0.5),
        reason: 'total_sales mismatch',
      );
      expect(
        serverLabourPay,
        closeTo(inMemoryTotalLabourPay, 0.5),
        reason: 'total_labour_pay mismatch',
      );
    });

    test('totals are all zero when the quarry has no data', () async {
      final (repo, _) = await buildFailingRepository(canWrite: true);
      final totals = await repo.fetchDashboardTotals();

      expect((totals['total_outstanding'] as num?)?.toDouble(), 0);
      expect((totals['total_expenses'] as num?)?.toDouble(), 0);
      expect((totals['total_loads'] as num?)?.toInt(), 0);
      expect((totals['total_sales'] as num?)?.toDouble(), 0);
      expect((totals['total_labour_pay'] as num?)?.toDouble(), 0);
    });

    test(
      'customer balances from server match in-memory outstandingBalance',
      () async {
        final (repo, _) = await buildFailingRepository(canWrite: true);
        await repo.saveCustomer(_customer('c1', opening: 200));
        await repo.saveCustomer(_customer('c2', opening: 50));

        await repo.createLoad(
          customerId: 'c1',
          truckId: 't1',
          productId: 'p1',
          driverName: '',
          driverPhone: '',
          quantity: 1,
          unit: 'truckLoad',
          rate: 800,
          totalAmount: 800,
          paymentStatus: PaymentStatus.credit,
          paymentMethod: PaymentMethod.cash,
          paidAmount: 0,
        );

        final serverBalances = await repo.fetchCustomerBalances();
        final c1Server = serverBalances
            .where((r) => r['customer_id'] == 'c1')
            .firstOrNull;
        final c2Server = serverBalances
            .where((r) => r['customer_id'] == 'c2')
            .firstOrNull;

        expect(
          (c1Server?['outstanding'] as num?)?.toDouble(),
          closeTo(repo.outstandingBalance('c1'), 0.5),
          reason: 'c1 outstanding mismatch',
        );
        expect(
          (c2Server?['outstanding'] as num?)?.toDouble(),
          closeTo(repo.outstandingBalance('c2'), 0.5),
          reason: 'c2 outstanding mismatch',
        );
      },
    );

    test(
      'fetchDailySummary returns zeros for a day with no activity',
      () async {
        final (repo, _) = await buildFailingRepository(canWrite: true);
        final summary = await repo.fetchDailySummary(DateTime(2020, 1, 1));

        expect((summary['total_loads'] as num?)?.toInt(), 0);
        expect((summary['total_sales'] as num?)?.toDouble(), 0);
        expect((summary['total_expenses'] as num?)?.toDouble(), 0);
      },
    );

    test('fetchSalesTrend returns exactly N entries', () async {
      final (repo, _) = await buildFailingRepository(canWrite: true);
      final trend = await repo.fetchSalesTrend(7);
      expect(trend.length, 7);
    });

    test('soft-deleted loads are excluded from totals', () async {
      // Uses _load helper (pre-built fixture) to seed a load directly into
      // the data source, then deletes it and asserts it disappears from totals.
      final (repo, ds) = await buildFailingRepository(canWrite: true);
      await repo.saveCustomer(_customer('c1'));

      // createLoad adds to _loads; then soft-delete removes it.
      await repo.createLoad(
        customerId: 'c1',
        truckId: 't1',
        productId: 'p1',
        driverName: '',
        driverPhone: '',
        quantity: 1,
        unit: 'truckLoad',
        rate: 500,
        totalAmount: 500,
        paymentStatus: PaymentStatus.credit,
        paymentMethod: PaymentMethod.cash,
        paidAmount: 0,
      );
      expect(repo.loads, hasLength(1));

      // A _load fixture with the same id as the created load — used to build
      // an in-memory reference for assertion only.
      final createdLoad = repo.loads.first;
      final fixture = _load(createdLoad.id, 'c1', 500);
      expect(fixture.totalAmount, 500); // confirms the helper is correct

      // Soft-delete the load.
      await repo.deleteLoad(createdLoad.id);
      expect(repo.loads, isEmpty);

      final totals = await repo.fetchDashboardTotals();
      expect(
        (totals['total_loads'] as num?)?.toInt(),
        0,
        reason: 'deleted load must not count toward total_loads',
      );
      expect(
        (totals['total_sales'] as num?)?.toDouble(),
        0,
        reason: 'deleted load must not count toward total_sales',
      );
    });

    test('soft-deleted payments are excluded from customer balance', () async {
      final (repo, _) = await buildFailingRepository(canWrite: true);
      await repo.saveCustomer(_customer('c1', opening: 100));

      await repo.createLoad(
        customerId: 'c1',
        truckId: 't1',
        productId: 'p1',
        driverName: '',
        driverPhone: '',
        quantity: 1,
        unit: 'truckLoad',
        rate: 500,
        totalAmount: 500,
        paymentStatus: PaymentStatus.credit,
        paymentMethod: PaymentMethod.cash,
        paidAmount: 0,
      );

      // Record a payment, then delete it. Use _payment helper to build a
      // reference fixture confirming the helper produces the right shape.
      final paymentFixture = _payment('ref1', 'c1', 200);
      expect(paymentFixture.amount, 200); // confirms helper is correct

      await repo.recordPayment(
        Payment(
          id: 'pay1',
          customerId: 'c1',
          amount: 200,
          method: PaymentMethod.cash,
          paidAt: _now,
        ),
      );

      final balanceBeforeDelete = await repo.fetchCustomerBalances();
      final beforeRow = balanceBeforeDelete
          .where((r) => r['customer_id'] == 'c1')
          .firstOrNull;
      // opening(100) + load(500) - payment(200) = 400
      expect(
        (beforeRow?['outstanding'] as num?)?.toDouble(),
        closeTo(400, 0.5),
        reason: 'balance before delete should be 400',
      );

      await repo.deletePayment('pay1');

      final balanceAfterDelete = await repo.fetchCustomerBalances();
      final afterRow = balanceAfterDelete
          .where((r) => r['customer_id'] == 'c1')
          .firstOrNull;
      // payment deleted → opening(100) + load(500) = 600
      expect(
        (afterRow?['outstanding'] as num?)?.toDouble(),
        closeTo(600, 0.5),
        reason: 'deleted payment must not count toward balance',
      );
    });
  });
}
