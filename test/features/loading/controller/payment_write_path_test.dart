import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:laterite_app/core/data/local_data_source.dart';
import 'package:laterite_app/core/data/local_store.dart';
import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/features/auth/model/permissions.dart';
import 'package:laterite_app/features/expenses/model/expense.dart';
import 'package:laterite_app/features/labour/model/labour.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/loading/model/load_entry.dart';
import 'package:laterite_app/features/payments/model/payment.dart';

import '../../../helpers/failing_data_source.dart';

/// Step 7.7c: the payment write path in the repository.
///
/// record_payment and soft_delete_payment re-sync the linked load on the
/// server. The repository applies the server's payment and reads back that
/// one load by id; it never recomputes status itself.

/// Local data source that counts what the repository asks of it.
class _Recording extends LocalDataSource {
  _Recording(super.store);

  int recordPayments = 0;
  int softDeletePayments = 0;
  int labourRecords = 0;
  int labourDeletes = 0;
  final List<String> fetchedLoadIds = [];
  bool failFetchLoad = false;

  @override
  Future<Map<String, dynamic>> recordPayment(Map<String, dynamic> input) {
    recordPayments++;
    return super.recordPayment(input);
  }

  @override
  Future<Map<String, dynamic>> softDeletePayment(String id) {
    softDeletePayments++;
    return super.softDeletePayment(id);
  }

  @override
  Future<Map<String, dynamic>> recordLabourPayment(Map<String, dynamic> input) {
    labourRecords++;
    return super.recordLabourPayment(input);
  }

  @override
  Future<void> deleteLabourPayment(String labourId, String paymentId) {
    labourDeletes++;
    return super.deleteLabourPayment(labourId, paymentId);
  }

  @override
  Future<Map<String, dynamic>?> fetchLoad(String id) async {
    fetchedLoadIds.add(id);
    if (failFetchLoad) throw StateError('load read failed');
    return super.fetchLoad(id);
  }
}

/// Failing data source whose payment writes wait while [hold] is set, and that
/// refuses every bulk reader and writer once [armed].
class _Strict extends FailingDataSource {
  Completer<void>? hold;
  bool armed = false;
  final List<String> bulkCalls = [];

  void _bulk(String name) {
    if (!armed) return;
    bulkCalls.add(name);
    throw UnsupportedError('unbounded read/write is not allowed: $name');
  }

  @override
  Future<Map<String, dynamic>> recordPayment(Map<String, dynamic> input) async {
    await hold?.future;
    return super.recordPayment(input);
  }

  @override
  Future<Map<String, dynamic>> softDeletePayment(String id) async {
    await hold?.future;
    return super.softDeletePayment(id);
  }

  @override
  Future<List<Map<String, dynamic>>> readLoads() {
    _bulk('readLoads');
    return super.readLoads();
  }

  @override
  Future<List<Map<String, dynamic>>> readPayments() {
    _bulk('readPayments');
    return super.readPayments();
  }

  @override
  Future<List<Map<String, dynamic>>> readExpenses() {
    _bulk('readExpenses');
    return super.readExpenses();
  }

  @override
  Future<void> writeLoads(List<Map<String, dynamic>> value) {
    _bulk('writeLoads');
    return super.writeLoads(value);
  }

  @override
  Future<void> writePayments(List<Map<String, dynamic>> value) {
    _bulk('writePayments');
    return super.writePayments(value);
  }

  @override
  Future<void> writeExpenses(List<Map<String, dynamic>> value) {
    _bulk('writeExpenses');
    return super.writeExpenses(value);
  }
}

final _day = DateTime(2026, 4, 1, 9);

Payment _payment(
  String id, {
  String loadId = '',
  double amount = 400,
  PaymentMethod method = PaymentMethod.cash,
}) => Payment(
  id: id,
  customerId: 'c1',
  loadId: loadId,
  amount: amount,
  method: method,
  paidAt: _day,
);

Future<LoadEntry> _creditLoad(QuarryRepository repo, {double total = 1000}) =>
    repo.createLoad(
      customerId: 'c1',
      truckId: 't1',
      productId: 'p1',
      driverName: '',
      driverPhone: '',
      quantity: 10,
      unit: 'truckLoad',
      rate: 100,
      totalAmount: total,
      paymentStatus: PaymentStatus.credit,
      paymentMethod: PaymentMethod.cash,
      paidAmount: 0,
      loadedAt: _day,
    );

