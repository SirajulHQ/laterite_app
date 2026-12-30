import 'package:flutter_test/flutter_test.dart';
import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/core/data/quarry_data_source.dart';
import 'package:quarry_manager/features/reports/model/report_range.dart';
import 'package:quarry_manager/features/trucks/model/truck_period_stats.dart';
import 'package:quarry_manager/features/trucks/model/truck_stats.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Contract tests for [LocalDataSource] reads matching Supabase semantics.
void main() {
  late LocalDataSource ds;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ds = LocalDataSource(await LocalStore.create());
  });

  Map<String, dynamic> load(
    String id, {
    String customerId = 'c1',
    String truckId = 't1',
    double quantity = 1,
    String unit = 'truckLoad',
    double total = 100,
    String status = 'credit',
    double paid = 0,
    String at = '2026-04-01T06:00:00.000000',
  }) => {
    'id': id,
    'customerId': customerId,
    'truckId': truckId,
    'productId': 'p1',
    'driverName': '',
    'driverPhone': '',
    'quantity': quantity,
    'unit': unit,
    'rate': total,
    'totalAmount': total,
    'paymentStatus': status,
    'paymentMethod': 'cash',
    'paidAmount': paid,
    'notes': '',
    'loadedAt': at,
    'challanNumber': 'LQ-2026-$id',
  };

  Map<String, dynamic> payment(
    String id, {
    String customerId = 'c1',
    String loadId = '',
    double amount = 10,
    String at = '2026-04-01T06:00:00.000000',
  }) => {
    'id': id,
    'customerId': customerId,
    'loadId': loadId,
    'amount': amount,
    'method': 'cash',
    'reference': '',
    'notes': '',
    'paidAt': at,
  };

  Map<String, dynamic> expense(
    String id, {
    String at = '2026-04-01T06:00:00.000000',
  }) => {
    'id': id,
    'category': 'fuel',
    'title': '',
    'amount': 50,
    'hours': 0,
    'hourlyRate': 0,
    'notes': '',
    'billImagePath': '',
    'spentAt': at,
    'createdAt': at,
    'labourId': '',
    'otHours': 0,
    'quantity': null,
    'rate': null,
  };

  Map<String, dynamic> customer(String id, double opening) => {
    'id': id,
    'name': 'Customer $id',
    'phone': '',
    'address': '',
    'company': '',
    'gstNumber': '',
    'openingBalance': opening,
    'createdAt': '2026-01-01T00:00:00.000000',
  };

  group('readUnpaidLoadsPage', () {
    test(
      'returns only this customer\'s credit/partial loads, paged newest first',
      () async {
        await ds.writeLoads([
          load('old-credit', at: '2026-04-01T06:00:00.000000'),
          load(
            'partial',
            status: 'partial',
            paid: 25,
            at: '2026-04-03T06:00:00.000000',
          ),
          load('paid', status: 'paid', paid: 100),
          load('other', customerId: 'c2', at: '2026-04-04T06:00:00.000000'),
          load('new-credit', at: '2026-04-05T06:00:00.000000'),
        ]);

        final first = await ds.readUnpaidLoadsPage(
          customerId: 'c1',
          offset: 0,
          limit: 2,
        );
        expect(first.map((row) => row['id']), [
          'new-credit',
          'partial',
          'old-credit',
        ]);
        expect(first, hasLength(3), reason: 'two rows plus sentinel');

        final second = await ds.readUnpaidLoadsPage(
          customerId: 'c1',
          offset: 2,
          limit: 2,
        );
        expect(second.map((row) => row['id']), ['old-credit']);
      },
    );
  });

  group('readLoadPaymentsPage', () {
    test('filters, orders, and returns the limit plus one sentinel', () async {
      const oldest = '2026-04-01T06:00:00.000000';
      const tied = '2026-04-02T06:00:00.000000';
      const newest = '2026-04-03T06:00:00.000000';
      await ds.writePayments([
        payment('old-a', loadId: 'load-1', at: oldest),
        payment('tie-a', loadId: 'load-1', at: tied),
        payment('tie-z', loadId: 'load-1', at: tied),
        payment('newest', loadId: 'load-1', at: newest),
        payment('old-z', loadId: 'load-1', at: oldest),
        payment('other-load', loadId: 'load-2', at: newest),
        payment('general', at: newest),
      ]);

      final first = await ds.readLoadPaymentsPage(
        loadId: 'load-1',
        offset: 0,
        limit: 2,
      );
      expect(first.map((row) => row['id']), ['newest', 'tie-z', 'tie-a']);
      expect(first, hasLength(3), reason: 'two rows plus the sentinel');

      final second = await ds.readLoadPaymentsPage(
        loadId: 'load-1',
        offset: 2,
        limit: 2,
      );
      expect(second.map((row) => row['id']), ['tie-a', 'old-z', 'old-a']);
      expect(second, hasLength(3), reason: 'offset starts at the third row');
    });

    test('returns empty for an empty store or a missing load', () async {
      expect(
        await ds.readLoadPaymentsPage(loadId: 'missing', offset: 0, limit: 20),
        isEmpty,
      );

      await ds.writePayments([
        payment('other-load', loadId: 'load-2'),
        payment('general'),
      ]);
      expect(
        await ds.readLoadPaymentsPage(loadId: 'missing', offset: 0, limit: 20),
        isEmpty,
      );
    });
  });

  group('readLoadsPage truckId', () {
    test('returns only that truck\'s loads, newest first', () async {
      await ds.writeLoads([
        load('a', truckId: 't1', at: '2026-04-01T06:00:00.000000'),
        load('b', truckId: 't2', at: '2026-04-02T06:00:00.000000'),
        load('c', truckId: 't1', at: '2026-04-03T06:00:00.000000'),
      ]);

      final rows = await ds.readLoadsPage(offset: 0, limit: 10, truckId: 't1');
      expect(rows.map((r) => r['id']), ['c', 'a']);

      final none = await ds.readLoadsPage(offset: 0, limit: 10, truckId: 'zz');
      expect(none, isEmpty);

      final all = await ds.readLoadsPage(offset: 0, limit: 10);
      expect(all, hasLength(3), reason: 'no truckId means no filter');
    });
  });

  group('readLoadsSummary quantity_unit', () {
    test('returns the sole unit with the quantity total', () async {
      await ds.writeLoads([load('a', quantity: 1.5), load('b', quantity: 2.5)]);

      final summary = await ds.readLoadsSummary();

      expect(summary['total_quantity'], 4);
      expect(summary['quantity_unit'], 'truckLoad');
    });

    test('returns null when the filtered loads mix units', () async {
      await ds.writeLoads([
        load('a', quantity: 1, unit: 'truckLoad'),
        load('b', quantity: 2, unit: 'tonnes'),
      ]);

      final summary = await ds.readLoadsSummary();

      expect(summary['total_quantity'], 3);
      expect(summary['quantity_unit'], isNull);
    });
  });

  group('readTruckStats', () {
    test(
      'counts and sums per truck; a truck with no loads has no entry',
      () async {
        await ds.writeLoads([
          load('a', truckId: 't1', total: 100),
          load('b', truckId: 't1', total: 250.5),
          load('c', truckId: 't2', total: 9000),
        ]);

        final stats = await ds.readTruckStats();

        expect(stats.map((s) => s.truckId).toSet(), {'t1', 't2'});
        final t1 = TruckStats.forTruck(stats, 't1');
        expect(t1.loadCount, 2);
        expect(t1.totalSales, 350.5);
        expect(TruckStats.forTruck(stats, 't2').loadCount, 1);

        final empty = TruckStats.forTruck(stats, 't3-no-loads');
        expect(empty.loadCount, 0);
        expect(empty.totalSales, 0);
      },
    );

    test('no loads at all is an empty list', () async {
      expect(await ds.readTruckStats(), isEmpty);
    });
  });

  // ── truck_stats_range (0048) and the truck expenses filter (0047) ───────

  group('readTruckStatsRange', () {
    final april = ReportRange.custom(
      DateTime(2026, 4, 1),
      DateTime(2026, 4, 30),
    );

    test('per truck: trips, earnings, quantity, unit and linked expenses in '
        'the IST range only', () async {
      await ds.writeLoads([
        load('a', truckId: 't1', total: 100, quantity: 2, unit: 'tonnes'),
        load('b', truckId: 't1', total: 250.5, quantity: 3.5, unit: 'tonnes'),
        load('c', truckId: 't2', total: 900, unit: 'truckLoad'),
        load('d', truckId: 't2', total: 50, unit: 'tonnes'),
        // 23:59 on 31 March in IST, outside April.
        load('e', truckId: 't1', total: 7777, at: '2026-03-31T23:59:00+05:30'),
      ]);
      await ds.writeExpenses([
        {...expense('x1'), 'truckId': 't1', 'amount': 400},
        {...expense('x2'), 'truckId': 't3', 'amount': 60},
        {...expense('x3'), 'truckId': '', 'amount': 999},
        {
          ...expense('x4', at: '2026-05-01T00:00:00'),
          'truckId': 't1',
          'amount': 888,
        },
      ]);

      final stats = await ds.readTruckStatsRange(april);

      expect(stats.map((s) => s.truckId), ['t1', 't2', 't3']);
      final t1 = TruckPeriodStats.forTruck(stats, 't1');
      expect(t1.tripCount, 2);
      expect(t1.earnings, 350.5);
      expect(t1.quantity, 5.5);
      expect(t1.quantityUnit, 'tonnes');
      expect(t1.expenseTotal, 400);
      final t2 = TruckPeriodStats.forTruck(stats, 't2');
      expect(t2.quantityUnit, 'mixed');
      expect(t2.expenseTotal, 0);
      final t3 = TruckPeriodStats.forTruck(stats, 't3');
      expect(t3.tripCount, 0, reason: 'expenses only');
      expect(t3.quantityUnit, isNull);
      expect(t3.expenseTotal, 60);
    });

    test('a range over 31 days is refused, as on the server', () async {
      await expectLater(
        ds.readTruckStatsRange(
          ReportRange.custom(DateTime(2026, 3, 1), DateTime(2026, 4, 30)),
        ),
        throwsA(isA<StateError>()),
      );
    });

    test('readExpensesPage narrows to one truck', () async {
      await ds.writeExpenses([
        {...expense('x1'), 'truckId': 't1'},
        {...expense('x2'), 'truckId': 't2'},
        expense('x3'),
      ]);

      final rows = await ds.readExpensesPage(
        offset: 0,
        limit: 10,
        truckId: 't1',
      );
      expect(rows.map((r) => r['id']), ['x1']);
      expect(
        await ds.readExpensesPage(offset: 0, limit: 10),
        hasLength(3),
        reason: 'no truck filter is every expense',
      );
    });
  });

  group('readExpense / fetchLoad by id', () {
    test('readExpense returns the row, or null when there is none', () async {
      await ds.writeExpenses([expense('e1'), expense('e2')]);
      expect((await ds.readExpense('e2'))!['id'], 'e2');
      expect(await ds.readExpense('missing'), isNull);
    });

    test('fetchLoad returns the row, or null when there is none', () async {
      await ds.writeLoads([load('l1')]);
      expect((await ds.fetchLoad('l1'))!['id'], 'l1');
      expect(await ds.fetchLoad('missing'), isNull);
    });
  });

  group('countCustomerHistory', () {
    test('counts one customer\'s loads and payments exactly', () async {
      await ds.writeLoads([
        load('l1', customerId: 'c1'),
        load('l2', customerId: 'c1'),
        load('l3', customerId: 'c2'),
      ]);
      await ds.writePayments([
        payment('p1', customerId: 'c1'),
        payment('p2', customerId: 'c2'),
        payment('p3', customerId: 'c2'),
        payment('p4', customerId: 'c2'),
      ]);

      final c1 = await ds.countCustomerHistory('c1');
      expect(c1.loads, 2);
      expect(c1.payments, 1);
      expect(c1.hasHistory, isTrue);

      final c2 = await ds.countCustomerHistory('c2');
      expect(c2.loads, 1);
      expect(c2.payments, 3);
    });

    test('a customer with nothing has zero of each and no history', () async {
      await ds.writeLoads([load('l1', customerId: 'c1')]);
      final none = await ds.countCustomerHistory('nobody');
      expect(none.loads, 0);
      expect(none.payments, 0);
      expect(none.hasHistory, isFalse);
    });
  });

  group('readExportChunk', () {
    const same = '2026-04-01T06:00:00.123456';

    Future<List<String>> walk(QuarryCollection c, int limit) async {
      final ids = <String>[];
      ExportCursor? cursor;
      var guard = 0;
      do {
        final chunk = await ds.readExportChunk(c, cursor: cursor, limit: limit);
        ids.addAll(chunk.rows.map((r) => r['id'] as String));
        cursor = chunk.next;
        expect(++guard, lessThan(50));
      } while (cursor != null);
      return ids;
    }

    test(
      'loads: identical timestamps, every row once, same order as the page read',
      () async {
        await ds.writeLoads([
          for (var i = 0; i < 5; i++) load('l$i', at: same),
          load('newer', at: '2026-04-02T00:00:00.000000'),
        ]);

        final plain = (await ds.readLoadsPage(
          offset: 0,
          limit: 100,
        )).map((r) => r['id'] as String).toList();

        for (final limit in [1, 2, 3, 6, 7]) {
          final ids = await walk(QuarryCollection.loads, limit);
          expect(ids, plain, reason: 'limit $limit');
          expect(ids.toSet(), hasLength(6));
        }
      },
    );

    test('payments and expenses page the same way', () async {
      await ds.writePayments([
        for (var i = 0; i < 5; i++) payment('p$i', at: same),
      ]);
      await ds.writeExpenses([
        for (var i = 0; i < 4; i++) expense('e$i', at: same),
      ]);

      expect(
        await walk(QuarryCollection.payments, 2),
        (await ds.readPaymentsPage(
          offset: 0,
          limit: 100,
        )).map((r) => r['id'] as String).toList(),
      );
      expect(
        await walk(QuarryCollection.expenses, 2),
        (await ds.readExpensesPage(
          offset: 0,
          limit: 100,
        )).map((r) => r['id'] as String).toList(),
      );
    });

    test('an empty collection is one empty final chunk', () async {
      final chunk = await ds.readExportChunk(QuarryCollection.loads, limit: 2);
      expect(chunk.rows, isEmpty);
      expect(chunk.next, isNull);
    });

    test('an exact multiple has no trailing empty chunk', () async {
      await ds.writeLoads([for (var i = 0; i < 4; i++) load('l$i', at: same)]);
      final first = await ds.readExportChunk(QuarryCollection.loads, limit: 2);
      expect(first.rows, hasLength(2));
      expect(first.next, isNotNull);
      final second = await ds.readExportChunk(
        QuarryCollection.loads,
        cursor: first.next,
        limit: 2,
      );
      expect(second.rows, hasLength(2));
      expect(second.next, isNull);
    });

    test('rows come back in the shape the page readers use', () async {
      await ds.writeLoads([load('l1')]);
      final chunk = await ds.readExportChunk(QuarryCollection.loads, limit: 5);
      expect(chunk.rows.single['customerId'], 'c1');
      expect(chunk.rows.single['loadedAt'], '2026-04-01T06:00:00.000000');
    });

    test('other collections and a limit below 1 are refused', () async {
      for (final c in [
        QuarryCollection.products,
        QuarryCollection.customers,
        QuarryCollection.trucks,
        QuarryCollection.labour,
      ]) {
        await expectLater(
          ds.readExportChunk(c, limit: 10),
          throwsA(isA<ArgumentError>()),
        );
      }
      await expectLater(
        ds.readExportChunk(QuarryCollection.loads, limit: 0),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('readDashboardTotals overdue_customers', () {
    test(
      'keeps the five original keys first and adds overdue_customers last',
      () async {
        final totals = await ds.readDashboardTotals();
        expect(totals.keys.toList(), [
          'total_outstanding',
          'total_expenses',
          'total_labour_pay',
          'total_loads',
          'total_sales',
          'overdue_customers',
        ]);
        expect(totals['overdue_customers'], 0);
      },
    );

    test('counts customers owing MORE than 0.5, and only those', () async {
      await ds.writeCustomers([
        customer('exactly-half', 0),
        customer('just-over', 0),
        customer('zero', 0),
        customer('paid-up', 0),
        customer('owes-by-load', 0),
      ]);
      await ds.writeLoads([
        load('half', customerId: 'exactly-half', total: 0.5),
        load('over', customerId: 'just-over', total: 0.51),
        load('paid', customerId: 'paid-up', total: 100),
        load('l1', customerId: 'owes-by-load', total: 200),
      ]);
      await ds.writePayments([
        payment('pp1', customerId: 'paid-up', loadId: 'paid', amount: 100),
      ]);

      final totals = await ds.readDashboardTotals();

      expect(
        totals['overdue_customers'],
        2,
        reason: 'only "just-over" and "owes-by-load"',
      );
    });
  });
}
