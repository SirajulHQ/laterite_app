import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/core/data/supabase_data_source.dart';
import 'package:quarry_manager/core/utils/startup_probe.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';

/// The guard against the eager load coming back (Step 7.8).
///
/// Server startup reads master data only. Local startup additionally reads its
/// bounded on-device expense list to reconcile salary mirrors before loading
/// the four masters. Transaction screens still page server data on demand.

/// Records every collection read and write the repository issues.
class _Audit extends LocalDataSource {
  _Audit(super.store);

  final List<String> calls = [];
  String? failRead;

  Future<T> _track<T>(String name, Future<T> Function() run) {
    calls.add(name);
    if (failRead == name) {
      return Future<T>.error(StateError('$name failed'));
    }
    return run();
  }

  @override
  Future<List<Map<String, dynamic>>> readProducts() =>
      _track('readProducts', super.readProducts);
  @override
  Future<List<Map<String, dynamic>>> readCustomers() =>
      _track('readCustomers', super.readCustomers);
  @override
  Future<List<Map<String, dynamic>>> readTrucks() =>
      _track('readTrucks', super.readTrucks);
  @override
  Future<List<Map<String, dynamic>>> readLabour() =>
      _track('readLabour', super.readLabour);
  @override
  Future<List<Map<String, dynamic>>> readLoads() =>
      _track('readLoads', super.readLoads);
  @override
  Future<List<Map<String, dynamic>>> readPayments() =>
      _track('readPayments', super.readPayments);
  @override
  Future<List<Map<String, dynamic>>> readExpenses() =>
      _track('readExpenses', super.readExpenses);
  @override
  Future<void> writeLoads(List<Map<String, dynamic>> value) =>
      _track('writeLoads', () => super.writeLoads(value));
  @override
  Future<void> writePayments(List<Map<String, dynamic>> value) =>
      _track('writePayments', () => super.writePayments(value));
  @override
  Future<void> writeExpenses(List<Map<String, dynamic>> value) =>
      _track('writeExpenses', () => super.writeExpenses(value));
}

Future<_Audit> _auditSource() async {
  SharedPreferences.setMockInitialValues({});
  return _Audit(await LocalStore.create());
}

void main() {
  const masters = ['readProducts', 'readCustomers', 'readTrucks', 'readLabour'];
  const localInitReads = ['readExpenses', 'readLabour', ...masters];

  tearDown(() {
    StartupProbe.enabled = false;
  });

  group('init() against the data source', () {
    test(
      'reconciles local salary expenses then reads each master once',
      () async {
        final ds = await _auditSource();
        // Local starts with demo data flags unset; settle them so the one-off
        // legacy purge (a separate, Local-only path) is not part of this audit.
        await ds.setSeeded(true);
        await ds.setDemoPurged(true);

        await QuarryRepository(ds).init();

        expect(ds.calls.toSet(), localInitReads.toSet());
        expect(ds.calls, hasLength(localInitReads.length), reason: 'once each');
        for (final bulk in [
          'readLoads',
          'readPayments',
          'writeLoads',
          'writePayments',
          'writeExpenses',
        ]) {
          expect(ds.calls, isNot(contains(bulk)), reason: '$bulk at startup');
        }
      },
    );

    test('a refresh reads the same four and nothing else', () async {
      final ds = await _auditSource();
      await ds.setSeeded(true);
      await ds.setDemoPurged(true);
      final repo = QuarryRepository(ds);
      await repo.init();
      ds.calls.clear();

      await repo.refresh();

      expect(ds.calls.toSet(), masters.toSet());
      expect(ds.calls, hasLength(masters.length));
    });

    for (final failing in localInitReads.toSet()) {
      test(
        'a failing $failing fails init and leaves nothing half-loaded',
        () async {
          final ds = await _auditSource();
          await ds.setSeeded(true);
          await ds.setDemoPurged(true);
          ds.failRead = failing;
          final repo = QuarryRepository(ds);

          await expectLater(
            repo.init(),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'message',
                '$failing failed',
              ),
            ),
          );

          expect(repo.products, isEmpty);
          expect(repo.customers, isEmpty);
          expect(repo.trucks, isEmpty);
          expect(repo.labour, isEmpty);
        },
      );
    }

    test('the startup probe reports 5 requests', () async {
      final ds = await _auditSource();
      await ds.setSeeded(true);
      await ds.setDemoPurged(true);
      final lines = <String>[];
      final previousSink = StartupProbe.sink;
      addTearDown(() => StartupProbe.sink = previousSink);
      StartupProbe.sink = lines.add;
      StartupProbe.enabled = true;

      await QuarryRepository(ds).init();

      final total = lines.firstWhere((l) => l.contains('TOTAL'));
      expect(total, contains('5 requests'));
      final reads = lines.where(
        (l) => l.contains('rows,') && !l.contains('TOTAL'),
      );
      expect(
        reads.map((l) => RegExp(r'init\] ([^:]+):').firstMatch(l)!.group(1)),
        unorderedEquals([
          'products',
          'customers',
          'trucks',
          'labour+salary_payments',
        ]),
      );
      expect(
        lines.any((l) => l.contains('loads') || l.contains('expenses')),
        isFalse,
        reason: 'nothing logs loads, payments or expenses at startup',
      );
    });
  });

  group('init() against the server, counted as HTTP requests', () {
    late SupabaseClient client;
    late List<http.Request> requests;

    Future<QuarryRepository> repoWith({String? failPath}) async {
      requests = [];
      final mock = MockClient((request) async {
        requests.add(request);
        final failed = failPath != null && request.url.path.endsWith(failPath);
        return http.Response(
          failed ? jsonEncode({'message': 'boom'}) : '[]',
          failed ? 500 : 200,
          headers: {'content-type': 'application/json; charset=utf-8'},
          request: request,
        );
      });
      client = SupabaseClient(
        'http://localhost:54321',
        'test-anon-key',
        httpClient: mock,
      );
      return QuarryRepository(SupabaseDataSource(client, 'quarry-1'));
    }

    tearDown(() async => client.dispose());

    test(
      'exactly five requests, none for loads, payments or expenses',
      () async {
        final repo = await repoWith();

        await repo.init();

        final paths = requests.map((r) => r.url.path).toList()..sort();
        expect(paths, [
          '/rest/v1/customers',
          '/rest/v1/labour',
          '/rest/v1/products',
          '/rest/v1/salary_payments',
          '/rest/v1/trucks',
        ]);
        expect(requests.every((r) => r.method == 'GET'), isTrue);
      },
    );

    test('a failing master read fails init', () async {
      final repo = await repoWith(failPath: '/trucks');

      await expectLater(repo.init(), throwsA(isA<PostgrestException>()));

      expect(repo.products, isEmpty);
      expect(repo.trucks, isEmpty);
    });
  });

  group('the server refuses the unbounded reads', () {
    test(
      'readLoads, readPayments and readExpenses throw before any request',
      () async {
        final seen = <http.Request>[];
        final client = SupabaseClient(
          'http://localhost:54321',
          'test-anon-key',
          httpClient: MockClient((request) async {
            seen.add(request);
            return http.Response('[]', 200, request: request);
          }),
        );
        addTearDown(client.dispose);
        final ds = SupabaseDataSource(client, 'quarry-1');

        for (final read in [ds.readLoads, ds.readPayments, ds.readExpenses]) {
          await expectLater(
            read(),
            throwsA(
              isA<UnsupportedError>().having(
                (e) => e.message,
                'message',
                'unbounded read is not allowed against the server',
              ),
            ),
          );
        }
        expect(seen, isEmpty);
      },
    );
  });
}
