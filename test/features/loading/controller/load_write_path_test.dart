import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/core/data/quarry_data_source.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/error_helper.dart';
import 'package:quarry_manager/features/auth/model/permissions.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/loading/model/load_entry.dart';

import '../../../helpers/failing_data_source.dart';

/// The load write path in the repository (Step 7.7b, rewritten for 7.8).
///
/// The server is the source of truth and the repository holds no loads or
/// payments. Listeners are told only after the data source confirms; what a
/// write did is checked on the data source's own rows or by id.

/// Local data source that counts what the repository asks of it.
class _Recording extends LocalDataSource {
  _Recording(super.store);

  int creates = 0;
  int updates = 0;
  int softDeletes = 0;
  int wholeTablePaymentReads = 0;

  /// Forget everything done so far (setup, init).
  void resetCounts() {
    creates = updates = softDeletes = wholeTablePaymentReads = 0;
  }

  @override
  Future<Map<String, dynamic>> createLoad(Map<String, dynamic> input) async {
    creates++;
    final before = wholeTablePaymentReads;
    final row = await super.createLoad(input);
    // Local records the collected payment itself, reading its own table; that
    // is the server's job here, not a repository read.
    wholeTablePaymentReads = before;
    return row;
  }

  @override
  Future<Map<String, dynamic>> updateLoad(Map<String, dynamic> row) {
    updates++;
    return super.updateLoad(row);
  }

  @override
  Future<void> softDelete(QuarryCollection collection, String id) {
    softDeletes++;
    return super.softDelete(collection, id);
  }

  @override
  Future<List<Map<String, dynamic>>> readPayments() {
    wholeTablePaymentReads++;
    return super.readPayments();
  }
}

/// A server that reconciles on create, so the tests can tell the returned row
/// from the input.
class _Reconciling extends _Recording {
  _Reconciling(super.store);

  @override
  Future<Map<String, dynamic>> createLoad(Map<String, dynamic> input) async {
    final row = await super.createLoad(input);
    return {...row, 'paymentStatus': 'partial', 'paidAmount': 400.0};
  }
}

/// Failing data source whose create/update wait while [hold] is set.
class _Gated extends FailingDataSource {
  Completer<void>? hold;

  @override
  Future<Map<String, dynamic>> createLoad(Map<String, dynamic> input) async {
    await hold?.future;
    return super.createLoad(input);
  }

  @override
  Future<Map<String, dynamic>> updateLoad(Map<String, dynamic> row) async {
    await hold?.future;
    return super.updateLoad(row);
  }
}

final _day = DateTime(2026, 4, 1, 9);

LoadEntry _load(String id, {double total = 1000}) => LoadEntry(
  id: id,
  customerId: 'c1',
  truckId: 't1',
  productId: 'p1',
  quantity: 10,
  unit: 'truckLoad',
  rate: 100,
  totalAmount: total,
  paymentStatus: PaymentStatus.credit,
  loadedAt: _day,
);

Future<LoadEntry> _create(
  QuarryRepository repo, {
  double total = 1000,
  PaymentStatus status = PaymentStatus.credit,
  PaymentMethod method = PaymentMethod.cash,
  double paid = 0,
  DateTime? loadedAt,
}) => repo.createLoad(
  customerId: 'c1',
  truckId: 't1',
  productId: 'p1',
  driverName: '',
  driverPhone: '',
  quantity: 10,
  unit: 'truckLoad',
  rate: 100,
  totalAmount: total,
  paymentStatus: status,
  paymentMethod: method,
  paidAmount: paid,
  loadedAt: loadedAt ?? _day,
);

