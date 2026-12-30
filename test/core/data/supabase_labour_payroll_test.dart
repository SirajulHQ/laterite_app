import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quarry_manager/core/data/supabase_data_source.dart';
import 'package:quarry_manager/core/utils/quarry_time.dart';
import 'package:quarry_manager/features/labour/model/labour.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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

  http.Response json(Object? body, {int status = 200}) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  Map<String, dynamic> body(http.Request request) =>
      jsonDecode(request.body) as Map<String, dynamic>;

  Map<String, dynamic> labourRow() => {
    'id': 'l1',
    'name': 'Worker',
    'phone': '',
    'role': 'Loader',
    'wage_type': 'daily',
    'wage_rate': 100,
    'wage_effective_from': '2026-10-24',
    'salary': 0,
    'ot_hours': 0,
    'ot_rate': 40,
    'legacy_ot_opening_hours': 0,
    'legacy_ot_opening_rate': 40,
    'created_at': '2026-10-24T00:00:00Z',
  };

  tearDown(() async {
    final open = client;
    client = null;
    await open?.dispose();
  });

  test('saveLabourWorker calls only the canonical worker RPC', () async {
    final source = sourceAnswering((_) => json(labourRow()));
    final result = await source.saveLabourWorker({
      'id': 'l1',
      'name': 'Worker',
      'phone': '',
      'role': 'Loader',
      'wageType': 'daily',
      'wageRate': 100,
      'otRate': 40,
      'wageEffectiveFrom': '2026-10-24',
    });

    expect(requests.single.url.path, '/rest/v1/rpc/save_labour_worker');
    expect(body(requests.single), {
      'p_id': 'l1',
      'p_name': 'Worker',
      'p_phone': '',
      'p_role': 'Loader',
      'p_wage_type': 'daily',
      'p_wage_rate': 100,
      'p_ot_rate': 40,
      'p_wage_effective_from': '2026-10-24',
    });
    expect(result['wageRate'], 100);
    expect(result['payments'], isEmpty);
  });

  test('attendance clear accepts the RPC null response', () async {
    final source = sourceAnswering((_) => json(null));
    final result = await source.setLabourAttendance(
      labourId: 'l1',
      date: '2026-10-24',
      status: null,
    );

    expect(requests.single.url.path, '/rest/v1/rpc/set_labour_attendance');
    expect(body(requests.single), {
      'p_labour_id': 'l1',
      'p_date': '2026-10-24',
      'p_status': null,
    });
    expect(result, isNull);
  });

  test('summary and ledger use exact RPC parameters and map rows', () async {
    var call = 0;
    final source = sourceAnswering((_) {
      call++;
      if (call == 1) {
        return json([
          {
            'labour_id': 'l1',
            'labour_name': 'Worker',
            'labour_role': 'Loader',
            'wage_type': 'daily',
            'wage_rate': 100,
            'period_start': '2026-10-01',
            'period_end': '2026-10-24',
            'needs_wage_review': false,
            'earned_units': 2,
            'base_earned': 200,
            'overtime_hours': 1,
            'overtime_pay': 40,
            'advances_total': 10,
            'partial_payments_total': 20,
            'pending': 210,
          },
        ]);
      }
      return json([
        {
          'entry_type': 'earned',
          'entry_id': null,
          'entry_date': '2026-10-24',
          'title': 'Base wages',
          'subtitle': '2 earned units',
          'amount': 200,
          'sort_date': '2026-10-24',
          'sort_at': '2026-10-23T18:30:00Z',
          'sort_priority': 30,
        },
      ]);
    });

    final summary = await source.readLabourPayrollSummary('2026-10-24');
    expect(summary.single['pending'], 210);
    final ledger = await source.readLabourWageLedgerPage(
      labourId: 'l1',
      asOf: '2026-10-24',
      offset: 20,
      limit: 20,
    );
    expect(ledger.single['entryType'], 'earned');
    expect(requests[0].url.path, '/rest/v1/rpc/labour_payroll_summary');
    expect(body(requests[0]), {'p_as_of': '2026-10-24'});
    expect(requests[1].url.path, '/rest/v1/rpc/labour_wage_ledger');
    expect(body(requests[1])['p_limit'], 21);
    expect(body(requests[1])['p_offset'], 20);
  });

  test(
    'payLabourWages calls the canonical payment RPC and maps settlement',
    () async {
      final source = sourceAnswering(
        (_) => json({
          'id': 'p1',
          'labour_id': 'l1',
          'amount': 100,
          'paid_at': '2026-10-24T12:00:00Z',
          'settles_through': '2026-10-24',
          'created_at': '2026-10-24T12:00:01Z',
          'note': 'full',
        }),
      );
      final result = await source.payLabourWages({
        'id': 'p1',
        'labourId': 'l1',
        'amount': 100,
        'paidAt': '2026-10-24T17:30:00+05:30',
        'note': 'full',
      });

      expect(requests.single.url.path, '/rest/v1/rpc/pay_labour_wages');
      expect(body(requests.single)['p_paid_at'], '2026-10-24T12:00:00.000Z');
      expect(result['labourId'], 'l1');
      expect(result['settlesThrough'], '2026-10-24');
    },
  );

  test('salary payment history is bounded and ordered per worker', () async {
    final source = sourceAnswering(
      (_) => json([
        {
          'id': 'p1',
          'labour_id': 'l1',
          'amount': 10,
          'paid_at': '2026-10-24T12:00:00Z',
          'settles_through': null,
          'created_at': '2026-10-24T12:00:00Z',
          'note': '',
        },
      ]),
    );
    final rows = await source.readSalaryPaymentsPage(
      labourId: 'l1',
      offset: 20,
      limit: 20,
    );

    final request = requests.single;
    expect(request.url.path, '/rest/v1/salary_payments');
    expect(request.url.queryParameters['labour_id'], 'eq.l1');
    expect(request.url.toString(), contains('offset=20'));
    expect(request.url.toString(), contains('limit=21'));
    expect(rows.single['labourId'], 'l1');
  });

  test(
    'legacy form edit uses only granted columns for cached unreviewed row',
    () async {
      var call = 0;
      final unreviewed = {
        ...labourRow(),
        'name': 'Old',
        'salary': 9000,
        'wage_rate': 0,
        'wage_effective_from': null,
      };
      final source = sourceAnswering((request) {
        call++;
        if (call == 1) return json([unreviewed]);
        if (call == 2) return json([]);
        return json({...unreviewed, ...body(request)});
      });
      await source.readLabour();
      requests.clear();
      final formShape =
          Labour(
            id: 'l1',
            name: 'Old',
            createdAt: DateTime(2026, 10, 24),
          ).copyWith(
            name: 'Edited',
            phone: '123',
            salary: 12000,
            otHours: 1,
            otRate: 55,
          );

      final saved = await source.saveLabourWorker(formShape.toJson());

      expect(requests.single.method, 'PATCH');
      expect(requests.single.url.path, '/rest/v1/labour');
      expect(body(requests.single), {
        'name': 'Edited',
        'phone': '123',
        'role': 'Other',
        'ot_rate': 55,
      });
      expect(saved['salary'], 9000);
      expect(saved['wageRate'], 0);
      expect(saved['wageEffectiveFrom'], isNull);
    },
  );

  test(
    'legacy form shape rejects a new unreviewed worker before I/O',
    () async {
      final source = sourceAnswering((_) => json(null));
      final formShape = Labour(
        id: 'new-form',
        name: '',
        createdAt: DateTime(2026, 10, 24),
      ).copyWith(name: 'New', salary: 1000, otHours: 1, otRate: 20);

      await expectLater(
        source.saveLabourWorker(formShape.toJson()),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('new worker needs a canonical wage review'),
          ),
        ),
      );
      expect(requests, isEmpty);
    },
  );

  test('payroll page bounds and future ledger fail before I/O', () async {
    final source = sourceAnswering((_) => json([]));
    final tomorrow = QuarryTime.today().add(const Duration(days: 1));
    final tomorrowKey =
        '${tomorrow.year.toString().padLeft(4, '0')}-'
        '${tomorrow.month.toString().padLeft(2, '0')}-'
        '${tomorrow.day.toString().padLeft(2, '0')}';

    await expectLater(
      source.readLabourWageLedgerPage(
        labourId: 'l1',
        asOf: tomorrowKey,
        offset: 0,
        limit: 20,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      source.readLabourWageLedgerPage(
        labourId: 'l1',
        asOf: '2020-01-01',
        offset: 0,
        limit: 200,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      source.readSalaryPaymentsPage(labourId: 'l1', offset: -1, limit: 20),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      source.readSalaryPaymentsPage(labourId: 'l1', offset: 0, limit: 200),
      throwsA(isA<StateError>()),
    );
    expect(requests, isEmpty);
  });
}
