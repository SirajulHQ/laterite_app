import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/quarry_time.dart';
import 'package:quarry_manager/features/auth/model/permissions.dart';
import 'package:quarry_manager/features/expenses/model/expense.dart';
import 'package:quarry_manager/features/labour/model/attendance_status.dart';
import 'package:quarry_manager/features/labour/model/labour.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/loading/model/load_entry.dart';
import 'package:quarry_manager/features/payments/model/payment.dart';

import '../../../helpers/failing_data_source.dart';

/// The payment write path in the repository (Step 7.7c, rewritten for 7.8).
///
/// record_payment and soft_delete_payment re-sync the linked load on the
/// server. The repository holds no loads or payments: it makes the call,
/// notifies once after the server answers, and the screens read the load and
/// the payments back. What a write did is checked on the data source's rows or
/// by id.

/// Local data source that counts what the repository asks of it.
class _Recording extends LocalDataSource {
  _Recording(super.store);

  int recordPayments = 0;
  int softDeletePayments = 0;
  int labourRecords = 0;
  int canonicalLabourPayments = 0;
  int labourDeletes = 0;
  final List<String> fetchedLoadIds = [];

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
  Future<Map<String, dynamic>> payLabourWages(Map<String, dynamic> input) {
    canonicalLabourPayments++;
    return super.payLabourWages(input);
  }

  @override
  Future<void> deleteLabourPayment(String labourId, String paymentId) {
    labourDeletes++;
    return super.deleteLabourPayment(labourId, paymentId);
  }

  @override
  Future<Map<String, dynamic>?> fetchLoad(String id) async {
    fetchedLoadIds.add(id);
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

final _day = QuarryTime.noonUtc(QuarryTime.today());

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
    test(
      'the server has the payment and the load reads back re-synced',
      () async {
        final (repo, ds) = await _localRepo();
        final load = await _creditLoad(repo);
        expect(
          (await repo.fetchLoad(load.id))!.paymentStatus,
          PaymentStatus.credit,
        );
        ds.fetchedLoadIds.clear();
        var notified = 0;
        repo.addListener(() => notified++);

        await repo.recordPayment(_payment('pay1', loadId: load.id));

        expect((await ds.readPayments()).map((p) => p['id']), ['pay1']);
        final reread = (await repo.fetchLoad(load.id))!;
        expect(reread.paymentStatus, PaymentStatus.partial);
        expect(reread.paidAmount, 400);
        expect(notified, 1);
      },
    );

    test('the local data source re-syncs the linked load once', () async {
      final (repo, ds) = await _localRepo();
      final load = await _creditLoad(repo);
      ds.fetchedLoadIds.clear();

      await repo.recordPayment(_payment('pay1', loadId: load.id));

      expect(ds.fetchedLoadIds, [load.id]);
    });

    test('a payment can settle the load; overpayment is refused', () async {
      final (repo, ds) = await _localRepo();
      final a = await _creditLoad(repo);
      final b = await _creditLoad(repo);

      await repo.recordPayment(_payment('pa', loadId: a.id, amount: 1000));
      await expectLater(
        repo.recordPayment(_payment('pb', loadId: b.id, amount: 1500)),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Payment exceeds the challan due',
          ),
        ),
      );

      expect((await repo.fetchLoad(a.id))!.paymentStatus, PaymentStatus.paid);
      expect((await repo.fetchLoad(b.id))!.paymentStatus, PaymentStatus.credit);
      expect((await ds.readPayments()).map((p) => p['id']), ['pa']);
    });

    test('a payment without a load is refused and notifies nothing', () async {
      final (repo, ds) = await _localRepo();
      await _creditLoad(repo);
      var notified = 0;
      repo.addListener(() => notified++);

      await expectLater(
        repo.recordPayment(_payment('general')),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Choose an unpaid challan',
          ),
        ),
      );

      expect(await ds.readPayments(), isEmpty);
      expect(notified, 0);
    });

    test('listeners wait for the server to confirm', () async {
      final ds = _Strict();
      final repo = QuarryRepository(ds, canWrite: true);
      await repo.init();
      final load = await _creditLoad(repo);
      var notified = 0;
      repo.addListener(() => notified++);

      ds.hold = Completer<void>();
      final pending = repo.recordPayment(_payment('pay1', loadId: load.id));
      await Future<void>.delayed(Duration.zero);
      expect(await ds.readPayments(), isEmpty, reason: 'not yet on the server');
      expect(notified, 0, reason: 'nothing before confirmation');

      ds.hold!.complete();
      await pending;
      expect((await ds.readPayments()).map((p) => p['id']), ['pay1']);
      expect(notified, 1);
    });
  });

  group('deletePayment', () {
    test(
      'removes it on the server and the load reads back moved back',
      () async {
        final (repo, ds) = await _localRepo();
        final load = await _creditLoad(repo);
        await repo.recordPayment(_payment('pay1', loadId: load.id));
        expect(
          (await repo.fetchLoad(load.id))!.paymentStatus,
          PaymentStatus.partial,
        );
        var notified = 0;
        repo.addListener(() => notified++);

        await repo.deletePayment('pay1');

        expect(await ds.readPayments(), isEmpty);
        final reread = (await repo.fetchLoad(load.id))!;
        expect(reread.paymentStatus, PaymentStatus.credit);
        expect(reread.paidAmount, 0);
        expect(notified, 1);
      },
    );

    test('a payment this session never saw still reaches the server', () async {
      final (repo, ds) = await _localRepo();
      final load = await _creditLoad(repo);
      // Recorded behind the repository's back, as from another device.
      await ds.recordPayment(_payment('elsewhere', loadId: load.id).toJson());
      var notified = 0;
      repo.addListener(() => notified++);

      await repo.deletePayment('elsewhere');

      expect(ds.softDeletePayments, 1, reason: 'the server was asked');
      expect(await ds.readPayments(), isEmpty);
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

    test('listeners wait for the server to confirm', () async {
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
      expect((await ds.readPayments()).map((p) => p['id']), ['pay1']);
      expect(notified, 0);

      ds.hold!.complete();
      await pending;
      expect(await ds.readPayments(), isEmpty);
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
      await repo.saveLabour(
        Labour(
          id: 'lab1',
          name: 'Bob',
          wageRate: 1000,
          wageEffectiveFrom: _day,
          otRate: 10,
          createdAt: _day,
        ),
      );
      await repo.setLabourAttendance(
        labourId: 'lab1',
        date: QuarryTime.today(),
        status: AttendanceStatus.present,
      );

      await repo.recordLabourPayment(
        'lab1',
        SalaryPayment(id: 'sp1', amount: 500, paidAt: _day, note: 'Advance'),
      );
      expect(repo.labourById('lab1')!.payments.map((p) => p.id), ['sp1']);
      expect(ds.labourRecords, 0, reason: 'repository bypasses legacy RPC');
      expect(ds.canonicalLabourPayments, 1);

      await repo.deleteLabourPayment('lab1', 'sp1');
      expect(repo.labourById('lab1')!.payments, isEmpty);

      // Not in memory: the server is still asked (Local is lenient about it).
      await repo.deleteLabourPayment('unknown-labour', 'sp1');
      expect(ds.labourDeletes, 2, reason: 'the second call reached the server');
    });
  });

  group('no write path uses a bulk reader or writer', () {
    test('startup and every repository write avoid them', () async {
      final ds = _Strict()..armed = true;
      final repo = QuarryRepository(ds, canWrite: true);
      await repo.init();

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
