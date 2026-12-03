import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:laterite_app/core/data/local_data_source.dart';
import 'package:laterite_app/core/data/local_store.dart';
import 'package:laterite_app/core/data/quarry_data_source.dart';
import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/core/utils/error_helper.dart';
import 'package:laterite_app/features/auth/model/permissions.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/loading/model/load_entry.dart';

import '../../../helpers/failing_data_source.dart';

/// Step 7.7b: the load write path in the repository.
///
/// The server is the source of truth. Memory and listeners change only after
/// the data source confirms, in one synchronous step, and from the row the
/// server returned.

/// Local data source that counts what the repository asks of it.
class _Recording extends LocalDataSource {
  _Recording(super.store);

  int creates = 0;
  int updates = 0;
  int softDeletes = 0;
  int wholeTablePaymentReads = 0;
  int paymentsForLoadReads = 0;
  bool failPaymentsForLoad = false;

  /// Forget everything done so far (setup, init).
  void resetCounts() {
    creates = updates = softDeletes = 0;
    wholeTablePaymentReads = paymentsForLoadReads = 0;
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

  @override
  Future<List<Map<String, dynamic>>> readPaymentsForLoad(String loadId) async {
    paymentsForLoadReads++;
    if (failPaymentsForLoad) throw StateError('payments read failed');
    final before = wholeTablePaymentReads;
    final rows = await super.readPaymentsForLoad(loadId);
    // Local builds the per-load read on top of its whole table; that is its
    // own business, not a repository read.
    wholeTablePaymentReads = before;
    return rows;
  }
}

/// A server that reconciles on create and normalises on update, so the tests
/// can tell the returned row from the input.
class _Reconciling extends _Recording {
  _Reconciling(super.store);

  @override
  Future<Map<String, dynamic>> createLoad(Map<String, dynamic> input) async {
    final row = await super.createLoad(input);
    return {...row, 'paymentStatus': 'partial', 'paidAmount': 400.0};
  }

  @override
  Future<Map<String, dynamic>> updateLoad(Map<String, dynamic> row) async {
    final updated = await super.updateLoad(row);
    return {...updated, 'notes': 'set by the server', 'paidAmount': 250.0};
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
      expect(repo.loads, hasLength(1), reason: 'an edit never adds a row');
      expect(repo.loads.single.notes, 'edited');
      expect(repo.loads.single.totalAmount, 1200);
    });

    test('the challan number is unchanged by an edit', () async {
      final (repo, _) = await _localRepo(_Recording.new);
      final created = await _create(repo);
      expect(created.challanNumber, startsWith('LQ-'));

      await repo.updateLoad(created.copyWith(challanNumber: 'LQ-9999-9999'));

      expect(repo.loads.single.challanNumber, created.challanNumber);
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
        expect(repo.loads.firstWhere((l) => l.id == a.id).notes, 'edited');
        expect(repo.loads.firstWhere((l) => l.id == b.id).notes, '');
      },
    );

    test(
      'a load that no longer exists throws a clear message, changes nothing',
      () async {
        final (repo, _) = await buildFailingRepository();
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
        expect(repo.loads.map((l) => l.id), [kept.id]);
        expect(notified, 0);
      },
    );

    test(
      'memory shows the row the server returned, not the form input',
      () async {
        final (repo, _) = await _localRepo(_Reconciling.new);
        final created = await _create(repo);

        await repo.updateLoad(created.copyWith(notes: 'typed in the form'));

        expect(repo.loads.single.notes, 'set by the server');
        expect(repo.loads.single.paidAmount, 250);
      },
    );

    test('memory and listeners wait for the server to confirm', () async {
      final ds = _Gated();
      final repo = QuarryRepository(ds, canWrite: true);
      await repo.init();
      final created = await _create(repo);
      var notified = 0;
      repo.addListener(() => notified++);

      ds.hold = Completer<void>();
      final pending = repo.updateLoad(created.copyWith(notes: 'edited'));
      await Future<void>.delayed(Duration.zero);
      expect(
        repo.loads.single.notes,
        '',
        reason: 'nothing before confirmation',
      );
      expect(notified, 0);

      ds.hold!.complete();
      await pending;
      expect(repo.loads.single.notes, 'edited');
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
        final (repo, _) = await _localRepo(_Recording.new);

        final created = await _create(repo);

        expect(created.challanNumber, matches(RegExp(r'^LQ-\d{4}-\d{4}$')));
        expect(repo.loads.single.id, created.id);
        expect(repo.loads.single.challanNumber, created.challanNumber);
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
      expect(repo.loads.single.paymentStatus, PaymentStatus.partial);
    });

    test(
      'money collected at loading: one per-load read, never the whole table',
      () async {
        final (repo, ds) = await _localRepo(_Recording.new);

        final created = await _create(
          repo,
          status: PaymentStatus.paid,
          paid: 1000,
        );

        expect(ds.paymentsForLoadReads, 1);
        expect(ds.wholeTablePaymentReads, 0, reason: 'no whole-table re-read');
        final mine = repo.payments
            .where((p) => p.loadId == created.id)
            .toList();
        expect(mine, hasLength(1));
        expect(mine.single.amount, 1000);
        expect(mine.single.notes, 'Collected at loading');
      },
    );

    test('credit or nothing collected reads no payments at all', () async {
      final (repo, ds) = await _localRepo(_Recording.new);

      await _create(repo);
      await _create(
        repo,
        status: PaymentStatus.paid,
        method: PaymentMethod.credit,
      );

      expect(ds.paymentsForLoadReads, 0);
      expect(ds.wholeTablePaymentReads, 0);
    });

    test(
      'a failed payments read does not fail a load the server saved',
      () async {
        final (repo, ds) = await _localRepo(_Recording.new);
        ds.failPaymentsForLoad = true;
        var notified = 0;
        repo.addListener(() => notified++);

        final created = await _create(
          repo,
          status: PaymentStatus.paid,
          paid: 1000,
        );

        expect(repo.loads.map((l) => l.id), [created.id]);
        expect(notified, 1);
      },
    );

    test('memory and listeners wait for the server to confirm', () async {
      final ds = _Gated();
      final repo = QuarryRepository(ds, canWrite: true);
      await repo.init();
      var notified = 0;
      repo.addListener(() => notified++);

      ds.hold = Completer<void>();
      final pending = _create(repo);
      await Future<void>.delayed(Duration.zero);
      expect(repo.loads, isEmpty);
      expect(notified, 0);

      ds.hold!.complete();
      final created = await pending;
      expect(repo.loads.map((l) => l.id), [created.id]);
      expect(notified, 1);
    });
  });

  group('deleteLoad', () {
    test(
      'the cascade in memory matches the server: load and its payments go',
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
        expect(repo.payments, hasLength(2));
        var notified = 0;
        repo.addListener(() => notified++);

        await repo.deleteLoad(withMoney.id);

        expect(notified, 1);
        expect(repo.loads.map((l) => l.id), [other.id]);
        expect(repo.payments.map((p) => p.loadId), [other.id]);
        // What the data source holds agrees with memory.
        expect((await ds.readLoads()).map((l) => l['id']), [other.id]);
        expect((await ds.readPayments()).map((p) => p['loadId']), [other.id]);
      },
    );
  });
}
