import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quarry_manager/core/data/supabase_data_source.dart';
import 'package:quarry_manager/features/reports/model/report_range.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Checks that [SupabaseDataSource] calls the 0033 RPCs with the exact names,
/// parameter names and date format, and that a 22023 range error surfaces the
/// server's own message rather than a raw PostgrestException.
void main() {
  var requests = <http.Request>[];
  SupabaseClient? client;

  Future<void> closeClient() async {
    final open = client;
    client = null;
    await open?.dispose();
  }

  SupabaseDataSource sourceAnswering(
    http.Response Function(http.Request request) handler,
  ) {
    requests = [];
    final mock = MockClient((request) async {
      requests.add(request);
      final answer = handler(request);
      return http.Response.bytes(
        answer.bodyBytes,
        answer.statusCode,
        headers: answer.headers,
        request: request,
      );
    });
    final created = SupabaseClient(
      'http://localhost:54321',
      'test-anon-key',
      httpClient: mock,
    );
    client = created;
    return SupabaseDataSource(created, 'quarry-1');
  }

  http.Response json(Object body, {int status = 200}) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  tearDown(closeClient);

  final range = ReportRange.custom(
    DateTime.utc(2026, 12, 1),
    DateTime.utc(2026, 12, 18),
  );

  Map<String, dynamic> dayRow(String day) => {
    'is_total': false,
    'day': day,
    'total_loads': 2,
    'total_sales': 5000,
    'total_expenses': 1200.5,
    'cash_collected': 3000,
    'upi_collected': 0,
    'bank_collected': 0,
    'cheque_collected': 0,
    'total_collected': 3000,
    'credit_outstanding': 2000,
    'net_profit': 3799.5,
  };

  Map<String, dynamic> totalRow() => {
    'is_total': true,
    'day': null,
    'total_loads': 2,
    'total_sales': 5000,
    'total_expenses': 1200.5,
    'cash_collected': 3000,
    'upi_collected': 0,
    'bank_collected': 0,
    'cheque_collected': 0,
    'total_collected': 3000,
    'credit_outstanding': 2000,
    'net_profit': 3799.5,
  };

  group('readDailyReportRange', () {
    test(
      'posts to daily_report_range with p_from/p_to as yyyy-MM-dd',
      () async {
        final ds = sourceAnswering(
          (_) => json([dayRow('2026-12-01'), totalRow()]),
        );

        final report = await ds.readDailyReportRange(range);

        final req = requests.single;
        expect(req.method, 'POST');
        expect(req.url.path, '/rest/v1/rpc/daily_report_range');
        expect(jsonDecode(req.body), {
          'p_from': '2026-12-01',
          'p_to': '2026-12-18',
        });

        expect(report.days, hasLength(1));
        expect(report.days.single.day, DateTime.utc(2026, 12, 1));
        expect(report.days.single.totalSales, 5000.0);
        expect(report.totals.netProfit, 3799.5);
      },
    );

    test(
      'a 22023 range error becomes the server message, not a raw exception',
      () async {
        final ds = sourceAnswering(
          (_) => json({
            'code': '22023',
            'message': 'A report can cover at most 31 days',
          }, status: 400),
        );

        await expectLater(
          ds.readDailyReportRange(range),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'A report can cover at most 31 days',
            ),
          ),
        );
      },
    );

    test('a response missing the total row is a clear error', () async {
      final ds = sourceAnswering((_) => json([dayRow('2026-12-01')]));
      await expectLater(
        ds.readDailyReportRange(range),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('readProductReportRange', () {
    test('posts to product_report_range with the same date args', () async {
      final ds = sourceAnswering(
        (_) => json([
          {
            'product_id': 'p1',
            'loads': 3,
            'quantity': 12.5,
            'amount': 5000,
            'quantity_unit': 'tonnes',
          },
        ]),
      );

      final report = await ds.readProductReportRange(range);

      final req = requests.single;
      expect(req.url.path, '/rest/v1/rpc/product_report_range');
      expect(jsonDecode(req.body), {
        'p_from': '2026-12-01',
        'p_to': '2026-12-18',
      });
      expect(report.rows.single.productId, 'p1');
      expect(report.rows.single.loads, 3);
      expect(report.rows.single.amount, 5000.0);
      expect(report.rows.single.quantityUnit, 'tonnes');
    });

    test('an empty product list is a valid answer', () async {
      final ds = sourceAnswering((_) => json(const []));
      final report = await ds.readProductReportRange(range);
      expect(report.rows, isEmpty);
    });

    test('a 22023 reversed-range error surfaces the server message', () async {
      final ds = sourceAnswering(
        (_) => json({
          'code': '22023',
          'message': 'The end date is before the start date',
        }, status: 400),
      );
      await expectLater(
        ds.readProductReportRange(range),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'The end date is before the start date',
          ),
        ),
      );
    });
  });
}
