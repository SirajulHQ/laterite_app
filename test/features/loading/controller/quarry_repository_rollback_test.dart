import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/data/quarry_data_source.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/features/customers/model/customer.dart';
import 'package:quarry_manager/features/expenses/model/expense.dart';
import 'package:quarry_manager/features/labour/model/labour.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/loading/model/load_entry.dart';
import 'package:quarry_manager/features/payments/model/payment.dart';
import 'package:quarry_manager/features/products/model/product.dart';
import 'package:quarry_manager/features/reports/model/daily_report.dart';
import 'package:quarry_manager/features/reports/model/product_report.dart';
import 'package:quarry_manager/features/reports/model/report_range.dart';
import 'package:quarry_manager/features/trucks/model/truck.dart';
import 'package:quarry_manager/features/trucks/model/truck_period_stats.dart';
import 'package:quarry_manager/features/trucks/model/truck_stats.dart';

import '../../../helpers/failing_data_source.dart';

// ── Fixtures ─────────────────────────────────────────────────────────────────

final _now = DateTime(2026, 11, 11);

Product _product({String id = 'p1', String name = 'Stone'}) => Product(
  id: id,
  name: name,
  unit: MeasurementUnit.truckLoad,
  defaultRate: 100,
  createdAt: _now,
);

Customer _customer({String id = 'c1', String name = 'Alice'}) =>
    Customer(id: id, name: name, createdAt: _now);

Truck _truck({String id = 't1', String number = 'KL-01'}) =>
    Truck(id: id, number: number, createdAt: _now);

Expense _expense({
  String id = 'e1',
  ExpenseCategory category = ExpenseCategory.fuel,
  double amount = 500,
}) => Expense(
  id: id,
  category: category,
  amount: amount,
  spentAt: _now,
  createdAt: _now,
);

Labour _labour({String id = 'lab1', String name = 'Bob'}) =>
    Labour(id: id, name: name, createdAt: _now);

LoadEntry buildLoad({String id = 'l1', double totalAmount = 1000}) => LoadEntry(
  id: id,
  customerId: 'c1',
  truckId: 't1',
  productId: 'p1',
  quantity: 10,
  unit: 'truckLoad',
  rate: 100,
  totalAmount: totalAmount,
  paymentStatus: PaymentStatus.credit,
  loadedAt: _now,
);

// ── Helpers ───────────────────────────────────────────────────────────────────

/// Builds a repo with one item of each kind already successfully saved.
/// Returns the repo and the data source so tests can flip shouldFail.
Future<(dynamic, FailingDataSource)> _buildSeededRepo() async {
  final (repo, ds) = await buildFailingRepository(canWrite: true);

  await repo.saveProduct(_product());
  await repo.saveCustomer(_customer());
  await repo.saveTruck(_truck());
  await repo.createExpense(_expense());
  await repo.saveLabour(_labour());

  await repo.createLoad(
    customerId: 'c1',
    truckId: 't1',
    productId: 'p1',
    driverName: '',
    driverPhone: '',
    quantity: 10,
    unit: 'truckLoad',
    rate: 100,
    totalAmount: 1000,
    paymentStatus: PaymentStatus.credit,
    paymentMethod: PaymentMethod.cash,
    paidAmount: 0,
  );

  return (repo, ds);
}

