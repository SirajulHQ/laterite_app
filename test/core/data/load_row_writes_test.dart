import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:laterite_app/core/data/supabase_data_source.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Request shapes and answers for the per-row load write (Step 7.7b), with a
/// mocked HTTP client in the style of supabase_data_source_step7_reads_test.
void main() {
  var requests = <http.Request>[];
  SupabaseClient? client;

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

  tearDown(() async {
    final open = client;
    client = null;
    await open?.dispose();
  });

  Map<String, dynamic> appLoad({
    String id = 'load-1',
    double total = 12500,
    String notes = '',
  }) => {
    'id': id,
    'customerId': 'cust-1',
    'truckId': 'truck-1',
    'productId': 'prod-1',
    'driverName': 'Ravi',
    'driverPhone': '',
    'quantity': 12.5,
    'unit': 'cubicFeet',
    'rate': 1000,
    'totalAmount': total,
    'paymentStatus': 'partial',
    'paymentMethod': 'upi',
    'paidAmount': 4000,
    'notes': notes,
    'loadedAt': '2026-04-01T11:30:00.000000',
    'challanNumber': 'LQ-9999-9999', // the form's copy; must never be sent
  };

  /// A load as the server stores it.
  Map<String, dynamic> serverRow(Map<String, dynamic> body) => {
    'id': 'load-1',
    'quarry_id': 'quarry-1',
    ...body,
    'challan_number': 'LQ-2026-0007',
    'created_at': '2026-04-01T06:00:01.000000+00:00',
    'deleted_at': null,
  };

  Map<String, dynamic> sentBody(http.Request r) =>
      jsonDecode(r.body) as Map<String, dynamic>;

  group('updateLoad', () {
    test('PATCHes by id with only the updatable columns', () async {
      final ds = sourceAnswering((r) => json([serverRow(sentBody(r))]));

      final result = await ds.updateLoad(
        appLoad(total: 13000, notes: 'edited'),
      );

      final req = requests.single;
      expect(req.method, 'PATCH');
      expect(req.url.path, '/rest/v1/loads');
      expect(req.url.queryParameters['id'], 'eq.load-1');

      final body = sentBody(req);
      expect(body.keys.toSet(), {
        'customer_id',
        'truck_id',
        'product_id',
        'driver_name',
        'driver_phone',
        'quantity',
        'unit',
        'rate',
        'total_amount',
        'payment_status',
        'payment_method',
        'paid_amount',
        'notes',
        'loaded_at',
      });
      for (final frozen in [
        'id',
        'quarry_id',
        'created_at',
        'challan_number',
        'deleted_at',
      ]) {
        expect(body.containsKey(frozen), isFalse, reason: '$frozen is frozen');
      }
      expect(body['total_amount'], 13000);
      expect(body['notes'], 'edited');
      expect(body['loaded_at'], endsWith('Z'), reason: 'sent as UTC');

      // The answer is the server's row in the app's shape, with the server's
      // challan number, not the one the form held.
      expect(result['id'], 'load-1');
      expect(result['totalAmount'], 13000);
      expect(result['challanNumber'], 'LQ-2026-0007');
      expect(result.containsKey('quarry_id'), isFalse);
    });

    test(
      'asks for the row back, as a list, so "no row" is an empty list',
      () async {
        final ds = sourceAnswering((r) => json([serverRow(sentBody(r))]));
        await ds.updateLoad(appLoad());

        expect(
          requests.single.headers['Prefer'],
          contains('return=representation'),
        );
        expect(
          requests.single.headers['Accept'],
          isNot(contains('vnd.pgrst.object')),
          reason: 'not a single-object request, which would 406 on no row',
        );
      },
    );

    test('no returned row throws "This load no longer exists"', () async {
      final ds = sourceAnswering((_) => json([]));

      await expectLater(
        ds.updateLoad(appLoad()),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'This load no longer exists',
          ),
        ),
      );
    });

    test(
      'a server error throws and is not read as "no longer exists"',
      () async {
        final ds = sourceAnswering(
          (_) =>
              json({'code': 'PGRST301', 'message': 'JWT expired'}, status: 401),
        );
        await expectLater(
          ds.updateLoad(appLoad()),
          throwsA(isA<PostgrestException>()),
        );
      },
    );
  });

  group('readPaymentsForLoad', () {
    test('reads one load\'s payments by load_id and maps them', () async {
      final ds = sourceAnswering(
        (_) => json([
          {
            'id': 'pay-1',
            'quarry_id': 'quarry-1',
            'customer_id': 'cust-1',
            'load_id': 'load-1',
            'amount': 4000,
            'method': 'upi',
            'reference': null,
            'notes': 'Collected at loading',
            'paid_at': '2026-04-01T11:30:00.000000+00:00',
            'created_at': '2026-04-01T11:30:01.000000+00:00',
            'deleted_at': null,
          },
        ]),
      );

      final rows = await ds.readPaymentsForLoad('load-1');

      final req = requests.single;
      expect(req.url.path, '/rest/v1/payments');
      expect(req.url.queryParameters['load_id'], 'eq.load-1');
      expect(rows, hasLength(1));
      expect(rows.single['loadId'], 'load-1');
      expect(rows.single['amount'], 4000);
      expect(rows.single['notes'], 'Collected at loading');
    });
  });
}