Future<(QuarryRepository, _Recording)> _localRepo({
  bool canWrite = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  final ds = _Recording(await LocalStore.create());
  final repo = QuarryRepository(ds, canWrite: canWrite);
  await repo.init();
  return (repo, ds);
}

void main() {
  group('recordPayment', () {
    test('applies the server payment and reads back the one load', () async {
      final (repo, ds) = await _localRepo();
      final load = await _creditLoad(repo);
      expect(repo.loads.single.paymentStatus, PaymentStatus.credit);
      ds.fetchedLoadIds.clear();
      var notified = 0;
      repo.addListener(() => notified++);

      await repo.recordPayment(_payment('pay1', loadId: load.id));

      expect(ds.fetchedLoadIds, [load.id], reason: 'exactly that one load');
      expect(repo.payments.map((p) => p.id), ['pay1']);
      expect(repo.loads.single.paymentStatus, PaymentStatus.partial);
      expect(repo.loads.single.paidAmount, 400);
      expect(notified, 1);
    });

    test(
      'a payment settling the load, and one over it, both read back as paid',
      () async {
        final (repo, _) = await _localRepo();
        final a = await _creditLoad(repo);
        final b = await _creditLoad(repo);

        await repo.recordPayment(_payment('pa', loadId: a.id, amount: 1000));
        await repo.recordPayment(_payment('pb', loadId: b.id, amount: 1500));

        expect(
          repo.loads.firstWhere((l) => l.id == a.id).paymentStatus,
          PaymentStatus.paid,
        );
        expect(
          repo.loads.firstWhere((l) => l.id == b.id).paymentStatus,
          PaymentStatus.paid,
        );
      },
    );

    test('a payment not against a load reads no load', () async {
      final (repo, ds) = await _localRepo();
      await _creditLoad(repo);
      ds.fetchedLoadIds.clear();
      var notified = 0;
      repo.addListener(() => notified++);

      await repo.recordPayment(_payment('general'));

      expect(ds.fetchedLoadIds, isEmpty);
      expect(repo.payments.map((p) => p.id), ['general']);
      expect(notified, 1);
    });

    test(
      'a failed read-back does not fail a payment the server recorded',
      () async {
        final (repo, ds) = await _localRepo();
        final load = await _creditLoad(repo);
        ds.failFetchLoad = true;
        var notified = 0;
        repo.addListener(() => notified++);

        await repo.recordPayment(_payment('pay1', loadId: load.id));

        expect(repo.payments.map((p) => p.id), ['pay1']);
        expect(notified, 1);
      },
    );

    test('memory and listeners wait for the server to confirm', () async {
      final ds = _Strict();
      final repo = QuarryRepository(ds, canWrite: true);
      await repo.init();
      final load = await _creditLoad(repo);
      var notified = 0;
      repo.addListener(() => notified++);

      ds.hold = Completer<void>();
      final pending = repo.recordPayment(_payment('pay1', loadId: load.id));
      await Future<void>.delayed(Duration.zero);
      expect(repo.payments, isEmpty, reason: 'nothing before confirmation');
      expect(notified, 0);

      ds.hold!.complete();
      await pending;
      expect(repo.payments.map((p) => p.id), ['pay1']);
      expect(notified, 1);
    });
  });

  group('deletePayment', () {
    test(
      'removes it from memory and reads the one affected load back',
      () async {
        final (repo, ds) = await _localRepo();
        final load = await _creditLoad(repo);
        await repo.recordPayment(_payment('pay1', loadId: load.id));
        expect(repo.loads.single.paymentStatus, PaymentStatus.partial);
        ds.fetchedLoadIds.clear();
        var notified = 0;
        repo.addListener(() => notified++);

        await repo.deletePayment('pay1');

        expect(repo.payments, isEmpty);
        expect(ds.fetchedLoadIds, [load.id]);
        expect(repo.loads.single.paymentStatus, PaymentStatus.credit);
        expect(repo.loads.single.paidAmount, 0);
        expect(notified, 1);
      },
    );

    test('a payment that is not in memory still reaches the server', () async {
      final (repo, ds) = await _localRepo();
      final load = await _creditLoad(repo);
      // Recorded behind the repository's back, as from another device.
      await ds.recordPayment(_payment('elsewhere', loadId: load.id).toJson());
      expect(repo.payments, isEmpty, reason: 'memory never saw it');
      ds.softDeletePayments = 0;
      ds.fetchedLoadIds.clear();
      var notified = 0;
      repo.addListener(() => notified++);

      await repo.deletePayment('elsewhere');

      expect(ds.softDeletePayments, 1, reason: 'the server was asked');
      expect(await ds.readPaymentsForLoad(load.id), isEmpty);
      expect(ds.fetchedLoadIds, [load.id], reason: 'the affected load, by id');
      expect(notified, 1);
    });

    test(
      'a payment the server has already deleted: its error, no change',
      () async {
        final (repo, ds) = await _localRepo();
        await _creditLoad(repo);
        var notified = 0;
        repo.addListener(() => notified++);

        await expectLater(
          repo.deletePayment('never-existed'),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'Payment not found in this quarry, or already deleted',
            ),
          ),
        );

        expect(ds.softDeletePayments, 1, reason: 'not a silent return');
        expect(notified, 0);
      },
    );

    test('memory and listeners wait for the server to confirm', () async {
      final ds = _Strict();
      final repo = QuarryRepository(ds, canWrite: true);
      await repo.init();
      final load = await _creditLoad(repo);
      await repo.recordPayment(_payment('pay1', loadId: load.id));
      var notified = 0;
      repo.addListener(() => notified++);

      ds.hold = Completer<void>();
      final pending = repo.deletePayment('pay1');
      await Future<void>.delayed(Duration.zero);
      expect(repo.payments.map((p) => p.id), ['pay1']);
      expect(notified, 0);

      ds.hold!.complete();
      await pending;
      expect(repo.payments, isEmpty);
      expect(notified, 1);
    });
  });

  group('permissions', () {
    test('read-only is refused before the data source is touched', () async {
      final (repo, ds) = await _localRepo(canWrite: false);

      await expectLater(
        repo.recordPayment(_payment('p')),
        throwsA(isA<PermissionDenied>()),
      );
      await expectLater(
        repo.deletePayment('p'),
        throwsA(isA<PermissionDenied>()),
      );
      await expectLater(
        repo.recordLabourPayment(
          'lab1',
          SalaryPayment(id: 's', amount: 1, paidAt: _day),
        ),
        throwsA(isA<PermissionDenied>()),
      );
      await expectLater(
        repo.deleteLabourPayment('lab1', 's'),
        throwsA(isA<PermissionDenied>()),
      );

      expect(
        (
          ds.recordPayments,
          ds.softDeletePayments,
          ds.labourRecords,
          ds.labourDeletes,
        ),
        (0, 0, 0, 0),
      );
    });
  });

  group('salary payments entered against a labour', () {
    test('record and delete work, with the server asked even when the labour '
        'is not in memory', () async {
      final (repo, ds) = await _localRepo();
      await repo.saveLabour(Labour(id: 'lab1', name: 'Bob', createdAt: _day));

      await repo.recordLabourPayment(
        'lab1',
        SalaryPayment(id: 'sp1', amount: 500, paidAt: _day, note: 'Advance'),
      );
      expect(repo.labourById('lab1')!.payments.map((p) => p.id), ['sp1']);

      await repo.deleteLabourPayment('lab1', 'sp1');
      expect(repo.labourById('lab1')!.payments, isEmpty);

      // Not in memory: the server is still asked (Local is lenient about it).
      await repo.deleteLabourPayment('unknown-labour', 'sp1');
      expect(ds.labourDeletes, 2, reason: 'the second call reached the server');
    });
  });

  group('no write path uses a bulk reader or writer', () {
    test('every repository write goes through a per-row call', () async {
      final ds = _Strict();
      final repo = QuarryRepository(ds, canWrite: true);
      await repo.init();
      ds.armed = true; // init reads at startup until 7.8; writes must not

      final load = await _creditLoad(repo);
      await repo.updateLoad(load.copyWith(notes: 'edited'));
      await repo.recordPayment(_payment('pay1', loadId: load.id));
      await repo.deletePayment('pay1');
      await repo.deleteLoad(load.id);

      Expense expense(double amount) => Expense(
        id: 'e1',
        category: ExpenseCategory.fuel,
        amount: amount,
        spentAt: _day,
        createdAt: _day,
      );
      await repo.createExpense(expense(5));
      await repo.updateExpense(expense(9));
      await repo.deleteExpense('e1');

      await repo.recordLabourPayment(
        'lab1',
        SalaryPayment(id: 'sp1', amount: 500, paidAt: _day),
      );
      await repo.deleteLabourPayment('lab1', 'sp1');

      expect(ds.bulkCalls, isEmpty);
    });
  });
}