void main() {
  // ── createExpense / updateExpense ─────────────────────────────────────────

  group('createExpense / updateExpense — failing data source', () {
    // The checks below are what the user sees: the call throws, nothing
    // notifies, and reading the expense by id (the server's state, here the
    // failing data source's) still gives the OLD values.

    test(
      'a failed CREATE throws, notifies nothing and stores nothing',
      () async {
        final (repo, ds) = await buildFailingRepository(canWrite: true);
        var notified = 0;
        repo.addListener(() => notified++);
        ds.shouldFail = true;

        await expectLater(
          repo.createExpense(_expense()),
          throwsA(isA<StateError>()),
        );

        expect(notified, 0, reason: 'a failed write notifies nothing');
        expect(
          await repo.fetchExpense('e1'),
          isNull,
          reason: 'the server never got the expense',
        );
      },
    );

    test(
      'a failed UPDATE throws, notifies nothing and keeps the old values',
      () async {
        final (repo, ds) = await _buildSeededRepo();
        final original = (await repo.fetchExpense('e1'))!;
        expect(original.amount, 500); // confirm seed value
        var notified = 0;
        repo.addListener(() => notified++);

        ds.shouldFail = true;
        await expectLater(
          repo.updateExpense(
            original.copyWith(amount: 9999.0, title: 'Edited'),
          ),
          throwsA(isA<StateError>()),
        );

        expect(notified, 0, reason: 'a failed write notifies nothing');
        final reread = (await repo.fetchExpense('e1'))!;
        expect(reread.amount, 500, reason: 'the old amount is still stored');
        expect(reread.title, original.title, reason: 'and the old title');
      },
    );

    test(
      'a failed DELETE throws, notifies nothing and keeps the expense',
      () async {
        final (repo, ds) = await _buildSeededRepo();
        var notified = 0;
        repo.addListener(() => notified++);

        ds.shouldFail = true;
        await expectLater(repo.deleteExpense('e1'), throwsA(isA<StateError>()));

        expect(notified, 0, reason: 'a failed delete notifies nothing');
        final reread = await repo.fetchExpense('e1');
        expect(reread, isNotNull, reason: 'the expense is still there');
        expect(reread!.amount, 500);
      },
    );

    test('a confirmed save IS visible by id, and notifies once', () async {
      final (repo, _) = await buildFailingRepository(canWrite: true);
      var notified = 0;
      repo.addListener(() => notified++);

      await repo.createExpense(_expense());
      expect(notified, 1);
      expect((await repo.fetchExpense('e1'))!.amount, 500);

      await repo.updateExpense(_expense(amount: 750));
      expect(notified, 2);
      expect((await repo.fetchExpense('e1'))!.amount, 750);
    });
  });

  // ── saveCustomer ─────────────────────────────────────────────────────────

  group('saveCustomer — failing data source', () {
    test('a NEW customer is not added when the write fails', () async {
      final (repo, ds) = await buildFailingRepository(canWrite: true);
      ds.shouldFail = true;

      await expectLater(
        repo.saveCustomer(_customer()),
        throwsA(isA<StateError>()),
      );
      expect(repo.customers, isEmpty);
    });

    test('an EDIT is rolled back when the write fails', () async {
      final (repo, ds) = await _buildSeededRepo();
      expect(repo.customerById('c1')?.name, 'Alice');

      ds.shouldFail = true;
      await expectLater(
        repo.saveCustomer(_customer(name: 'Changed')),
        throwsA(isA<StateError>()),
      );

      expect(repo.customerById('c1')?.name, 'Alice');
      expect(repo.customers.length, 1);
    });
  });

  // ── saveProduct ───────────────────────────────────────────────────────────

  group('saveProduct — failing data source', () {
    test('a NEW product is not added when the write fails', () async {
      final (repo, ds) = await buildFailingRepository(canWrite: true);
      ds.shouldFail = true;

      await expectLater(
        repo.saveProduct(_product()),
        throwsA(isA<StateError>()),
      );
      expect(repo.products, isEmpty);
    });

    test('an EDIT is rolled back when the write fails', () async {
      final (repo, ds) = await _buildSeededRepo();
      expect(repo.productById('p1')?.defaultRate, 100);

      ds.shouldFail = true;
      await expectLater(
        repo.saveProduct(_product(name: 'Changed')),
        throwsA(isA<StateError>()),
      );

      expect(repo.productById('p1')?.name, 'Stone');
      expect(repo.products.length, 1);
    });
  });

  // ── saveTruck ────────────────────────────────────────────────────────────

  group('saveTruck — failing data source', () {
    test('a NEW truck is not added when the write fails', () async {
      final (repo, ds) = await buildFailingRepository(canWrite: true);
      ds.shouldFail = true;

      await expectLater(repo.saveTruck(_truck()), throwsA(isA<StateError>()));
      expect(repo.trucks, isEmpty);
    });

    test('an EDIT is rolled back when the write fails', () async {
      final (repo, ds) = await _buildSeededRepo();
      expect(repo.truckById('t1')?.number, 'KL-01');

      ds.shouldFail = true;
      await expectLater(
        repo.saveTruck(_truck(number: 'KL-99')),
        throwsA(isA<StateError>()),
      );

      expect(repo.truckById('t1')?.number, 'KL-01');
      expect(repo.trucks.length, 1);
    });
  });

  // ── saveLabour ───────────────────────────────────────────────────────────

  group('saveLabour — failing data source', () {
    test('a NEW labour is not added when the write fails', () async {
      final (repo, ds) = await buildFailingRepository(canWrite: true);
      ds.shouldFail = true;

      await expectLater(repo.saveLabour(_labour()), throwsA(isA<StateError>()));
      expect(repo.labour, isEmpty);
    });

    test('an EDIT is rolled back when the write fails', () async {
      final (repo, ds) = await _buildSeededRepo();
      expect(repo.labourById('lab1')?.name, 'Bob');

      ds.shouldFail = true;
      await expectLater(
        repo.saveLabour(_labour(name: 'Changed')),
        throwsA(isA<StateError>()),
      );

      expect(repo.labourById('lab1')?.name, 'Bob');
      expect(repo.labour.length, 1);
    });
  });

  // ── updateLoad ───────────────────────────────────────────────────────────

  // Checked through what the user sees: the call throws, nothing notifies, and
  // reading the load by id (the server's state, here the failing data
  // source's) still gives the OLD values.
  group('createLoad / updateLoad / deleteLoad — failing data source', () {
    Future<LoadEntry> seededLoad(
      QuarryRepository repo,
      FailingDataSource ds,
    ) async =>
        (await repo.fetchLoad((await ds.readLoads()).first['id'] as String))!;

    test(
      'a failed CREATE throws, notifies nothing and stores nothing',
      () async {
        final (repo, ds) = await buildFailingRepository(canWrite: true);
        var notified = 0;
        repo.addListener(() => notified++);
        ds.shouldFail = true;

        await expectLater(
          repo.createLoad(
            customerId: 'c1',
            truckId: 't1',
            productId: 'p1',
            driverName: '',
            driverPhone: '',
            quantity: 10,
            unit: 'truckLoad',
            rate: 100,
            totalAmount: 1000,
            paymentStatus: PaymentStatus.credit,
            paymentMethod: PaymentMethod.cash,
            paidAmount: 0,
          ),
          throwsA(isA<StateError>()),
        );

        expect(notified, 0);
        expect(await ds.readLoads(), isEmpty, reason: 'the server has no load');
      },
    );

    test(
      'a failed UPDATE throws, notifies nothing and keeps the old values',
      () async {
        final (repo, ds) = await _buildSeededRepo();
        final original = await seededLoad(repo, ds);
        expect(original.totalAmount, 1000);
        var notified = 0;
        repo.addListener(() => notified++);

        ds.shouldFail = true;
        await expectLater(
          repo.updateLoad(
            original.copyWith(totalAmount: 9999.0, notes: 'Edited'),
          ),
          throwsA(isA<StateError>()),
        );

        expect(notified, 0);
        final reread = (await repo.fetchLoad(original.id))!;
        expect(
          reread.totalAmount,
          1000,
          reason: 'the old total is still stored',
        );
        expect(reread.notes, original.notes);
        expect(reread.challanNumber, original.challanNumber);
      },
    );

    test(
      'a failed DELETE throws, notifies nothing and keeps the load',
      () async {
        final (repo, ds) = await _buildSeededRepo();
        final original = await seededLoad(repo, ds);
        var notified = 0;
        repo.addListener(() => notified++);

        ds.shouldFail = true;
        await expectLater(
          repo.deleteLoad(original.id),
          throwsA(isA<StateError>()),
        );

        expect(notified, 0);
        expect(await repo.fetchLoad(original.id), isNotNull);
        expect(await ds.readLoads(), hasLength(1));
      },
    );

    test('a confirmed edit is visible by id and notifies once', () async {
      final (repo, ds) = await _buildSeededRepo();
      final original = await seededLoad(repo, ds);
      var notified = 0;
      repo.addListener(() => notified++);

      await repo.updateLoad(original.copyWith(totalAmount: 1500.0));

      expect(notified, 1);
      expect((await repo.fetchLoad(original.id))!.totalAmount, 1500);
      expect(await ds.readLoads(), hasLength(1), reason: 'an edit never adds');
    });
  });

  // ── recordPayment / deletePayment ────────────────────────────────────────
  // Checked through the server's state: the payments the data source holds for
  // the load (by id) and the load read back by id.
  group('recordPayment / deletePayment — failing data source', () {
    Payment payment(String loadId, {String id = 'pay1', double amount = 400}) =>
        Payment(
          id: id,
          customerId: 'c1',
          loadId: loadId,
          amount: amount,
          method: PaymentMethod.cash,
          paidAt: _now,
        );

    test(
      'a failed RECORD throws, notifies nothing and stores nothing',
      () async {
        final (repo, ds) = await _buildSeededRepo();
        final loadId = (await ds.readLoads()).first['id'] as String;
        var notified = 0;
        repo.addListener(() => notified++);

        ds.shouldFail = true;
        await expectLater(
          repo.recordPayment(payment(loadId)),
          throwsA(isA<StateError>()),
        );

        expect(notified, 0);
        expect(await ds.readPayments(), isEmpty);
        expect((await repo.fetchLoad(loadId))!.paidAmount, 0);
      },
    );

    test(
      'a failed DELETE throws, notifies nothing and keeps the payment',
      () async {
        final (repo, ds) = await _buildSeededRepo();
        final loadId = (await ds.readLoads()).first['id'] as String;
        await repo.recordPayment(payment(loadId));
        var notified = 0;
        repo.addListener(() => notified++);

        ds.shouldFail = true;
        await expectLater(
          repo.deletePayment('pay1'),
          throwsA(isA<StateError>()),
        );

        expect(notified, 0);
        expect(
          (await ds.readPayments()).map((p) => p['id']),
          ['pay1'],
          reason: 'the server still has the payment',
        );
      },
    );

    test(
      'deleting a payment the server no longer has gives its own error, once',
      () async {
        final (repo, ds) = await _buildSeededRepo();
        final loadId = (await ds.readLoads()).first['id'] as String;
        await repo.recordPayment(payment(loadId));
        await repo.deletePayment('pay1');
        var notified = 0;
        repo.addListener(() => notified++);

        Object? caught;
        try {
          await repo.deletePayment('pay1');
        } catch (e) {
          caught = e;
        }

        expect(caught, isA<StateError>());
        expect(
          (caught as StateError).message,
          'Payment not found in this quarry, or already deleted',
        );
        expect(notified, 0);
        expect(await ds.readPayments(), isEmpty);
      },
    );
  });

  // ── Listener is not notified on failure ───────────────────────────────────

  test('failed save does not notify listeners', () async {
    final (repo, ds) = await buildFailingRepository(canWrite: true);
    int notifyCount = 0;
    repo.addListener(() => notifyCount++);

    ds.shouldFail = true;
    try {
      await repo.createExpense(_expense());
    } catch (_) {
      // expected
    }

    expect(
      notifyCount,
      0,
      reason: 'no listener should be called when the write fails',
    );
    repo.removeListener(() {});
  });

  // ── Padhaar-specific: quantity and rate survive a successful save ─────────

  test(
    'createExpense with Padhaar: quantity and rate survive round-trip',
    () async {
      final (repo, _) = await buildFailingRepository(canWrite: true);
      final e = Expense(
        id: 'e2',
        category: ExpenseCategory.padhaar,
        amount: 1000,
        quantity: 5,
        rate: 200,
        spentAt: _now,
        createdAt: _now,
      );
      await repo.createExpense(e);
      final saved = (await repo.fetchExpense('e2'))!;
      expect(saved.quantity, 5);
      expect(saved.rate, 200);
      expect(saved.amount, 1000);
    },
  );

  // ── Failed refresh leaves lists unchanged ────────────────────────────────

  group('refresh — failing data source', () {
    test('a failing refresh throws and leaves all lists unchanged', () async {
      final (repo, ds) = await _buildSeededRepo();

      // Make ALL operations fail — including reads, so refresh() throws.
      final failDs = FailingReadDataSource(ds);
      final repo2 = QuarryRepository(failDs, canWrite: true);
      failDs.shouldFailReads = false;
      await repo2.init();
      // Now make reads fail so refresh() throws.
      failDs.shouldFailReads = true;

      int notifyCount = 0;
      repo2.addListener(() => notifyCount++);

      await expectLater(
        repo2.refresh(),
        throwsA(isA<StateError>()),
        reason: 'refresh should propagate the data source error',
      );

      // Lists must be unchanged (still populated from the successful init).
      expect(
        repo2.customers.length,
        greaterThan(0),
        reason: 'customers must not be cleared by a failed refresh',
      );
      expect(
        notifyCount,
        0,
        reason: 'listeners must not be called when refresh fails',
      );

      repo2.dispose();
    });

    test('a successful refresh does notify listeners', () async {
      final (repo, _) = await _buildSeededRepo();
      int notifyCount = 0;
      repo.addListener(() => notifyCount++);
      await repo.refresh();
      expect(notifyCount, greaterThan(0));
      repo.removeListener(() {});
    });
  });
}

