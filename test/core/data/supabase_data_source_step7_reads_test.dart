import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quarry_manager/core/data/quarry_data_source.dart';
import 'package:quarry_manager/core/data/supabase_data_source.dart';
import 'package:quarry_manager/core/data/supabase_mapper.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/features/expenses/model/expense.dart';
import 'package:quarry_manager/features/loading/model/load_entry.dart';
import 'package:quarry_manager/features/payments/model/payment.dart';
import 'package:quarry_manager/features/reports/model/report_range.dart';
import 'package:quarry_manager/features/trucks/model/truck_stats.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Tests for [SupabaseDataSource] query serialization and response parsing using a mocked HTTP client.
void main() {
  var requests = <http.Request>[];
  SupabaseClient? client;

  Future<void> closeClient() async {
    final open = client;
    client = null;
    await open?.dispose();
  }

  /// Builds a data source whose server answers every request with [handler].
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

  // ── Fixtures: rows exactly as PostgREST returns them ─────────────────────

  Map<String, dynamic> loadRow({
    String id = 'load-1',
    String truckId = 'truck-1',
    String loadedAt = '2026-04-01T06:00:00.123456+00:00',
  }) => {
    'id': id,
    'quarry_id': 'quarry-1',
    'customer_id': 'cust-1',
    'truck_id': truckId,
    'product_id': 'prod-1',
    'driver_name': null,
    'driver_phone': null,
    'quantity': 12.5,
    'unit': 'cubicFeet',
    'rate': 1000,
    'total_amount': 12500,
    'payment_status': 'credit',
    'payment_method': 'cash',
    'paid_amount': 0,
    'notes': null,
    'loaded_at': loadedAt,
    'challan_number': 'LQ-2026-0007',
    'created_at': '2026-04-01T06:00:01.000000+00:00',
    'deleted_at': null,
  };

  Map<String, dynamic> paymentRow({
    String id = 'pay-1',
    String paidAt = '2026-04-01T12:30:00.5+00:00',
  }) => {
    'id': id,
    'quarry_id': 'quarry-1',
    'customer_id': 'cust-1',
    'load_id': null,
    'receipt_number': 'LQ-2026-R0042',
    'amount': 4000,
    'method': 'upi',
    'reference': null,
    'notes': null,
    'paid_at': paidAt,
    'created_at': '2026-04-01T12:30:01.000000+00:00',
    'deleted_at': null,
  };

  Map<String, dynamic> expenseRow({
    String id = 'exp-1',
    String spentAt = '2026-04-02T05:15:00.000001+00:00',
  }) => {
    'id': id,
    'quarry_id': 'quarry-1',
    'category': 'fuel',
    'title': null,
    'amount': 1800.5,
    'hours': 0,
    'hourly_rate': 0,
    'notes': null,
    'bill_image_path': null,
    'spent_at': spentAt,
    'created_at': '2026-04-02T05:15:01.000000+00:00',
    'labour_id': null,
    'ot_hours': 0,
    'quantity': null,
    'rate': null,
    'deleted_at': null,
  };

  // ── readLoadsPage: the new truckId filter ────────────────────────────────

  group('readLoadsPage truckId', () {
    test('adds a plain equality on truck_id and maps the rows', () async {
      final ds = sourceAnswering(
        (_) => json([loadRow(truckId: 'truck-9'), loadRow(id: 'load-2')]),
      );

      final rows = await ds.readLoadsPage(
        offset: 0,
        limit: 20,
        truckId: 'truck-9',
      );

      final q = requests.single.url.queryParameters;
      expect(requests.single.url.path, '/rest/v1/loads');
      expect(q['truck_id'], 'eq.truck-9');
      expect(q.containsKey('customer_id'), isFalse);
      expect(rows, hasLength(2));
      expect(rows.first['truckId'], 'truck-9', reason: 'camelCase, via mapper');
    });

    test('without truckId no truck filter is sent', () async {
      final ds = sourceAnswering((_) => json([]));
      await ds.readLoadsPage(offset: 0, limit: 20);
      expect(
        requests.single.url.queryParameters.containsKey('truck_id'),
        false,
      );
    });

    test('combines with the other filters', () async {
      final ds = sourceAnswering((_) => json([]));
      await ds.readLoadsPage(
        offset: 0,
        limit: 20,
        truckId: 'truck-9',
        customerId: 'cust-1',
        paymentStatus: 'credit',
      );
      final q = requests.single.url.queryParameters;
      expect(q['truck_id'], 'eq.truck-9');
      expect(q['customer_id'], 'eq.cust-1');
      expect(q['payment_status'], 'eq.credit');
    });
  });

  group('readUnpaidLoadsPage', () {
    test(
      'is bounded, tenant-scoped by customer, and filters credit/partial',
      () async {
        final ds = sourceAnswering(
          (_) => json([loadRow(id: 'unpaid-1'), loadRow(id: 'sentinel')]),
        );

        final rows = await ds.readUnpaidLoadsPage(
          customerId: 'cust-1',
          offset: 20,
          limit: 1,
        );

        final request = requests.single;
        final q = request.url.queryParameters;
        expect(request.url.path, '/rest/v1/loads');
        expect(q['customer_id'], 'eq.cust-1');
        expect(q['payment_status'], 'in.("credit","partial")');
        expect(q['offset'], '20');
        expect(q['limit'], '2', reason: 'one row plus sentinel');
        expect(q['order'], 'loaded_at.desc.nullslast,id.desc.nullslast');
        expect(rows, hasLength(2));
      },
    );
  });

  // ── readLoadsSummary: quantity_unit is preserved ────────────────────────

  group('readLoadsSummary quantity_unit', () {
    test('preserves a non-null unit from the RPC row', () async {
      final ds = sourceAnswering(
        (_) => json([
          {
            'total_amount': 2500,
            'total_quantity': 3.5,
            'total_count': 2,
            'quantity_unit': 'truckLoad',
          },
        ]),
      );

      final summary = await ds.readLoadsSummary();

      expect(requests.single.url.path, '/rest/v1/rpc/loads_summary');
      expect(summary['quantity_unit'], 'truckLoad');
      expect(summary['total_quantity'], 3.5);
    });

    test('preserves null when matching loads have mixed units', () async {
      final ds = sourceAnswering(
        (_) => json([
          {
            'total_amount': 2500,
            'total_quantity': 3.5,
            'total_count': 2,
            'quantity_unit': null,
          },
        ]),
      );

      final summary = await ds.readLoadsSummary();

      expect(summary.containsKey('quantity_unit'), isTrue);
      expect(summary['quantity_unit'], isNull);
    });
  });

  // ── readTruckStats ───────────────────────────────────────────────────────

  group('readTruckStats', () {
    test('reads v_truck_stats and returns models', () async {
      final ds = sourceAnswering(
        (_) => json([
          {'truck_id': 'truck-1', 'load_count': 3, 'total_sales': 750.5},
          {'truck_id': 'truck-2', 'load_count': 1, 'total_sales': 9000},
        ]),
      );

      final stats = await ds.readTruckStats();

      expect(requests.single.url.path, '/rest/v1/v_truck_stats');
      expect(
        requests.single.url.queryParameters['select'],
        'truck_id,load_count,total_sales',
      );
      expect(stats, hasLength(2));
      expect(stats[0].truckId, 'truck-1');
      expect(stats[0].loadCount, 3);
      expect(stats[0].totalSales, 750.5);
      expect(stats[1].loadCount, 1);
      expect(stats[1].totalSales, 9000.0, reason: 'an int becomes a double');
    });

    test('no rows at all is an empty list, not an error', () async {
      final ds = sourceAnswering((_) => json([]));
      expect(await ds.readTruckStats(), isEmpty);
    });

    test('a server error throws', () async {
      final ds = sourceAnswering(
        (_) => json({'code': '42501', 'message': 'denied'}, status: 403),
      );
      await expectLater(
        ds.readTruckStats(),
        throwsA(isA<PostgrestException>()),
      );
    });
  });

  // ── truck_stats_range (0048) and the truck expenses filter (0047) ─────────

  group('readTruckStatsRange', () {
    final april = ReportRange.custom(
      DateTime(2026, 4, 1),
      DateTime(2026, 4, 15),
    );

    test(
      'posts the IST dates to truck_stats_range and parses the rows',
      () async {
        final ds = sourceAnswering(
          (_) => json([
            {
              'truck_id': 'truck-1',
              'trip_count': 14,
              'earnings': '214500.00',
              'quantity': 348,
              'quantity_unit': 'tonnes',
              'expense_total': 42800,
            },
            {
              'truck_id': 'truck-2',
              'trip_count': 0,
              'earnings': 0,
              'quantity': 0,
              'quantity_unit': null,
              'expense_total': '120.50',
            },
          ]),
        );

        final stats = await ds.readTruckStatsRange(april);

        final req = requests.single;
        expect(req.url.path, '/rest/v1/rpc/truck_stats_range');
        expect(jsonDecode(req.body), {
          'p_from': '2026-04-01',
          'p_to': '2026-04-15',
        });
        expect(stats, hasLength(2));
        expect(stats[0].tripCount, 14);
        expect(stats[0].earnings, 214500);
        expect(stats[0].quantityUnit, 'tonnes');
        expect(stats[0].expenseTotal, 42800);
        expect(stats[1].quantityUnit, isNull);
        expect(stats[1].expenseTotal, 120.5);
      },
    );

    test('a 22023 range error surfaces the server message', () async {
      final ds = sourceAnswering(
        (_) => json({
          'code': '22023',
          'message': 'A report can cover at most 31 days',
        }, status: 400),
      );
      await expectLater(
        ds.readTruckStatsRange(april),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('A report can cover at most 31 days'),
          ),
        ),
      );
    });

    test('readExpensesPage sends truck_id when asked, and only then', () async {
      final ds = sourceAnswering((_) => json(const []));

      await ds.readExpensesPage(offset: 0, limit: 5, truckId: 'truck-1');
      expect(requests.single.url.queryParameters['truck_id'], 'eq.truck-1');

      await ds.readExpensesPage(offset: 0, limit: 5);
      expect(
        requests.last.url.queryParameters.containsKey('truck_id'),
        isFalse,
      );
    });

    test('the mapper reads and writes expenses.truck_id and trucks.status', () {
      expect(
        SupabaseRowMapper.expenseUpdateRow({'truckId': 'truck-1'})['truck_id'],
        'truck-1',
      );
      expect(
        SupabaseRowMapper.expenseUpdateRow({'truckId': ''})['truck_id'],
        isNull,
        reason: 'no truck is stored as null',
      );
      expect(
        SupabaseRowMapper.expenseFromRow({'truck_id': null})['truckId'],
        '',
      );
      expect(
        SupabaseRowMapper.truckUpdateRow({'status': null})['status'],
        'active',
        reason: 'an old in-memory truck saves as active',
      );
    });
  });

  group('SupabaseRowMapper.truckStatsFromRow / TruckStats', () {
    test('maps snake_case to camelCase', () {
      final mapped = SupabaseRowMapper.truckStatsFromRow({
        'quarry_id': 'q',
        'truck_id': 't-1',
        'load_count': 4,
        'total_sales': 1234.25,
      });
      expect(mapped, {'truckId': 't-1', 'loadCount': 4, 'totalSales': 1234.25});
      final s = TruckStats.fromJson(mapped);
      expect(s.truckId, 't-1');
      expect(s.loadCount, 4);
      expect(s.totalSales, 1234.25);
    });

    test('a truck the view did not list has 0 loads and 0 sales', () {
      const listed = TruckStats(truckId: 'a', loadCount: 2, totalSales: 50);
      final none = TruckStats.forTruck([listed], 'b');
      expect(none.truckId, 'b');
      expect(none.loadCount, 0);
      expect(none.totalSales, 0);
      expect(TruckStats.forTruck([listed], 'a'), same(listed));
      expect(TruckStats.forTruck(const [], 'b').loadCount, 0);
    });

    test('numbers arriving as ints or as null never throw', () {
      final s = TruckStats.fromJson({
        'truckId': 't',
        'loadCount': 2,
        'totalSales': 10,
      });
      expect(s.totalSales, 10.0);
      final z = TruckStats.fromJson({
        'truckId': 't',
        'loadCount': null,
        'totalSales': null,
      });
      expect(z.loadCount, 0);
      expect(z.totalSales, 0);
    });
  });

  // ── readExpense ──────────────────────────────────────────────────────────

  group('readExpense', () {
    test('maps a real snake_case row through the shared mapper', () async {
      final ds = sourceAnswering((_) => json([expenseRow()]));

      final row = await ds.readExpense('exp-1');

      final req = requests.single;
      expect(req.url.path, '/rest/v1/expenses');
      expect(req.url.queryParameters['id'], 'eq.exp-1');

      expect(row, isNotNull);
      expect(row!['id'], 'exp-1');
      expect(row['category'], 'fuel');
      expect(row['title'], '', reason: 'null becomes empty, like the list');
      expect(row['notes'], '');
      expect(row['labourId'], '');
      expect(row['billImagePath'], '');
      expect(row['quantity'], isNull);
      expect(row['rate'], isNull);
      expect(row['hourlyRate'], 0);

      // The same conversion the list readers apply.
      expect(
        row,
        SupabaseRowMapper.expenseFromRow(expenseRow()),
        reason: 'identical to what readExpensesPage would hand over',
      );

      final expense = Expense.fromJson(row);
      expect(expense.amount, 1800.5);
      expect(expense.category, ExpenseCategory.fuel);
      // The instant survives; the device timezone only changes how it prints.
      expect(
        expense.spentAt.toUtc().millisecondsSinceEpoch,
        DateTime.utc(2026, 4, 2, 5, 15).millisecondsSinceEpoch,
      );
    });

    test('no live row is null, not an error', () async {
      final ds = sourceAnswering((_) => json([]));
      expect(await ds.readExpense('missing'), isNull);
    });

    test('a server error throws instead of reading as "not found"', () async {
      final ds = sourceAnswering(
        (_) =>
            json({'code': 'PGRST301', 'message': 'JWT expired'}, status: 401),
      );
      await expectLater(
        ds.readExpense('exp-1'),
        throwsA(isA<PostgrestException>()),
      );
    });
  });

  // ── fetchLoad (already existed; reused as the by-id load read) ───────────

  group('fetchLoad (by-id load read)', () {
    test('maps a real snake_case row through the shared mapper', () async {
      final ds = sourceAnswering((_) => json([loadRow()]));

      final row = await ds.fetchLoad('load-1');

      expect(requests.single.url.queryParameters['id'], 'eq.load-1');
      expect(row, isNotNull);
      expect(row!['customerId'], 'cust-1');
      expect(row['driverName'], '', reason: 'null becomes empty');
      expect(row['notes'], '');
      expect(row, SupabaseRowMapper.loadFromRow(loadRow()));

      final load = LoadEntry.fromJson(row);
      expect(load.challanNumber, 'LQ-2026-0007');
      expect(load.totalAmount, 12500.0);
      expect(load.paymentStatus, PaymentStatus.credit);
    });

    test('no live row is null, not an error', () async {
      final ds = sourceAnswering((_) => json([]));
      expect(await ds.fetchLoad('missing'), isNull);
    });
  });

  // ── countCustomerHistory ─────────────────────────────────────────────────

  group('countCustomerHistory', () {
    http.Response countAnswer(http.Request r) {
      final total = r.url.path.endsWith('/loads') ? 7 : 3;
      return http.Response('', 200, headers: {'content-range': '*/$total'});
    }

    test('sends two HEAD requests with count=exact and returns both', () async {
      final ds = sourceAnswering(countAnswer);

      final counts = await ds.countCustomerHistory('cust-1');

      expect(counts.loads, 7);
      expect(counts.payments, 3);
      expect(counts.hasHistory, isTrue);
      expect(requests, hasLength(2));
      for (final r in requests) {
        expect(r.method, 'HEAD', reason: 'no rows are transferred');
        expect(r.headers['Prefer'], contains('count=exact'));
        expect(r.url.queryParameters['customer_id'], 'eq.cust-1');
      }
      expect(requests.map((r) => r.url.path).toSet(), {
        '/rest/v1/loads',
        '/rest/v1/payments',
      });
    });

    test('zero and zero is a real answer: no history', () async {
      final ds = sourceAnswering(
        (_) => http.Response('', 200, headers: {'content-range': '*/0'}),
      );
      final counts = await ds.countCustomerHistory('cust-1');
      expect(counts.loads, 0);
      expect(counts.payments, 0);
      expect(counts.hasHistory, isFalse);
    });

    test(
      'one failing request fails the whole call, never reads as 0',
      () async {
        final ds = sourceAnswering(
          (r) => r.url.path.endsWith('/payments')
              ? http.Response('', 500)
              : countAnswer(r),
        );
        await expectLater(
          ds.countCustomerHistory('cust-1'),
          throwsA(isA<PostgrestException>()),
        );
      },
    );
  });

  // ── readExportChunk ──────────────────────────────────────────────────────

  group('readExportChunk', () {
    test(
      'first chunk: no cursor filter, newest first, limit + 1 requested',
      () async {
        final ds = sourceAnswering((_) => json([loadRow()]));

        await ds.readExportChunk(QuarryCollection.loads, limit: 500);

        final q = requests.single.url.queryParameters;
        expect(requests.single.url.path, '/rest/v1/loads');
        expect(q.containsKey('or'), isFalse);
        expect(q['order'], 'loaded_at.desc.nullslast,id.desc.nullslast');
        expect(q['limit'], '501');
      },
    );

    test('each collection orders by its own date column', () async {
      for (final (collection, column, path) in [
        (QuarryCollection.loads, 'loaded_at', 'loads'),
        (QuarryCollection.payments, 'paid_at', 'payments'),
        (QuarryCollection.expenses, 'spent_at', 'expenses'),
      ]) {
        final ds = sourceAnswering((_) => json([]));
        await ds.readExportChunk(collection, limit: 10);
        expect(requests.single.url.path, '/rest/v1/$path');
        expect(
          requests.single.url.queryParameters['order'],
          '$column.desc.nullslast,id.desc.nullslast',
        );
        await closeClient();
      }
    });

    test(
      'rows are mapped like the list readers; next is null at the end',
      () async {
        final ds = sourceAnswering(
          (_) => json([paymentRow(id: 'p-2'), paymentRow(id: 'p-1')]),
        );

        final chunk = await ds.readExportChunk(
          QuarryCollection.payments,
          limit: 5,
        );

        expect(chunk.rows, hasLength(2));
        expect(chunk.next, isNull, reason: 'fewer rows than the limit asked');
        expect(chunk.rows.first['id'], 'p-2');
        expect(chunk.rows.first['loadId'], '');
        expect(chunk.rows.first['receiptNumber'], 'LQ-2026-R0042');
        expect(chunk.rows.first['reference'], '');
        expect(Payment.fromJson(chunk.rows.first).amount, 4000.0);
      },
    );

    test('exactly limit rows is also the end: next is null', () async {
      final ds = sourceAnswering(
        (_) => json([expenseRow(id: 'e-2'), expenseRow(id: 'e-1')]),
      );
      final chunk = await ds.readExportChunk(
        QuarryCollection.expenses,
        limit: 2,
      );
      expect(chunk.rows, hasLength(2));
      expect(chunk.next, isNull);
    });

    test(
      'a full chunk returns limit rows and a cursor from the RAW strings',
      () async {
        // limit 2, server returns 3: the third only proves another chunk exists.
        final ds = sourceAnswering(
          (_) => json([
            loadRow(id: 'l-3', loadedAt: '2026-04-01T06:00:00.123456+00:00'),
            loadRow(id: 'l-2', loadedAt: '2026-04-01T06:00:00.123456+00:00'),
            loadRow(id: 'l-1', loadedAt: '2026-04-01T06:00:00.123456+00:00'),
          ]),
        );

        final chunk = await ds.readExportChunk(
          QuarryCollection.loads,
          limit: 2,
        );

        expect(chunk.rows.map((r) => r['id']), ['l-3', 'l-2']);
        expect(
          chunk.next,
          const ExportCursor(at: '2026-04-01T06:00:00.123456+00:00', id: 'l-2'),
          reason: 'microseconds and the +00:00 offset survive untouched',
        );
      },
    );

    test('the cursor becomes a quoted keyset filter, + sent as %2B', () async {
      final ds = sourceAnswering((_) => json([]));
      const cursor = ExportCursor(
        at: '2026-04-01T06:00:00.123456+00:00',
        id: '5d0f4a3e-0000-4000-8000-000000000002',
      );

      await ds.readExportChunk(
        QuarryCollection.loads,
        cursor: cursor,
        limit: 2,
      );

      final url = requests.single.url;
      const at = '"2026-04-01T06:00:00.123456+00:00"';
      const id = '"5d0f4a3e-0000-4000-8000-000000000002"';
      expect(
        url.queryParameters['or'],
        '(loaded_at.lt.$at,and(loaded_at.eq.$at,id.lt.$id))',
        reason:
            'strictly before the cursor, ties broken by id; the builder '
            'adds the outer parentheses of or=(...)',
      );

      expect(url.query.contains('+'), isFalse);
      expect(url.query, contains('%2B00%3A00'));
    });

    test('a collection that cannot be exported is refused', () async {
      final ds = sourceAnswering((_) => json([]));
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
      expect(requests, isEmpty, reason: 'refused before any request');
    });

    test('a limit below 1 is refused', () async {
      final ds = sourceAnswering((_) => json([]));
      await expectLater(
        ds.readExportChunk(QuarryCollection.loads, limit: 0),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('a server error throws', () async {
      final ds = sourceAnswering(
        (_) => json({'code': '57014', 'message': 'timeout'}, status: 500),
      );
      await expectLater(
        ds.readExportChunk(QuarryCollection.loads, limit: 10),
        throwsA(isA<PostgrestException>()),
      );
    });

    test(
      'walking a table: wiring from raw cursor to next filter, identical timestamps',
      () async {
        const sameInstant = '2026-04-01T06:00:00.123456+00:00';
        final table = <Map<String, dynamic>>[
          loadRow(id: 'a-1', loadedAt: sameInstant),
          loadRow(id: 'a-2', loadedAt: sameInstant),
          loadRow(id: 'a-3', loadedAt: sameInstant),
          loadRow(id: 'a-4', loadedAt: sameInstant),
          loadRow(id: 'a-5', loadedAt: sameInstant),
          loadRow(id: 'b-1', loadedAt: '2026-04-02T06:00:00.5+00:00'),
          loadRow(id: 'c-1', loadedAt: '2026-03-31T23:59:59.999999+00:00'),
        ];

        final filter = RegExp(
          r'^\(loaded_at\.lt\."(.*)",and\(loaded_at\.eq\."\1",id\.lt\."(.*)"\)\)$',
        );
        final ds = sourceAnswering((req) {
          var rows = [...table];
          final or = req.url.queryParameters['or'];
          if (or != null) {
            final m = filter.firstMatch(or);
            if (m == null) {
              return json({'message': 'bad filter $or'}, status: 400);
            }
            final at = m.group(1)!;
            final id = m.group(2)!;
            rows = rows.where((r) {
              final c = (r['loaded_at'] as String).compareTo(at);
              return c < 0 || (c == 0 && (r['id'] as String).compareTo(id) < 0);
            }).toList();
          }
          rows.sort((a, b) {
            final byAt = (b['loaded_at'] as String).compareTo(
              a['loaded_at'] as String,
            );
            return byAt != 0
                ? byAt
                : (b['id'] as String).compareTo(a['id'] as String);
          });
          final limit = int.parse(req.url.queryParameters['limit']!);
          return json(rows.take(limit).toList());
        });

        final seen = <String>[];
        ExportCursor? cursor;
        var chunks = 0;
        do {
          final chunk = await ds.readExportChunk(
            QuarryCollection.loads,
            cursor: cursor,
            limit: 2,
          );
          seen.addAll(chunk.rows.map((r) => r['id'] as String));
          cursor = chunk.next;
          chunks++;
        } while (cursor != null && chunks < 20);

        expect(seen, ['b-1', 'a-5', 'a-4', 'a-3', 'a-2', 'a-1', 'c-1']);
        expect(seen.toSet(), hasLength(seen.length), reason: 'no duplicates');
        expect(chunks, 4, reason: '7 rows in chunks of 2');
      },
    );
  });

  group('SupabaseDataSource.exportKeysetFilter', () {
    test('quotes both values', () {
      expect(
        SupabaseDataSource.exportKeysetFilter(
          'paid_at',
          const ExportCursor(at: '2026-01-01T00:00:00+00:00', id: 'x'),
        ),
        'paid_at.lt."2026-01-01T00:00:00+00:00",'
        'and(paid_at.eq."2026-01-01T00:00:00+00:00",id.lt."x")',
      );
    });

    test('a quote or backslash in a value cannot close the quoting', () {
      final filter = SupabaseDataSource.exportKeysetFilter(
        'paid_at',
        const ExportCursor(at: r'a"b\c', id: 'x'),
      );
      expect(filter, contains(r'"a\"b\\c"'));
    });
  });

  // ── readDashboardTotals: overdue_customers passes through ────────────────

  group('readDashboardTotals', () {
    test(
      'passes the sixth column through and keeps the five original keys',
      () async {
        final ds = sourceAnswering(
          (_) => json([
            {
              'total_outstanding': 100.5,
              'total_expenses': 20,
              'total_labour_pay': 3000,
              'total_loads': 12,
              'total_sales': 5000,
              'overdue_customers': 4,
            },
          ]),
        );

        final totals = await ds.readDashboardTotals();

        expect(totals.keys.toList(), [
          'total_outstanding',
          'total_expenses',
          'total_labour_pay',
          'total_loads',
          'total_sales',
          'overdue_customers',
        ]);
        expect(totals['total_outstanding'], 100.5);
        expect(totals['total_loads'], 12);
        expect(totals['overdue_customers'], 4);
        expect(requests.single.url.path, '/rest/v1/rpc/quarry_dashboard');
      },
    );

    test('an empty answer is all zeros including overdue_customers', () async {
      final ds = sourceAnswering((_) => json([]));
      final totals = await ds.readDashboardTotals();
      expect(totals['overdue_customers'], 0);
      expect(totals['total_loads'], 0);
    });
  });
}
