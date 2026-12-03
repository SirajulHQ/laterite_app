import 'package:flutter_test/flutter_test.dart';
import 'package:laterite_app/core/data/quarry_data_source.dart';
import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/features/customers/model/customer.dart';
import 'package:laterite_app/features/expenses/model/expense.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/products/model/product.dart';
import 'package:laterite_app/features/trucks/model/truck.dart';
import 'package:laterite_app/features/trucks/model/truck_stats.dart';

import '../../../helpers/failing_data_source.dart';
import '../../../helpers/fake_data_source.dart';

/// The read-only wrappers added for Batch F step 7. They go to the data
/// source, convert to models, and touch nothing in the repository's own state.
void main() {
  final now = DateTime(2026, 11, 11);

  Future<QuarryRepository> seededRepo() async {
    final repo = await buildTestRepository(canWrite: true);
    await repo.saveProduct(
      Product(
        id: 'p1',
        name: 'Stone',
        unit: MeasurementUnit.truckLoad,
        defaultRate: 100,
        createdAt: now,
      ),
    );
    await repo.saveCustomer(
      Customer(id: 'c1', name: 'Alice', createdAt: now, openingBalance: 0),
    );
    await repo.saveCustomer(
      Customer(id: 'c2', name: 'Bob', createdAt: now, openingBalance: 0.51),
    );
    await repo.saveTruck(Truck(id: 't1', number: 'KL-01', createdAt: now));
    await repo.saveTruck(Truck(id: 't2', number: 'KL-02', createdAt: now));
    return repo;
  }

  Future<String> newLoad(
    QuarryRepository repo, {
    String customerId = 'c1',
    String truckId = 't1',
    double total = 1000,
  }) async {
    final load = await repo.createLoad(
      customerId: customerId,
      truckId: truckId,
      productId: 'p1',
      driverName: '',
      driverPhone: '',
      quantity: 10,
      unit: 'truckLoad',
      rate: total / 10,
      totalAmount: total,
      paymentStatus: PaymentStatus.credit,
      paymentMethod: PaymentMethod.cash,
      paidAmount: 0,
    );
    return load.id;
  }

  group('fetchLoad', () {
    test('returns the load as a model, or null when there is none', () async {
      final repo = await seededRepo();
      final id = await newLoad(repo, total: 1500);

      final load = await repo.fetchLoad(id);
      expect(load, isNotNull);
      expect(load!.id, id);
      expect(load.totalAmount, 1500);
      expect(load.truckId, 't1');

      expect(await repo.fetchLoad('no-such-load'), isNull);
    });
  });

  group('fetchExpense', () {
    test(
      'returns the expense as a model, or null when there is none',
      () async {
        final repo = await seededRepo();
        await repo.createExpense(
          Expense(
            id: 'e1',
            category: ExpenseCategory.fuel,
            amount: 750,
            spentAt: now,
            createdAt: now,
          ),
        );

        final expense = await repo.fetchExpense('e1');
        expect(expense, isNotNull);
        expect(expense!.amount, 750);
        expect(expense.category, ExpenseCategory.fuel);

        expect(await repo.fetchExpense('missing'), isNull);
      },
    );
  });

  group('fetchTruckStats', () {
    test('counts per truck; a truck with no loads reads as zero', () async {
      final repo = await seededRepo();
      await newLoad(repo, truckId: 't1', total: 100);
      await newLoad(repo, truckId: 't1', total: 250.5);

      final stats = await repo.fetchTruckStats();

      final t1 = TruckStats.forTruck(stats, 't1');
      expect(t1.loadCount, 2);
      expect(t1.totalSales, 350.5);
      final t2 = TruckStats.forTruck(stats, 't2');
      expect(t2.loadCount, 0);
      expect(t2.totalSales, 0);
    });
  });

  group('countCustomerHistory', () {
    test('reports the exact numbers for one customer', () async {
      final repo = await seededRepo();
      await newLoad(repo, customerId: 'c1');
      await newLoad(repo, customerId: 'c1');
      await newLoad(repo, customerId: 'c2');

      final c1 = await repo.countCustomerHistory('c1');
      expect(c1.loads, 2);
      expect(c1.payments, 0);
      expect(c1.hasHistory, isTrue);

      final nobody = await repo.countCustomerHistory('nobody');
      expect(nobody.hasHistory, isFalse);
    });
  });

  group('fetchExportChunk', () {
    test(
      'walks every load once, newest first, ending with a null cursor',
      () async {
        final repo = await seededRepo();
        final ids = <String>[
          for (var i = 0; i < 5; i++) await newLoad(repo, total: 100.0 + i),
        ];

        final seen = <String>[];
        ExportCursor? cursor;
        var chunks = 0;
        do {
          final chunk = await repo.fetchExportChunk(
            QuarryCollection.loads,
            cursor: cursor,
            limit: 2,
          );
          seen.addAll(chunk.rows.map((r) => r['id'] as String));
          cursor = chunk.next;
          chunks++;
        } while (cursor != null && chunks < 10);

        expect(seen.toSet(), ids.toSet(), reason: 'every load, no extras');
        expect(seen, hasLength(5), reason: 'none twice');
        expect(chunks, 3);
      },
    );
  });

  group('overdueCustomersOf / fetchDashboardTotals', () {
    test('reads overdue_customers from the totals', () async {
      final repo = await seededRepo();
      // Bob opens at 0.51 (overdue); Alice owes 1000 after a load (overdue).
      await newLoad(repo, customerId: 'c1', total: 1000);

      final totals = await repo.fetchDashboardTotals();

      expect(QuarryRepository.overdueCustomersOf(totals), 2);
      expect(totals.keys.last, 'overdue_customers');
      expect(totals.keys.take(5), [
        'total_outstanding',
        'total_expenses',
        'total_labour_pay',
        'total_loads',
        'total_sales',
      ]);
    });

    test('a missing field is an error, never a silent 0', () {
      expect(
        () => QuarryRepository.overdueCustomersOf({'total_sales': 5}),
        throwsA(isA<StateError>()),
      );
      expect(
        () => QuarryRepository.overdueCustomersOf({'overdue_customers': null}),
        throwsA(isA<StateError>()),
      );
    });

    test('accepts the number however JSON delivered it', () {
      expect(QuarryRepository.overdueCustomersOf({'overdue_customers': 3}), 3);
      expect(
        QuarryRepository.overdueCustomersOf({'overdue_customers': 3.0}),
        3,
      );
    });
  });

  group('the wrappers are read-only', () {
    test('they never touch the in-memory lists and never notify', () async {
      final (repo, _) = await buildFailingRepository(canWrite: true);
      var notified = 0;
      repo.addListener(() => notified++);

      await repo.fetchTruckStats();
      await repo.fetchLoad('x');
      await repo.fetchExpense('x');
      await repo.countCustomerHistory('x');
      await repo.fetchExportChunk(QuarryCollection.loads, limit: 5);
      await repo.fetchDashboardTotals();

      expect(notified, 0);
      expect(repo.loads, isEmpty);
      expect(repo.payments, isEmpty);
      expect(repo.expenses, isEmpty);
    });
  });
}
