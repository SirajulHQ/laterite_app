import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/core/data/supabase_data_source.dart';
import 'package:quarry_manager/core/data/supabase_mapper.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Per-row expense writes (Step 7.7a-1) on [SupabaseDataSource] and
/// [LocalDataSource].
void main() {
  group('SupabaseDataSource insertExpense / updateExpense', () {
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

    Map<String, dynamic> appExpense({
      String id = 'exp-1',
      String category = 'fuel',
      double amount = 1800.5,
      String? labourId,
      double otHours = 0,
      double? quantity,
      double? rate,
    }) => {
      'id': id,
      'category': category,
      'title': 'Diesel',
      'amount': amount,
      'hours': 0,
      'hourlyRate': 0,
      'notes': '',
      'billImagePath': '',
      'spentAt': '2026-04-02T10:45:00.000000',
      'createdAt': '2026-04-02T10:45:01.000000',
      'labourId': labourId ?? '',
      'otHours': otHours,
      'quantity': quantity,
      'rate': rate,
    };

    Map<String, dynamic> serverRow(
      Map<String, dynamic> body, {
      String createdAt = '2026-04-02T05:15:01.000000+00:00',
    }) => {
      ...body,
      'quarry_id': 'quarry-1',
      'created_at': createdAt,
      'deleted_at': null,
    };

    Map<String, dynamic> sentBody(http.Request request) =>
        jsonDecode(request.body) as Map<String, dynamic>;

    group('insertExpense', () {
      test(
        'POSTs quarry_id and snake_case columns, returns the mapped row',
        () async {
          final ds = sourceAnswering((request) {
            final body = sentBody(request);
            return json(serverRow(body));
          });

          final result = await ds.insertExpense(appExpense());

          final req = requests.single;
          expect(req.method, 'POST');
          expect(req.url.path, '/rest/v1/expenses');
          final body = sentBody(req);
          expect(body['id'], 'exp-1');
          expect(body['quarry_id'], 'quarry-1');
          expect(body['category'], 'fuel');
          expect(body['title'], 'Diesel');
          expect(body['amount'], 1800.5);
          expect(body['hourly_rate'], 0);
          expect(body['bill_image_path'], '');
          expect(body['spent_at'], isA<String>());
          expect(body['spent_at'], endsWith('Z'), reason: 'sent as UTC');
          expect(body['labour_id'], isNull, reason: 'empty becomes null');
          expect(body.containsKey('created_at'), isFalse);
          expect(body.containsKey('spentAt'), isFalse);

          expect(result['id'], 'exp-1');
          expect(result['category'], 'fuel');
          expect(result.containsKey('quarry_id'), isFalse, reason: 'camelCase');
          expect(result['createdAt'], isNotNull);
        },
      );

      test('sends Padhaar quantity and rate', () async {
        final ds = sourceAnswering((r) => json(serverRow(sentBody(r))));

        final result = await ds.insertExpense(
          appExpense(
            id: 'exp-pad',
            category: 'padhaar',
            quantity: 12.5,
            rate: 40,
          ),
        );

        final body = sentBody(requests.single);
        expect(body['category'], 'padhaar');
        expect(body['quantity'], 12.5);
        expect(body['rate'], 40);
        expect(result['quantity'], 12.5);
        expect(result['rate'], 40);
      });

      test('sends salary labour_id and ot_hours', () async {
        final ds = sourceAnswering((r) => json(serverRow(sentBody(r))));

        final result = await ds.insertExpense(
          appExpense(
            id: 'exp-sal',
            category: 'salary',
            labourId: 'lab-1',
            otHours: 3.5,
          ),
        );

        final body = sentBody(requests.single);
        expect(body['category'], 'salary');
        expect(body['labour_id'], 'lab-1');
        expect(body['ot_hours'], 3.5);
        expect(result['labourId'], 'lab-1');
        expect(result['otHours'], 3.5);
      });

      test('a server error throws', () async {
        final ds = sourceAnswering(
          (_) => json({
            'code': '42501',
            'message': 'new row violates row-level security policy',
          }, status: 403),
        );
        await expectLater(
          ds.insertExpense(appExpense()),
          throwsA(isA<PostgrestException>()),
        );
      });
    });

    group('updateExpense', () {
      test(
        'PATCHes by id without id, quarry_id or created_at in the body',
        () async {
          final ds = sourceAnswering((request) {
            final body = sentBody(request);
            return json([
              serverRow({...body, 'id': 'exp-1'}),
            ]);
          });

          final result = await ds.updateExpense(
            appExpense(category: 'fuel', amount: 2500),
          );

          final req = requests.single;
          expect(req.method, 'PATCH');
          expect(req.url.path, '/rest/v1/expenses');
          expect(req.url.queryParameters['id'], 'eq.exp-1');

          final body = sentBody(req);
          expect(body.containsKey('id'), isFalse);
          expect(body.containsKey('quarry_id'), isFalse);
          expect(body.containsKey('created_at'), isFalse);
          expect(
            body,
            SupabaseRowMapper.expenseUpdateRow(appExpense(amount: 2500)),
          );
          expect(body['amount'], 2500);

          expect(result['id'], 'exp-1');
          expect(result['amount'], 2500);
          expect(result['category'], 'fuel');
          expect(
            result['createdAt'],
            SupabaseRowMapper.expenseFromRow({
              'created_at': '2026-04-02T05:15:01.000000+00:00',
            })['createdAt'],
            reason: 'createdAt comes from the server row',
          );
        },
      );

      test(
        'sends Padhaar quantity/rate and salary labour_id/ot_hours',
        () async {
          final ds = sourceAnswering(
            (r) => json([serverRow(sentBody(r)..['id'] = 'x')]),
          );

          await ds.updateExpense(
            appExpense(category: 'padhaar', quantity: 7, rate: 55),
          );
          var body = sentBody(requests.single);
          expect(body['quantity'], 7);
          expect(body['rate'], 55);

          await ds.updateExpense(
            appExpense(category: 'salary', labourId: 'lab-2', otHours: 2),
          );
          body = sentBody(requests.last);
          expect(body['labour_id'], 'lab-2');
          expect(body['ot_hours'], 2);
        },
      );

      test('no returned row throws "This expense no longer exists"', () async {
        final ds = sourceAnswering((_) => json([]));

        await expectLater(
          ds.updateExpense(appExpense()),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'This expense no longer exists',
            ),
          ),
        );
      });

      test(
        'a server error throws and is not read as "no longer exists"',
        () async {
          final ds = sourceAnswering(
            (_) => json({
              'code': 'PGRST301',
              'message': 'JWT expired',
            }, status: 401),
          );
          await expectLater(
            ds.updateExpense(appExpense()),
            throwsA(isA<PostgrestException>()),
          );
        },
      );
    });
  });

  group('LocalDataSource insertExpense / updateExpense', () {
    late LocalDataSource ds;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      ds = LocalDataSource(await LocalStore.create());
    });

    Map<String, dynamic> expense(
      String id, {
      double amount = 100,
      String createdAt = '2026-04-01T06:00:00.000000',
    }) => {
      'id': id,
      'category': 'fuel',
      'title': '',
      'amount': amount,
      'hours': 0,
      'hourlyRate': 0,
      'notes': '',
      'billImagePath': '',
      'spentAt': '2026-04-01T06:00:00.000000',
      'createdAt': createdAt,
      'labourId': '',
      'otHours': 0,
      'quantity': null,
      'rate': null,
    };

    test('insert returns the row and stores it', () async {
      final result = await ds.insertExpense(expense('e1'));

      expect(result['id'], 'e1');
      expect((await ds.readExpenses()).map((e) => e['id']), ['e1']);
    });

    test('update changes only that row', () async {
      await ds.insertExpense(expense('e1', amount: 100));
      await ds.insertExpense(expense('e2', amount: 200));

      final result = await ds.updateExpense(
        expense('e1', amount: 999, createdAt: 'ignored'),
      );

      expect(result['amount'], 999);
      expect(
        result['createdAt'],
        '2026-04-01T06:00:00.000000',
        reason: 'createdAt is frozen',
      );
      final rows = await ds.readExpenses();
      expect(rows, hasLength(2));
      expect(rows.firstWhere((e) => e['id'] == 'e1')['amount'], 999);
      expect(rows.firstWhere((e) => e['id'] == 'e2')['amount'], 200);
    });

    test('update of a missing id throws', () async {
      await ds.insertExpense(expense('e1'));

      await expectLater(
        ds.updateExpense(expense('missing')),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'This expense no longer exists',
          ),
        ),
      );
      expect(await ds.readExpenses(), hasLength(1));
    });
  });
}
