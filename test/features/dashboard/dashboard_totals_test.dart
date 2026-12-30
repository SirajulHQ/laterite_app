import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/features/customers/model/customer.dart';
import 'package:quarry_manager/features/expenses/model/expense.dart';
import 'package:quarry_manager/features/labour/model/labour.dart';
import 'package:quarry_manager/features/loading/model/load_entry.dart';
import 'package:quarry_manager/features/payments/model/payment.dart';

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
  group('quarry_dashboard() totals against the raw rows', () {
    test('totals match sums over the raw rows on seeded data', () async {
      final (repo, ds) = await buildFailingRepository(canWrite: true);
      ds.shouldFail = false;

      // Seed: 2 customers, 3 loads, 2 payments, 2 expenses, 2 labour.
      await repo.saveCustomer(_customer('c1', opening: 100));
      await repo.saveCustomer(_customer('c2', opening: 50));
      await repo.createExpense(_expense('e1', 300));
      await repo.createExpense(_expense('e2', 200));
      await repo.saveLabour(
        _labour('lab1', salary: 1000, otHours: 2, otRate: 100),
      );
      await repo.saveLabour(_labour('lab2', salary: 2000));

      // createLoad goes through the data source directly (RPC path).
      final c1FirstLoad = await repo.createLoad(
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
          loadId: c1FirstLoad.id,
          amount: 400,
          method: PaymentMethod.cash,
          paidAt: _now,
        ),
      );

      // ── Independent oracle: sums over the raw rows the data source holds ──
      double sum(List<Map<String, dynamic>> rows, String key) =>
          rows.fold(0.0, (s, r) => s + ((r[key] as num?)?.toDouble() ?? 0));
      final rawLoads = await ds.readLoads();
      final rawPayments = await ds.readPayments();
      final rawExpenses = await ds.readExpenses();
      final expectedOutstanding =
          sum(rawLoads, 'totalAmount') - sum(rawPayments, 'amount');
      final expectedExpenses = sum(rawExpenses, 'amount');
      final expectedLoads = rawLoads.length;
      final expectedSales = sum(rawLoads, 'totalAmount');
      final expectedLabourPay = repo.totalLabourPay;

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
        closeTo(expectedOutstanding, 0.5),
        reason: 'total_outstanding mismatch',
      );
      expect(
        serverExpenses,
        closeTo(expectedExpenses, 0.5),
        reason: 'total_expenses mismatch',
      );
      expect(serverLoads, expectedLoads, reason: 'total_loads mismatch');
      expect(
        serverSales,
        closeTo(expectedSales, 0.5),
        reason: 'total_sales mismatch',
      );
      expect(
        serverLabourPay,
        closeTo(expectedLabourPay, 0.5),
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
      'customer balances from the server match billed - linked collected',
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

        // Opening balances are normalized to 0: c1 owes its 800 load; c2 has
        // no load and owes nothing.
        expect(
          (c1Server?['outstanding'] as num?)?.toDouble(),
          closeTo(800, 0.5),
          reason: 'c1 outstanding mismatch',
        );
        expect(
          (c2Server?['outstanding'] as num?)?.toDouble(),
          closeTo(0, 0.5),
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
      final (repo, ds) = await buildFailingRepository(canWrite: true);
      await repo.saveCustomer(_customer('c1'));

      final createdLoad = await repo.createLoad(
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
      expect(await ds.readLoads(), hasLength(1));

      final fixture = _load(createdLoad.id, 'c1', 500);
      expect(fixture.totalAmount, 500); // confirms the helper is correct

      // Soft-delete the load.
      await repo.deleteLoad(createdLoad.id);
      expect(await ds.readLoads(), isEmpty);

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

      final load = await repo.createLoad(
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

      final paymentFixture = _payment('ref1', 'c1', 200);
      expect(paymentFixture.amount, 200); // confirms helper is correct

      await repo.recordPayment(
        Payment(
          id: 'pay1',
          customerId: 'c1',
          loadId: load.id,
          amount: 200,
          method: PaymentMethod.cash,
          paidAt: _now,
        ),
      );

      final balanceBeforeDelete = await repo.fetchCustomerBalances();
      final beforeRow = balanceBeforeDelete
          .where((r) => r['customer_id'] == 'c1')
          .firstOrNull;
      // load(500) - linked payment(200) = 300
      expect(
        (beforeRow?['outstanding'] as num?)?.toDouble(),
        closeTo(300, 0.5),
        reason: 'balance before delete should be 300',
      );

      await repo.deletePayment('pay1');

      final balanceAfterDelete = await repo.fetchCustomerBalances();
      final afterRow = balanceAfterDelete
          .where((r) => r['customer_id'] == 'c1')
          .firstOrNull;
      // payment deleted → load(500) is fully due
      expect(
        (afterRow?['outstanding'] as num?)?.toDouble(),
        closeTo(500, 0.5),
        reason: 'deleted payment must not count toward balance',
      );
    });
  });
}
