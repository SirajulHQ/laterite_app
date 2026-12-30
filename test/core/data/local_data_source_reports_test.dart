import 'package:flutter_test/flutter_test.dart';
import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/core/data/quarry_data_source.dart';
import 'package:quarry_manager/features/reports/model/report_range.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [LocalDataSource] date-range reports: IST day edges, zero-filled days,
/// totals equal to the sum of the days, deleted rows excluded, and
/// credit_outstanding as "unpaid now on loads sold in the period".
void main() {
  late LocalDataSource ds;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ds = LocalDataSource(await LocalStore.create());
  });

  Map<String, dynamic> load(
    String id, {
    String productId = 'p1',
    double quantity = 1,
    double total = 1000,
    double paid = 0,
    String status = 'credit',
    String unit = 'truckLoad',
    required String at,
  }) => {
    'id': id,
    'customerId': 'c1',
    'truckId': 't1',
    'productId': productId,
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
    'challanNumber': 'LQ-$id',
  };

  Map<String, dynamic> payment(
    String id, {
    String method = 'cash',
    double amount = 100,
    required String at,
  }) => {
    'id': id,
    'customerId': 'c1',
    'loadId': '',
    'amount': amount,
    'method': method,
    'reference': '',
    'notes': '',
    'paidAt': at,
  };

  Map<String, dynamic> expense(
    String id, {
    double amount = 50,
    required String at,
  }) => {
    'id': id,
    'category': 'fuel',
    'title': '',
    'amount': amount,
    'hours': 0,
    'hourlyRate': 0,
    'notes': '',
    'spentAt': at,
  };

  ReportRange rangeOf(String from, String to) => ReportRange.custom(
    DateTime.parse('${from}T00:00:00Z'),
    DateTime.parse('${to}T00:00:00Z'),
  );

  group('readDailyReportRange — IST bucketing', () {
    test('18:29 UTC lands on the IST day, 18:31 UTC on the next', () async {
      await ds.writeLoads([
        load('a', total: 1000, at: '2026-12-18T18:29:00Z'),
        load('b', total: 2000, at: '2026-12-18T18:31:00Z'),
      ]);

      final report = await ds.readDailyReportRange(
        rangeOf('2026-12-18', '2026-12-19'),
      );

      expect(report.days, hasLength(2));
      expect(report.days[0].day, DateTime.utc(2026, 12, 18));
      expect(report.days[0].totalLoads, 1);
      expect(report.days[0].totalSales, 1000.0);
      expect(report.days[1].day, DateTime.utc(2026, 12, 19));
      expect(report.days[1].totalLoads, 1);
      expect(report.days[1].totalSales, 2000.0);
    });

    test('a quiet day still produces a zero-filled row', () async {
      await ds.writeLoads([load('a', total: 500, at: '2026-12-11T06:00:00Z')]);

      final report = await ds.readDailyReportRange(
        rangeOf('2026-12-10', '2026-12-12'),
      );

      expect(report.days.map((d) => d.day), [
        DateTime.utc(2026, 12, 10),
        DateTime.utc(2026, 12, 11),
        DateTime.utc(2026, 12, 12),
      ]);
      expect(report.days[0].totalLoads, 0);
      expect(report.days[0].totalSales, 0.0);
      expect(report.days[1].totalSales, 500.0);
      expect(report.days[2].totalLoads, 0);
    });

    test('totals equal the sum of the day rows', () async {
      await ds.writeLoads([
        load('a', total: 1000, at: '2026-12-10T06:00:00Z'),
        load('b', total: 2500, at: '2026-12-11T06:00:00Z'),
      ]);
      await ds.writePayments([
        payment('p1', method: 'cash', amount: 400, at: '2026-12-10T06:00:00Z'),
        payment('p2', method: 'upi', amount: 600, at: '2026-12-11T06:00:00Z'),
      ]);
      await ds.writeExpenses([
        expense('e1', amount: 300, at: '2026-12-11T06:00:00Z'),
      ]);

      final report = await ds.readDailyReportRange(
        rangeOf('2026-12-10', '2026-12-11'),
      );

      double sum(double Function(dynamic d) f) =>
          report.days.fold(0.0, (s, d) => s + f(d));
      expect(report.totals.totalSales, sum((d) => d.totalSales));
      expect(report.totals.totalSales, 3500.0);
      expect(report.totals.totalCollected, 1000.0);
      expect(report.totals.cashCollected, 400.0);
      expect(report.totals.upiCollected, 600.0);
      expect(report.totals.totalExpenses, 300.0);
      expect(report.totals.netProfit, 3500.0 - 300.0);
      expect(report.totals.totalLoads, 2);
    });

    test('soft-deleted loads are excluded', () async {
      await ds.writeLoads([
        load('a', total: 1000, at: '2026-12-10T06:00:00Z'),
        load('b', total: 9999, at: '2026-12-10T06:00:00Z'),
      ]);
      await ds.softDelete(QuarryCollection.loads, 'b');

      final report = await ds.readDailyReportRange(
        rangeOf('2026-12-10', '2026-12-10'),
      );
      expect(report.days.single.totalLoads, 1);
      expect(report.days.single.totalSales, 1000.0);
      expect(report.totals.totalSales, 1000.0);
    });

    test('credit_outstanding is unpaid-now on non-paid loads only', () async {
      await ds.writeLoads([
        // partial: 1000 billed, 300 paid → 700 outstanding
        load(
          'a',
          total: 1000,
          paid: 300,
          status: 'partial',
          at: '2026-12-10T06:00:00Z',
        ),
        // fully paid → contributes nothing
        load(
          'b',
          total: 5000,
          paid: 5000,
          status: 'paid',
          at: '2026-12-10T06:00:00Z',
        ),
        // credit, nothing paid → full amount outstanding
        load(
          'c',
          total: 2000,
          paid: 0,
          status: 'credit',
          at: '2026-12-10T06:00:00Z',
        ),
      ]);

      final report = await ds.readDailyReportRange(
        rangeOf('2026-12-10', '2026-12-10'),
      );
      expect(report.days.single.creditOutstanding, 700.0 + 2000.0);
      expect(report.totals.creditOutstanding, 2700.0);
    });

    test('an invalid range is refused with the server\'s message', () async {
      await expectLater(
        ds.readDailyReportRange(rangeOf('2026-12-31', '2026-12-01')),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'The end date is before the start date',
          ),
        ),
      );
      await expectLater(
        ds.readDailyReportRange(rangeOf('2026-01-01', '2026-02-01')),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'A report can cover at most 31 days',
          ),
        ),
      );
    });
  });

  group('readProductReportRange', () {
    test('groups by product, largest amount first, tie broken by id', () async {
      await ds.writeLoads([
        load(
          'a',
          productId: 'p1',
          quantity: 2,
          total: 1000,
          at: '2026-12-10T06:00:00Z',
        ),
        load(
          'b',
          productId: 'p1',
          quantity: 3,
          total: 1500,
          at: '2026-12-11T06:00:00Z',
        ),
        load(
          'c',
          productId: 'p2',
          quantity: 1,
          total: 5000,
          at: '2026-12-10T06:00:00Z',
        ),
      ]);

      final report = await ds.readProductReportRange(
        rangeOf('2026-12-10', '2026-12-11'),
      );

      expect(report.rows.map((r) => r.productId), ['p2', 'p1']);
      final p1 = report.rows.firstWhere((r) => r.productId == 'p1');
      expect(p1.loads, 2);
      expect(p1.quantity, 5.0);
      expect(p1.amount, 2500.0);
      expect(p1.quantityUnit, 'truckLoad');
      final p2 = report.rows.firstWhere((r) => r.productId == 'p2');
      expect(p2.amount, 5000.0);
      expect(p2.quantityUnit, 'truckLoad');
    });

    test('mixed frozen units are reported instead of one false unit', () async {
      await ds.writeLoads([
        load(
          'a',
          productId: 'p1',
          quantity: 2,
          unit: 'truckLoad',
          at: '2026-12-10T06:00:00Z',
        ),
        load(
          'b',
          productId: 'p1',
          quantity: 3,
          unit: 'tonnes',
          at: '2026-12-11T06:00:00Z',
        ),
      ]);

      final report = await ds.readProductReportRange(
        rangeOf('2026-12-10', '2026-12-11'),
      );

      expect(report.rows.single.loads, 2);
      expect(report.rows.single.quantity, 5);
      expect(report.rows.single.quantityUnit, 'mixed');
    });

    test('a load outside the IST range is not counted', () async {
      // 18:31 UTC on the 11th is 00:01 IST on the 12th — outside a 10–11 range.
      await ds.writeLoads([
        load('a', productId: 'p1', total: 1000, at: '2026-12-11T18:31:00Z'),
      ]);
      final report = await ds.readProductReportRange(
        rangeOf('2026-12-10', '2026-12-11'),
      );
      expect(report.rows, isEmpty);
    });

    test('soft-deleted loads are excluded', () async {
      await ds.writeLoads([
        load('a', productId: 'p1', total: 1000, at: '2026-12-10T06:00:00Z'),
        load('b', productId: 'p1', total: 7777, at: '2026-12-10T06:00:00Z'),
      ]);
      await ds.softDelete(QuarryCollection.loads, 'b');
      final report = await ds.readProductReportRange(
        rangeOf('2026-12-10', '2026-12-10'),
      );
      expect(report.rows.single.loads, 1);
      expect(report.rows.single.amount, 1000.0);
    });
  });
}
