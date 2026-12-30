import 'package:flutter_test/flutter_test.dart';
import 'package:quarry_manager/features/reports/model/daily_report.dart';
import 'package:quarry_manager/features/reports/model/product_report.dart';

void main() {
  Map<String, dynamic> dayRow({
    required String day,
    Object isTotal = false,
    Object totalLoads = 0,
    Object totalSales = 0,
    Object totalExpenses = 0,
    Object cash = 0,
    Object upi = 0,
    Object bank = 0,
    Object cheque = 0,
    Object totalCollected = 0,
    Object credit = 0,
    Object netProfit = 0,
  }) => {
    'is_total': isTotal,
    'day': day,
    'total_loads': totalLoads,
    'total_sales': totalSales,
    'total_expenses': totalExpenses,
    'cash_collected': cash,
    'upi_collected': upi,
    'bank_collected': bank,
    'cheque_collected': cheque,
    'total_collected': totalCollected,
    'credit_outstanding': credit,
    'net_profit': netProfit,
  };

  Map<String, dynamic> totalRow({
    Object totalLoads = 0,
    Object totalSales = 0,
    Object netProfit = 0,
  }) => {
    'is_total': true,
    'day': null,
    'total_loads': totalLoads,
    'total_sales': totalSales,
    'total_expenses': 0,
    'cash_collected': 0,
    'upi_collected': 0,
    'bank_collected': 0,
    'cheque_collected': 0,
    'total_collected': 0,
    'credit_outstanding': 0,
    'net_profit': netProfit,
  };

  group('DailyReport.fromRows', () {
    test('splits day rows from the single is_total row', () {
      final report = DailyReport.fromRows([
        dayRow(day: '2026-12-01', totalLoads: 2, totalSales: 5000),
        dayRow(day: '2026-12-02', totalLoads: 1, totalSales: 2500),
        totalRow(totalLoads: 3, totalSales: 7500, netProfit: 7500),
      ]);
      expect(report.days, hasLength(2));
      expect(report.days.first.day, DateTime.utc(2026, 12, 1));
      expect(report.days.first.totalLoads, 2);
      expect(report.days.first.totalSales, 5000.0);
      expect(report.totals.totalLoads, 3);
      expect(report.totals.totalSales, 7500.0);
      expect(report.totals.netProfit, 7500.0);
    });

    test('the total row is found by is_total wherever it sits', () {
      // Total first, then days — position must not matter.
      final report = DailyReport.fromRows([
        totalRow(totalLoads: 1, totalSales: 100),
        dayRow(day: '2026-12-01', totalLoads: 1, totalSales: 100),
      ]);
      expect(report.days, hasLength(1));
      expect(report.totals.totalLoads, 1);
      expect(report.totals.totalSales, 100.0);
    });

    test('numbers arriving as int, double or string all parse', () {
      final report = DailyReport.fromRows([
        dayRow(
          day: '2026-12-01',
          totalLoads: '4', // bigint as a string
          totalSales: 5000, // int
          totalExpenses: 1250.5, // double
          credit: '999.25', // numeric as a string
        ),
        totalRow(totalLoads: 4, totalSales: 5000),
      ]);
      final day = report.days.single;
      expect(day.totalLoads, 4);
      expect(day.totalSales, 5000.0);
      expect(day.totalExpenses, 1250.5);
      expect(day.creditOutstanding, 999.25);
    });

    test('a date given as a full ISO instant is reduced to its date', () {
      final report = DailyReport.fromRows([
        dayRow(day: '2026-12-01T00:00:00+00:00'),
        totalRow(),
      ]);
      expect(report.days.single.day, DateTime.utc(2026, 12, 1));
    });

    test('a response with no total row is a clear error', () {
      expect(
        () => DailyReport.fromRows([dayRow(day: '2026-12-01')]),
        throwsA(isA<StateError>()),
      );
    });

    test('an empty response (not even a total) is an error, not zeros', () {
      expect(() => DailyReport.fromRows(const []), throwsA(isA<StateError>()));
    });

    test('a day row with no date is rejected', () {
      expect(
        () => DailyReport.fromRows([
          {...dayRow(day: '2026-12-01'), 'day': null},
          totalRow(),
        ]),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('ProductReport.fromRows', () {
    test('maps rows and parses mixed number shapes', () {
      final report = ProductReport.fromRows([
        {'product_id': 'p1', 'loads': 3, 'quantity': '12.5', 'amount': 5000},
        {'product_id': 'p2', 'loads': '1', 'quantity': 2.0, 'amount': 1000.75},
      ]);
      expect(report.rows, hasLength(2));
      expect(report.rows[0].productId, 'p1');
      expect(report.rows[0].loads, 3);
      expect(report.rows[0].quantity, 12.5);
      expect(report.rows[0].amount, 5000.0);
      expect(report.rows[1].loads, 1);
      expect(report.rows[1].amount, 1000.75);
    });

    test('an empty product list is a valid, complete answer', () {
      final report = ProductReport.fromRows(const []);
      expect(report.rows, isEmpty);
    });
  });
}