// ── FailingReadDataSource ─────────────────────────────────────────────────────

class FailingReadDataSource implements QuarryDataSource {
  FailingReadDataSource(this._inner);

  final FailingDataSource _inner;
  bool shouldFailReads = false;

  void _checkRead() {
    if (shouldFailReads) throw StateError('simulated read failure');
  }

  @override
  Future<void> initialize() async {}

  @override
  Future<List<Map<String, dynamic>>> readProducts() async {
    _checkRead();
    return _inner.readProducts();
  }

  @override
  Future<List<Map<String, dynamic>>> readCustomers() async {
    _checkRead();
    return _inner.readCustomers();
  }

  @override
  Future<List<Map<String, dynamic>>> readTrucks() async {
    _checkRead();
    return _inner.readTrucks();
  }

  @override
  Future<List<Map<String, dynamic>>> readLoads() async {
    _checkRead();
    return _inner.readLoads();
  }

  @override
  Future<List<Map<String, dynamic>>> readPayments() async {
    _checkRead();
    return _inner.readPayments();
  }

  @override
  Future<List<Map<String, dynamic>>> readExpenses() async {
    _checkRead();
    return _inner.readExpenses();
  }

  @override
  Future<List<Map<String, dynamic>>> readLabour() async {
    _checkRead();
    return _inner.readLabour();
  }

