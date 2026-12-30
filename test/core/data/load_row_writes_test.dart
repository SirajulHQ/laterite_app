import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quarry_manager/core/data/supabase_data_source.dart';
import 'package:quarry_manager/features/loading/model/load_entry.dart';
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
    test('PATCHes by id with only the editable columns', () async {
      final ds = sourceAnswering((r) => json([serverRow(sentBody(r))]));

      final result = await ds.updateLoad(
        appLoad(total: 13000, notes: 'edited'),
      );

      final req = requests.single;
      expect(req.method, 'PATCH');
      expect(req.url.path, '/rest/v1/loads');
      expect(req.url.queryParameters['id'], 'eq.load-1');

      final body = sentBody(req);

      // Exactly the editable columns...
      expect(body.keys.toSet(), {
        'customer_id',
        'truck_id',
        'driver_name',
        'driver_phone',
        'quantity',
        'total_amount',
        'notes',
        'loaded_at',
      });
      // ...with the form's values.
      expect(body['customer_id'], 'cust-1');
      expect(body['truck_id'], 'truck-1');
      expect(body['driver_name'], 'Ravi');
      expect(body['driver_phone'], '');
      expect(body['quantity'], 12.5);
      expect(body['total_amount'], 13000);
      expect(body['notes'], 'edited');
      expect(body['loaded_at'], endsWith('Z'), reason: 'sent as UTC');

      // None of the columns that are fixed once the load exists.
      for (final locked in [
        'product_id',
        'unit',
        'rate',
        'labour_ids',
        'labour_names',
        'dispatcher_name',
        'payment_status',
        'paid_amount',
        'payment_method',
      ]) {
        expect(
          body.containsKey(locked),
          isFalse,
          reason: '$locked is fixed at creation and must not be sent',
        );
      }
      for (final frozen in [
        'id',
        'quarry_id',
        'created_at',
        'challan_number',
        'deleted_at',
      ]) {
        expect(body.containsKey(frozen), isFalse, reason: '$frozen is frozen');
      }

      // The answer is the server's row in the app's shape, with the server's
      // challan number, not the one the form held.
      expect(result['id'], 'load-1');
      expect(result['totalAmount'], 13000);
      expect(result['challanNumber'], 'LQ-2026-0007');
      expect(result.containsKey('quarry_id'), isFalse);
    });

    test('a changed rate or status on the app row still stays out of the '
        'body', () async {
      final ds = sourceAnswering((r) => json([serverRow(sentBody(r))]));

      await ds.updateLoad({
        ...appLoad(),
        'rate': 2500,
        'unit': 'tonnes',
        'productId': 'prod-9',
        'paymentStatus': 'paid',
        'paymentMethod': 'cash',
        'paidAmount': 12500,
      });

      final body = sentBody(requests.single);
      for (final locked in [
        'product_id',
        'unit',
        'rate',
        'payment_status',
        'paid_amount',
        'payment_method',
      ]) {
        expect(body.containsKey(locked), isFalse, reason: locked);
      }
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

  group('product_name is read on every load read (0027)', () {
    Map<String, dynamic> row({String? name = 'Laterite 6 inch'}) => {
      'id': 'load-1',
      'quarry_id': 'quarry-1',
      'customer_id': 'cust-1',
      'truck_id': 'truck-1',
      'product_id': 'prod-1',
      'product_name': name,
      'driver_name': 'Ravi',
      'driver_phone': '',
      'quantity': 12.5,
      'unit': 'cubicFeet',
      'rate': 1000,
      'total_amount': 12500,
      'payment_status': 'partial',
      'payment_method': 'upi',
      'paid_amount': 4000,
      'notes': '',
      'loaded_at': '2026-04-01T06:00:00.000000+00:00',
      'challan_number': 'LQ-2026-0007',
    };

    test('the create_load result', () async {
      final ds = sourceAnswering((_) => json(row()));
      final result = await ds.createLoad(appLoad());
      expect(result['productName'], 'Laterite 6 inch');
      expect(LoadEntry.fromJson(result).productName, 'Laterite 6 inch');
    });

    test('the by-id read', () async {
      final ds = sourceAnswering((_) => json(row()));
      final result = await ds.fetchLoad('load-1');
      expect(result!['productName'], 'Laterite 6 inch');
      expect(LoadEntry.fromJson(result).productName, 'Laterite 6 inch');
    });

    test('the paged list', () async {
      final ds = sourceAnswering((_) => json([row(), row()]));
      final page = await ds.readLoadsPage(offset: 0, limit: 20);
      expect(page.map((r) => r['productName']), [
        'Laterite 6 inch',
        'Laterite 6 inch',
      ]);
    });

    test('the answer to an update', () async {
      final ds = sourceAnswering((_) => json([row()]));
      final result = await ds.updateLoad(appLoad());
      expect(result['productName'], 'Laterite 6 inch');
    });

    test('a null product_name reads as empty rather than failing', () async {
      final ds = sourceAnswering((_) => json(row(name: null)));
      final result = await ds.fetchLoad('load-1');
      expect(result!['productName'], '');
    });

    test(
      'the name is never sent: not by create_load, not by an update',
      () async {
        final ds = sourceAnswering((_) => json(row()));
        await ds.createLoad({...appLoad(), 'productName': 'Forged'});
        expect(sentBody(requests.last).containsKey('p_product_name'), isFalse);
        expect(
          sentBody(requests.last).values.contains('Forged'),
          isFalse,
          reason: 'the name the app holds is not an argument at all',
        );

        final ds2 = sourceAnswering((r) => json([row()]));
        await ds2.updateLoad({...appLoad(), 'productName': 'Forged'});
        expect(sentBody(requests.single).containsKey('product_name'), isFalse);
      },
    );
  });

  group('createLoad (unchanged by the edit lock)', () {
    test('still sends the product, unit, rate and payment fields to the '
        'create_load RPC', () async {
      final ds = sourceAnswering(
        (r) => json(
          serverRow({
            'customer_id': 'cust-1',
            'truck_id': 'truck-1',
            'product_id': 'prod-1',
            'quantity': 12.5,
            'unit': 'cubicFeet',
            'rate': 1000,
            'total_amount': 12500,
            'payment_status': 'partial',
            'payment_method': 'upi',
            'paid_amount': 4000,
            'driver_name': 'Ravi',
            'driver_phone': '',
            'notes': '',
            'loaded_at': '2026-04-01T06:00:00.000000+00:00',
          }),
        ),
      );

      final result = await ds.createLoad(appLoad());

      final req = requests.single;
      expect(req.method, 'POST');
      expect(req.url.path, '/rest/v1/rpc/create_load');

      final body = sentBody(req);
      expect(body.keys.toSet(), {
        'p_id',
        'p_customer_id',
        'p_truck_id',
        'p_product_id',
        'p_quantity',
        'p_rate',
        'p_total_amount',
        'p_payment_status',
        'p_payment_method',
        'p_paid_amount',
        'p_unit',
        'p_driver_name',
        'p_driver_phone',
        'p_notes',
        'p_loaded_at',
        'p_labour_ids',
      });
      expect(body['p_id'], 'load-1');
      expect(body['p_customer_id'], 'cust-1');
      expect(body['p_truck_id'], 'truck-1');
      expect(body['p_product_id'], 'prod-1');
      expect(body['p_quantity'], 12.5);
      expect(body['p_rate'], 1000);
      expect(body['p_total_amount'], 12500);
      expect(body['p_payment_status'], 'partial');
      expect(body['p_payment_method'], 'upi');
      expect(body['p_paid_amount'], 4000);
      expect(body['p_unit'], 'cubicFeet');
      expect(body['p_driver_name'], 'Ravi');
      expect(body['p_loaded_at'], endsWith('Z'));
      expect(
        body.containsKey('p_challan_number'),
        isFalse,
        reason: 'the server assigns it',
      );

      expect(result['id'], 'load-1');
      expect(result['rate'], 1000);
      expect(result['paymentStatus'], 'partial');
      expect(result['challanNumber'], 'LQ-2026-0007');
    });
  });
}