Future<(QuarryRepository, T)> _localRepo<T extends _Recording>(
  T Function(LocalStore) make, {
  bool canWrite = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  final ds = make(await LocalStore.create());
  final repo = QuarryRepository(ds, canWrite: canWrite);
  await repo.init();
  ds.resetCounts();
  return (repo, ds);
}

void main() {
  group('updateLoad', () {
    test('an edit is sent as an update, never as a create', () async {
      final (repo, ds) = await _localRepo(_Recording.new);
      final created = await _create(repo);
      ds.resetCounts();

      await repo.updateLoad(
        created.copyWith(notes: 'edited', totalAmount: 1200),
      );

      expect((ds.creates, ds.updates), (0, 1));
      final rows = await ds.readLoads();
      expect(rows, hasLength(1), reason: 'an edit never adds a row');
      expect(rows.single['notes'], 'edited');
      expect(rows.single['totalAmount'], 1200);
    });

    test('the challan number is unchanged by an edit', () async {
      final (repo, _) = await _localRepo(_Recording.new);
      final created = await _create(repo);
      expect(created.challanNumber, startsWith('LQ-'));

      await repo.updateLoad(created.copyWith(challanNumber: 'LQ-9999-9999'));

      expect(
        (await repo.fetchLoad(created.id))!.challanNumber,
        created.challanNumber,
      );
    });

    test(
      'a confirmed update changes that load only and notifies once',
      () async {
        final (repo, _) = await buildFailingRepository();
        final a = await _create(repo, loadedAt: _day);
        final b = await _create(
          repo,
          loadedAt: _day.add(const Duration(hours: 1)),
        );
        var notified = 0;
        repo.addListener(() => notified++);

        await repo.updateLoad(a.copyWith(notes: 'edited'));

        expect(notified, 1);
        expect((await repo.fetchLoad(a.id))!.notes, 'edited');
        expect((await repo.fetchLoad(b.id))!.notes, '');
      },
    );

    test(
      'a load that no longer exists throws a clear message, changes nothing',
      () async {
        final (repo, ds) = await buildFailingRepository();
        final kept = await _create(repo);
        var notified = 0;
        repo.addListener(() => notified++);

        Object? caught;
        try {
          await repo.updateLoad(_load('gone', total: 5));
        } catch (e) {
          caught = e;
        }

        expect(caught, isA<StateError>());
        expect(friendlyErrorMessage(caught!), 'This load no longer exists');
        expect((await ds.readLoads()).map((l) => l['id']), [kept.id]);
        expect(notified, 0);
      },
    );

    test('listeners wait for the server to confirm', () async {
      final ds = _Gated();
      final repo = QuarryRepository(ds, canWrite: true);
      await repo.init();
      final created = await _create(repo);
      var notified = 0;
      repo.addListener(() => notified++);

      ds.hold = Completer<void>();
      final pending = repo.updateLoad(created.copyWith(notes: 'edited'));
      await Future<void>.delayed(Duration.zero);
      expect(notified, 0, reason: 'nothing before confirmation');
      expect((await repo.fetchLoad(created.id))!.notes, '');

      ds.hold!.complete();
      await pending;
      expect((await repo.fetchLoad(created.id))!.notes, 'edited');
      expect(notified, 1);
    });

    test('read-only is refused before the data source is touched', () async {
      final (repo, ds) = await _localRepo(_Recording.new, canWrite: false);

      await expectLater(
        repo.updateLoad(_load('l1')),
        throwsA(isA<PermissionDenied>()),
      );
      await expectLater(
        repo.deleteLoad('l1'),
        throwsA(isA<PermissionDenied>()),
      );
      await expectLater(_create(repo), throwsA(isA<PermissionDenied>()));

      expect((ds.creates, ds.updates, ds.softDeletes), (0, 0, 0));
    });
  });

  group('createLoad', () {
    test(
      'returns the server row, with the server-set challan number',
      () async {
        final (repo, ds) = await _localRepo(_Recording.new);

        final created = await _create(repo);

        expect(created.challanNumber, matches(RegExp(r'^LQ-\d{4}-\d{4}$')));
        final stored = await ds.readLoads();
        expect(stored.single['id'], created.id);
        expect(stored.single['challanNumber'], created.challanNumber);
      },
    );

    test('returns the server-set payment status, not the form input', () async {
      final (repo, _) = await _localRepo(_Reconciling.new);

      final created = await _create(
        repo,
        status: PaymentStatus.paid,
        paid: 1000,
      );

      expect(created.paymentStatus, PaymentStatus.partial);
      expect(created.paidAmount, 400);
    });

    test(
      'money collected at loading: the repository reads no payments',
      () async {
        final (repo, ds) = await _localRepo(_Recording.new);

        final created = await _create(
          repo,
          status: PaymentStatus.paid,
          paid: 1000,
        );

        expect(ds.wholeTablePaymentReads, 0, reason: 'no payments re-read');
        // The server (here Local) recorded the payment on its own.
        final stored = await ds.readPayments();
        expect(stored, hasLength(1));
        expect(stored.single['loadId'], created.id);
        expect(stored.single['notes'], 'Collected at loading');
      },
    );

    test('credit or nothing collected reads no payments either', () async {
      final (repo, ds) = await _localRepo(_Recording.new);

      await _create(repo);
      await _create(
        repo,
        status: PaymentStatus.paid,
        method: PaymentMethod.credit,
      );

      expect(ds.wholeTablePaymentReads, 0);
    });

    test('notifies once, and only after the server confirms', () async {
      final ds = _Gated();
      final repo = QuarryRepository(ds, canWrite: true);
      await repo.init();
      var notified = 0;
      repo.addListener(() => notified++);

      ds.hold = Completer<void>();
      final pending = _create(repo);
      await Future<void>.delayed(Duration.zero);
      expect(await ds.readLoads(), isEmpty);
      expect(notified, 0);

      ds.hold!.complete();
      final created = await pending;
      expect((await ds.readLoads()).map((l) => l['id']), [created.id]);
      expect(notified, 1);
    });
  });

  group('deleteLoad', () {
    test(
      'the server cascade: the load and its payments go, once notified',
      () async {
        final (repo, ds) = await _localRepo(_Recording.new);
        final withMoney = await _create(
          repo,
          status: PaymentStatus.paid,
          paid: 1000,
        );
        final other = await _create(
          repo,
          status: PaymentStatus.paid,
          paid: 500,
          loadedAt: _day.add(const Duration(hours: 1)),
        );
        expect(await ds.readPayments(), hasLength(2));
        var notified = 0;
        repo.addListener(() => notified++);

        await repo.deleteLoad(withMoney.id);

        expect(notified, 1);
        expect((await ds.readLoads()).map((l) => l['id']), [other.id]);
        expect((await ds.readPayments()).map((p) => p['loadId']), [other.id]);
      },
    );
  });
}