  // All writes, scalars, and server ops delegate to inner unchanged.
  @override
  Future<void> writeProducts(List<Map<String, dynamic>> v) =>
      _inner.writeProducts(v);
  @override
  Future<void> writeCustomers(List<Map<String, dynamic>> v) =>
      _inner.writeCustomers(v);
  @override
  Future<void> writeTrucks(List<Map<String, dynamic>> v) =>
      _inner.writeTrucks(v);
  @override
  Future<void> writeLoads(List<Map<String, dynamic>> v) => _inner.writeLoads(v);
  @override
  Future<void> writePayments(List<Map<String, dynamic>> v) =>
      _inner.writePayments(v);
  @override
  Future<void> writeExpenses(List<Map<String, dynamic>> v) =>
      _inner.writeExpenses(v);
  @override
  Future<void> writeLabour(List<Map<String, dynamic>> v) =>
      _inner.writeLabour(v);
  @override
  Future<bool> getSeeded() => _inner.getSeeded();
  @override
  Future<void> setSeeded(bool v) => _inner.setSeeded(v);
  @override
  Future<bool> getDemoPurged() => _inner.getDemoPurged();
  @override
  Future<void> setDemoPurged(bool v) => _inner.setDemoPurged(v);
  @override
  Future<int> getChallanSeq() => _inner.getChallanSeq();
  @override
  Future<void> setChallanSeq(int v) => _inner.setChallanSeq(v);
  @override
  Future<Map<String, dynamic>> createLoad(Map<String, dynamic> input) =>
      _inner.createLoad(input);
  @override
  Future<Map<String, dynamic>> recordPayment(Map<String, dynamic> input) =>
      _inner.recordPayment(input);
  @override
  Future<Map<String, dynamic>?> fetchLoad(String id) => _inner.fetchLoad(id);
  @override
  Future<Map<String, dynamic>> softDeletePayment(String id) =>
      _inner.softDeletePayment(id);
  @override
  Future<Map<String, dynamic>> updateLoad(Map<String, dynamic> row) =>
      _inner.updateLoad(row);
  @override
  Future<Map<String, dynamic>> recordLabourPayment(
    Map<String, dynamic> input,
  ) => _inner.recordLabourPayment(input);
  @override
  Future<void> deleteLabourPayment(String labourId, String paymentId) =>
      _inner.deleteLabourPayment(labourId, paymentId);
  @override
  Future<Map<String, dynamic>> saveLabourWorker(Map<String, dynamic> input) =>
      _inner.saveLabourWorker(input);
  @override
  Future<List<Map<String, dynamic>>> readLabourPayrollSummary(
    String asOf,
  ) async {
    _checkRead();
    return _inner.readLabourPayrollSummary(asOf);
  }

