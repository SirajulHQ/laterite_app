import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/core/data/supabase_data_source.dart';
import 'package:quarry_manager/core/utils/error_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Request shapes for the payment RPCs and the refusal of bulk writes
/// (Step 7.7c), with a mocked HTTP client.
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

  Map<String, dynamic> paymentRow({String? loadId = 'load-1'}) => {
    'id': 'pay-1',
    'quarry_id': 'quarry-1',
    'customer_id': 'cust-1',
    'load_id': loadId,
    'amount': 400,
    'method': 'upi',
    'reference': null,
    'notes': null,
    'paid_at': '2026-04-01T12:30:00.5+00:00',
    'created_at': '2026-04-01T12:30:01.000000+00:00',
    'deleted_at': null,
  };

  Map<String, dynamic> sentBody(http.Request r) =>
      jsonDecode(r.body) as Map<String, dynamic>;

  group('recordPayment', () {
    test(
      'calls record_payment with the load and returns the server row',
      () async {
        final ds = sourceAnswering((_) => json(paymentRow()));

        final result = await ds.recordPayment({
          'id': 'pay-1',
          'customerId': 'cust-1',
          'loadId': 'load-1',
          'amount': 400,
          'method': 'upi',
          'reference': '',
          'notes': '',
          'paidAt': '2026-04-01T18:00:00.000000',
        });

        final req = requests.single;
        expect(req.method, 'POST');
        expect(req.url.path, '/rest/v1/rpc/record_payment');
        final body = sentBody(req);
        expect(body['p_id'], 'pay-1');
        expect(body['p_customer_id'], 'cust-1');
        expect(body['p_load_id'], 'load-1');
        expect(body['p_amount'], 400);
        expect(body['p_method'], 'upi');
        expect(
          body.keys.any((k) => k.contains('quarry')),
          isFalse,
          reason: 'the server takes the quarry from the session',
        );
        expect(result['id'], 'pay-1');
        expect(result['loadId'], 'load-1');
        expect(result['amount'], 400);
      },
    );

    test('a payment without a load is refused before any request', () async {
      final ds = sourceAnswering((_) => json(paymentRow(loadId: null)));

      await expectLater(
        ds.recordPayment({
          'id': 'pay-1',
          'customerId': 'cust-1',
          'loadId': '',
          'amount': 400,
          'method': 'cash',
          'paidAt': '2026-04-01T18:00:00.000000',
        }),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Choose an unpaid challan',
          ),
        ),
      );

      expect(requests, isEmpty);
    });

    test(
      'a server refusal reaches the caller with the server message',
      () async {
        final ds = sourceAnswering(
          (_) => json({
            'code': '22023',
            'message': 'That load does not belong to this customer',
          }, status: 400),
        );

        await expectLater(
          ds.recordPayment({
            'id': 'pay-1',
            'customerId': 'cust-1',
            'loadId': 'load-9',
            'amount': 400,
            'method': 'cash',
            'paidAt': '2026-04-01T18:00:00.000000',
          }),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'That load does not belong to this customer',
            ),
          ),
        );
      },
    );
  });

  group('softDeletePayment', () {
    test('calls soft_delete_payment and returns the deleted payment', () async {
      final ds = sourceAnswering((_) => json(paymentRow()));

      final row = await ds.softDeletePayment('pay-1');

      final req = requests.single;
      expect(req.method, 'POST');
      expect(req.url.path, '/rest/v1/rpc/soft_delete_payment');
      expect(sentBody(req), {'p_id': 'pay-1'});
      expect(row['id'], 'pay-1');
      expect(
        row['loadId'],
        'load-1',
        reason: 'which load the server re-synced',
      );
    });

    test('an already-deleted payment is the server\'s own error', () async {
      final ds = sourceAnswering(
        (_) => json({
          'code': 'P0002',
          'message': 'Payment not found in this quarry, or already deleted',
        }, status: 404),
      );

      Object? caught;
      try {
        await ds.softDeletePayment('pay-1');
      } catch (e) {
        caught = e;
      }
      expect(caught, isA<StateError>());
      expect(
        friendlyErrorMessage(caught!),
        'Payment not found in this quarry, or already deleted',
      );
    });
  });

  group('deleting a salary payment that mirrors an expense', () {
    test(
      'the server refuses and the message tells the user what to do',
      () async {
        final ds = sourceAnswering(
          (_) => json({
            'code': '42501',
            'message':
                'This salary payment comes from a salary expense. Delete the '
                'expense instead.',
          }, status: 403),
        );

        Object? caught;
        try {
          await ds.deleteLabourPayment('lab-1', 'exp-1');
        } catch (e) {
          caught = e;
        }

        expect(
          requests.single.url.path,
          '/rest/v1/rpc/soft_delete_salary_payment',
        );
        expect(sentBody(requests.single), {'p_id': 'exp-1'});
        expect(
          friendlyErrorMessage(caught!),
          'This salary payment comes from a salary expense. Delete the expense '
          'instead.',
        );
      },
    );
  });

  group('bulk writes', () {
    test('are refused against the server, with no request made', () async {
      final ds = sourceAnswering((_) => json([]));

      for (final write in [
        () => ds.writeLoads(const []),
        () => ds.writePayments(const []),
        () => ds.writeExpenses(const []),
      ]) {
        await expectLater(
          write(),
          throwsA(
            isA<UnsupportedError>().having(
              (e) => e.message,
              'message',
              'unbounded read/write is not allowed against the server',
            ),
          ),
        );
      }
      expect(requests, isEmpty);
    });

    test('still work for LocalDataSource (dev mode)', () async {
      SharedPreferences.setMockInitialValues({});
      final local = LocalDataSource(await LocalStore.create());

      await local.writeLoads([
        {'id': 'l1'},
      ]);
      await local.writePayments([
        {'id': 'p1'},
      ]);
      await local.writeExpenses([
        {'id': 'e1'},
      ]);

      expect((await local.readLoads()).single['id'], 'l1');
      expect((await local.readPayments()).single['id'], 'p1');
      expect((await local.readExpenses()).single['id'], 'e1');
    });
  });
}