  @override
  Future<List<Map<String, dynamic>>> readLabourAttendanceMonth({
    required String labourId,
    required String month,
  }) async {
    _checkRead();
    return _inner.readLabourAttendanceMonth(labourId: labourId, month: month);
  }

  @override
  Future<List<Map<String, dynamic>>> readLabourWageLedgerPage({
    required String labourId,
    required String asOf,
    required int offset,
    required int limit,
  }) async {
    _checkRead();
    return _inner.readLabourWageLedgerPage(
      labourId: labourId,
      asOf: asOf,
      offset: offset,
      limit: limit,
    );
  }

  @override
  Future<Map<String, dynamic>> countLabourHistory(String labourId) async {
    _checkRead();
    return _inner.countLabourHistory(labourId);
  }

  @override
  Future<Map<String, dynamic>?> setLabourAttendance({
    required String labourId,
    required String date,
    required String? status,
  }) => _inner.setLabourAttendance(
    labourId: labourId,
    date: date,
    status: status,
  );
  @override
  Future<Map<String, dynamic>> logLabourOvertime(Map<String, dynamic> input) =>
      _inner.logLabourOvertime(input);
  @override
  Future<Map<String, dynamic>> deleteLabourOvertime(String id) =>
      _inner.deleteLabourOvertime(id);
  @override
  Future<Map<String, dynamic>> restoreLabourOvertime(String id) =>
      _inner.restoreLabourOvertime(id);
  @override
  Future<Map<String, dynamic>> recordLabourAdvance(
    Map<String, dynamic> input,
  ) => _inner.recordLabourAdvance(input);
  @override
  Future<Map<String, dynamic>> deleteLabourAdvance(String id) =>
      _inner.deleteLabourAdvance(id);
  @override
  Future<Map<String, dynamic>> restoreLabourAdvance(String id) =>
      _inner.restoreLabourAdvance(id);
  @override
  Future<Map<String, dynamic>> payLabourWages(Map<String, dynamic> input) =>
      _inner.payLabourWages(input);
  @override
  Future<List<Map<String, dynamic>>> readSalaryPaymentsPage({
    required String labourId,
    required int offset,
    required int limit,
  }) async {
    _checkRead();
    return _inner.readSalaryPaymentsPage(
      labourId: labourId,
      offset: offset,
      limit: limit,
    );
  }

  @override
  Future<List<Map<String, dynamic>>> recentlyDeleted() =>
      _inner.recentlyDeleted();
  @override
  Future<void> restore(String entity, String id) => _inner.restore(entity, id);
  @override
  Future<List<Map<String, dynamic>>> readAuditLog({
    required int limit,
    required int offset,
    List<String>? tableNames,
    String? actorId,
    String? action,
    DateTime? from,
    DateTime? to,
  }) => _inner.readAuditLog(
    limit: limit,
    offset: offset,
    tableNames: tableNames,
    actorId: actorId,
    action: action,
    from: from,
    to: to,
  );
  @override
  Future<void> softDelete(QuarryCollection collection, String id) =>
      _inner.softDelete(collection, id);

  @override
  Future<Map<String, dynamic>?> readDailySummary(String isoDay) =>
      _inner.readDailySummary(isoDay);
  @override
  Future<List<Map<String, dynamic>>> readProductBreakdown(String isoDay) =>
      _inner.readProductBreakdown(isoDay);
  @override
  Future<List<Map<String, dynamic>>> readSalesTrend(int days) =>
      _inner.readSalesTrend(days);
  @override
  Future<Map<String, dynamic>> readDashboardTotals() =>
      _inner.readDashboardTotals();
  @override
  Future<List<Map<String, dynamic>>> readCustomerBalances() =>
      _inner.readCustomerBalances();
  @override
  Future<DailyReport> readDailyReportRange(ReportRange range) =>
      _inner.readDailyReportRange(range);
  @override
  Future<ProductReport> readProductReportRange(ReportRange range) =>
      _inner.readProductReportRange(range);
  @override
  Future<List<Map<String, dynamic>>> readLoadsPage({
    required int offset,
    required int limit,
    String? customerId,
    String? productId,
    String? truckId,
    String? paymentStatus,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) => _inner.readLoadsPage(
    offset: offset,
    limit: limit,
    customerId: customerId,
    productId: productId,
    truckId: truckId,
    paymentStatus: paymentStatus,
    dateFrom: dateFrom,
    dateTo: dateTo,
    searchQuery: searchQuery,
  );

  @override
  Future<Map<String, dynamic>> readLoadsSummary({
    String? customerId,
    String? productId,
    String? truckId,
    String? paymentStatus,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) => _inner.readLoadsSummary(
    customerId: customerId,
    productId: productId,
    truckId: truckId,
    paymentStatus: paymentStatus,
    dateFrom: dateFrom,
    dateTo: dateTo,
    searchQuery: searchQuery,
  );

  @override
  Future<List<Map<String, dynamic>>> readUnpaidLoadsPage({
    required String customerId,
    required int offset,
    required int limit,
  }) => _inner.readUnpaidLoadsPage(
    customerId: customerId,
    offset: offset,
    limit: limit,
  );

  @override
  Future<List<Map<String, dynamic>>> readLoadPaymentsPage({
    required String loadId,
    required int offset,
    required int limit,
  }) =>
      _inner.readLoadPaymentsPage(loadId: loadId, offset: offset, limit: limit);

  @override
  Future<List<Map<String, dynamic>>> readPaymentsPage({
    required int offset,
    required int limit,
    String? customerId,
    String? method,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
    List<String>? searchCustomerIds,
  }) => _inner.readPaymentsPage(
    offset: offset,
    limit: limit,
    customerId: customerId,
    method: method,
    dateFrom: dateFrom,
    dateTo: dateTo,
    searchQuery: searchQuery,
    searchCustomerIds: searchCustomerIds,
  );

  @override
  Future<List<Map<String, dynamic>>> readExpensesPage({
    required int offset,
    required int limit,
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
    String? truckId,
  }) => _inner.readExpensesPage(
    offset: offset,
    limit: limit,
    category: category,
    dateFrom: dateFrom,
    dateTo: dateTo,
    searchQuery: searchQuery,
    truckId: truckId,
  );

  @override
  Future<List<Map<String, dynamic>>> readCustomerLedgerPage({
    required String customerId,
    required int offset,
    required int limit,
    String? type,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) => _inner.readCustomerLedgerPage(
    customerId: customerId,
    offset: offset,
    limit: limit,
    type: type,
    dateFrom: dateFrom,
    dateTo: dateTo,
  );

  @override
  Future<Map<String, dynamic>?> readCustomerBalance(String customerId) =>
      _inner.readCustomerBalance(customerId);

  @override
  Future<List<TruckStats>> readTruckStats() => _inner.readTruckStats();

  @override
  Future<List<TruckPeriodStats>> readTruckStatsRange(ReportRange range) =>
      _inner.readTruckStatsRange(range);

  @override
  Future<Map<String, dynamic>?> readExpense(String id) =>
      _inner.readExpense(id);

  @override
  Future<Map<String, dynamic>> insertExpense(Map<String, dynamic> row) =>
      _inner.insertExpense(row);

  @override
  Future<Map<String, dynamic>> updateExpense(Map<String, dynamic> row) =>
      _inner.updateExpense(row);

  @override
  Future<String?> uploadBillImage({
    required String expenseId,
    required String devicePath,
  }) => _inner.uploadBillImage(expenseId: expenseId, devicePath: devicePath);

  @override
  Future<String> billImageUrl(String storedPath) =>
      _inner.billImageUrl(storedPath);

  @override
  Future<void> removeBillImage(String storedPath) =>
      _inner.removeBillImage(storedPath);

  @override
  Future<CustomerHistoryCounts> countCustomerHistory(String customerId) =>
      _inner.countCustomerHistory(customerId);

  @override
  Future<ExportChunk> readExportChunk(
    QuarryCollection collection, {
    ExportCursor? cursor,
    required int limit,
  }) => _inner.readExportChunk(collection, cursor: cursor, limit: limit);

  @override
  Future<int> countCollection(QuarryCollection collection) =>
      _inner.countCollection(collection);

  @override
  Future<Map<String, dynamic>> readExpensesSummary({
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) => _inner.readExpensesSummary(
    category: category,
    dateFrom: dateFrom,
    dateTo: dateTo,
    searchQuery: searchQuery,
  );

  @override
  Future<Map<String, dynamic>> readPaymentsSummary({
    String? customerId,
    String? method,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
    List<String>? searchCustomerIds,
  }) => _inner.readPaymentsSummary(
    customerId: customerId,
    method: method,
    dateFrom: dateFrom,
    dateTo: dateTo,
    searchQuery: searchQuery,
    searchCustomerIds: searchCustomerIds,
  );
}
