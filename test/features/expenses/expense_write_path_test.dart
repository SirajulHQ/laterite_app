import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:laterite_app/core/data/local_data_source.dart';
import 'package:laterite_app/core/data/local_store.dart';
import 'package:laterite_app/core/data/quarry_data_source.dart';
import 'package:laterite_app/core/utils/quarry_time.dart';
import 'package:laterite_app/core/utils/error_helper.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/auth/model/permissions.dart';
import 'package:laterite_app/features/expenses/model/expense.dart';
import 'package:laterite_app/features/expenses/view/expense_form_page.dart';
import 'package:laterite_app/features/labour/model/attendance_status.dart';
import 'package:laterite_app/features/labour/model/labour.dart';
import 'package:laterite_app/features/loading/controller/quarry_repository.dart';

import '../../helpers/failing_data_source.dart';
import '../../helpers/fake_data_source.dart';

/// Step 7.7a-2: per-row expense writes in the repository and the form.
///
/// The server is the source of truth. Memory and listeners change only after
/// the data source confirms, in one synchronous step.

/// Local data source that counts the calls the repository makes.
class _Recording extends LocalDataSource {
  _Recording(super.store);

  int inserts = 0;
  int updates = 0;
  int softDeletes = 0;
  int bulkExpenseWrites = 0;

  @override
  Future<Map<String, dynamic>> insertExpense(Map<String, dynamic> row) {
    inserts++;
    return super.insertExpense(row);
  }

  @override
  Future<Map<String, dynamic>> updateExpense(Map<String, dynamic> row) {
    updates++;
    return super.updateExpense(row);
  }

  @override
  Future<void> softDelete(QuarryCollection collection, String id) {
    softDeletes++;
    return super.softDelete(collection, id);
  }

  @override
  Future<void> writeExpenses(List<Map<String, dynamic>> value) {
    bulkExpenseWrites++;
    return super.writeExpenses(value);
  }
}

/// Failing data source whose insert/update wait until the test lets them go.
class _Gated extends FailingDataSource {
  final gate = Completer<void>();

  @override
  Future<Map<String, dynamic>> insertExpense(Map<String, dynamic> row) async {
    await gate.future;
    return super.insertExpense(row);
  }

  @override
  Future<Map<String, dynamic>> updateExpense(Map<String, dynamic> row) async {
    await gate.future;
    return super.updateExpense(row);
  }
}

final _day = QuarryTime.noonUtc(QuarryTime.today());

Expense _expense(
  String id, {
  ExpenseCategory category = ExpenseCategory.fuel,
  double amount = 500,
  String title = '',
  String labourId = '',
  double otHours = 0,
  double? quantity,
  double? rate,
  DateTime? spentAt,
}) => Expense(
  id: id,
  category: category,
  title: title,
  amount: amount,
  labourId: labourId,
  otHours: otHours,
  quantity: quantity,
  rate: rate,
  spentAt: spentAt ?? _day,
  createdAt: _day,
);

Labour _labour(String id, String name) => Labour(
  id: id,
  name: name,
  wageRate: 20000,
  wageEffectiveFrom: _day,
  otRate: 20,
  createdAt: _day,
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

/// (id, amount, note) of a labour's salary history, newest first.
List<(String, double, String)> _history(Labour? l) => [
  for (final p in l!.payments) (p.id, p.amount, p.note),
];

/// The same history as the data source stored it (what the server's trigger
/// stand-in produced), parsed the way a re-read would.
Future<List<(String, double, String)>> _stored(
  QuarryDataSource ds,
  String labourId,
) async {
  final row = (await ds.readLabour()).firstWhere((l) => l['id'] == labourId);
  return _history(Labour.fromJson(row));
}

void main() {
  group('createExpense / updateExpense', () {
    test('a confirmed create adds the expense and notifies once', () async {
      final (repo, ds) = await buildFailingRepository();
      var notified = 0;
      repo.addListener(() => notified++);

      await repo.createExpense(_expense('e1', amount: 750));

      expect((await ds.readExpenses()).map((e) => e['id']), ['e1']);
      expect((await repo.fetchExpense('e1'))!.amount, 750);
      expect(notified, 1);
    });

    test(
      'a confirmed update changes that expense only and notifies once',
      () async {
        final (repo, ds) = await buildFailingRepository();
        await repo.createExpense(_expense('e1', amount: 100));
        await repo.createExpense(_expense('e2', amount: 200));
        var notified = 0;
        repo.addListener(() => notified++);

        await repo.updateExpense(_expense('e1', amount: 999, title: 'Edited'));

        expect(
          await ds.readExpenses(),
          hasLength(2),
          reason: 'edit must not duplicate',
        );
        expect((await repo.fetchExpense('e1'))!.amount, 999);
        expect((await repo.fetchExpense('e1'))!.title, 'Edited');
        expect((await repo.fetchExpense('e2'))!.amount, 200);
        expect(notified, 1);
      },
    );

    test('listeners wait for the server to confirm', () async {
      final ds = _Gated();
      final repo = QuarryRepository(ds, canWrite: true);
      await repo.init();
      var notified = 0;
      repo.addListener(() => notified++);

      final pending = repo.createExpense(_expense('e1'));
      await Future<void>.delayed(Duration.zero);
      expect(notified, 0, reason: 'nothing before confirmation');
      expect(await repo.fetchExpense('e1'), isNull);

      ds.gate.complete();
      await pending;
      expect(await repo.fetchExpense('e1'), isNotNull);
      expect(notified, 1);
    });

    test('a failed create, update and delete change nothing', () async {
      final (repo, ds) = await buildFailingRepository();
      await repo.createExpense(_expense('e1', amount: 500));
      final before = jsonEncode(await ds.readExpenses());
      var notified = 0;
      repo.addListener(() => notified++);

      ds.shouldFail = true;
      await expectLater(
        repo.createExpense(_expense('e2')),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        repo.updateExpense(_expense('e1', amount: 9999)),
        throwsA(isA<StateError>()),
      );
      await expectLater(repo.deleteExpense('e1'), throwsA(isA<StateError>()));

      expect(jsonEncode(await ds.readExpenses()), before);
      expect(notified, 0);
    });

    test('the server error reaches the caller unchanged', () async {
      final (repo, ds) = await buildFailingRepository();
      ds.shouldFail = true;
      await expectLater(
        repo.createExpense(_expense('e1')),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'simulated server failure',
          ),
        ),
      );
    });

    test('updating a missing expense surfaces a clear message', () async {
      final (repo, ds) = await buildFailingRepository();
      await repo.createExpense(_expense('e1'));
      var notified = 0;
      repo.addListener(() => notified++);

      Object? caught;
      try {
        await repo.updateExpense(_expense('gone', amount: 10));
      } catch (e) {
        caught = e;
      }

      expect(caught, isA<StateError>());
      expect(friendlyErrorMessage(caught!), 'This expense no longer exists');
      expect((await ds.readExpenses()).map((e) => e['id']), ['e1']);
      expect(notified, 0);
    });

    test('read-only is refused before the data source is touched', () async {
      final (repo, ds) = await _localRepo(canWrite: false);

      await expectLater(
        repo.createExpense(_expense('e1')),
        throwsA(isA<PermissionDenied>()),
      );
      await expectLater(
        repo.updateExpense(_expense('e1')),
        throwsA(isA<PermissionDenied>()),
      );
      await expectLater(
        repo.deleteExpense('e1'),
        throwsA(isA<PermissionDenied>()),
      );

      expect(ds.inserts, 0);
      expect(ds.updates, 0);
      expect(ds.softDeletes, 0);
      expect(ds.bulkExpenseWrites, 0);
    });

    test('writes go through the per-row calls, never the bulk write', () async {
      final (repo, ds) = await _localRepo();

      await repo.createExpense(_expense('e1'));
      await repo.updateExpense(_expense('e1', amount: 5));
      await repo.deleteExpense('e1');

      expect((ds.inserts, ds.updates, ds.softDeletes), (1, 1, 1));
      // Local's own insert/update/delete use writeExpenses internally; the
      // repository must add none of its own on top of those three.
      expect(ds.bulkExpenseWrites, 3);
    });

    test('Padhaar quantity and rate survive create and update', () async {
      final (repo, ds) = await buildFailingRepository();

      await repo.createExpense(
        _expense(
          'p1',
          category: ExpenseCategory.padhaar,
          amount: 1000,
          quantity: 5,
          rate: 200,
        ),
      );
      expect((await repo.fetchExpense('p1'))!.quantity, 5);
      expect((await repo.fetchExpense('p1'))!.rate, 200);

      await repo.updateExpense(
        _expense(
          'p1',
          category: ExpenseCategory.padhaar,
          amount: 1800,
          quantity: 9,
          rate: 200,
        ),
      );
      final saved = (await repo.fetchExpense('p1'))!;
      expect(saved.quantity, 9);
      expect(saved.rate, 200);
      expect(saved.amount, 1800);
      expect(await ds.readExpenses(), hasLength(1));
    });
  });

  group('salary mirror: labour history follows the server trigger', () {
    late QuarryRepository repo;
    late _Recording ds;

    Future<void> expectHistory(
      String labourId,
      List<(String, double, String)> expected,
    ) async {
      expect(_history(repo.labourById(labourId)), expected, reason: 'memory');
      expect(
        await _stored(ds, labourId),
        expected,
        reason: 'what the data source stored (the trigger stand-in)',
      );
    }

    setUp(() async {
      (repo, ds) = await _localRepo();
      await repo.saveLabour(_labour('lab1', 'Bob'));
      await repo.saveLabour(_labour('lab2', 'Asha'));
      await repo.setLabourAttendance(
        labourId: 'lab1',
        date: QuarryTime.today(),
        status: AttendanceStatus.present,
      );
      await repo.setLabourAttendance(
        labourId: 'lab2',
        date: QuarryTime.today(),
        status: AttendanceStatus.present,
      );
    });

    test('create a salary expense', () async {
      await repo.createExpense(
        _expense(
          's1',
          category: ExpenseCategory.salary,
          labourId: 'lab1',
          amount: 12000,
        ),
      );
      await expectHistory('lab1', [('s1', 12000, 'Salary expense')]);
      await expectHistory('lab2', []);
    });

    test(
      'update it: the amount and the OT note change, no duplicate',
      () async {
        await repo.createExpense(
          _expense(
            's1',
            category: ExpenseCategory.salary,
            labourId: 'lab1',
            amount: 12000,
          ),
        );
        await repo.updateExpense(
          _expense(
            's1',
            category: ExpenseCategory.salary,
            labourId: 'lab1',
            amount: 13500,
            otHours: 3,
          ),
        );
        await expectHistory('lab1', [
          ('s1', 13500, 'Salary expense (incl. OT)'),
        ]);
      },
    );

    test('update it to another labour: the entry moves', () async {
      await repo.createExpense(
        _expense(
          's1',
          category: ExpenseCategory.salary,
          labourId: 'lab1',
          amount: 12000,
        ),
      );
      await repo.updateExpense(
        _expense(
          's1',
          category: ExpenseCategory.salary,
          labourId: 'lab2',
          amount: 12000,
        ),
      );
      await expectHistory('lab1', []);
      await expectHistory('lab2', [('s1', 12000, 'Salary expense')]);
    });

    test('switch its category away from salary', () async {
      await repo.createExpense(
        _expense(
          's1',
          category: ExpenseCategory.salary,
          labourId: 'lab1',
          amount: 12000,
        ),
      );
      await repo.updateExpense(
        _expense('s1', category: ExpenseCategory.fuel, amount: 12000),
      );
      await expectHistory('lab1', []);
      expect((await repo.fetchExpense('s1'))!.category, ExpenseCategory.fuel);
    });

    test('switch an expense to salary', () async {
      await repo.createExpense(_expense('s1', amount: 8000));
      await expectHistory('lab1', []);

      await repo.updateExpense(
        _expense(
          's1',
          category: ExpenseCategory.salary,
          labourId: 'lab1',
          amount: 8000,
        ),
      );
      await expectHistory('lab1', [('s1', 8000, 'Salary expense')]);
    });

    test('clear the labour on a salary expense', () async {
      await repo.createExpense(
        _expense(
          's1',
          category: ExpenseCategory.salary,
          labourId: 'lab1',
          amount: 12000,
        ),
      );
      await repo.updateExpense(
        _expense('s1', category: ExpenseCategory.salary, amount: 12000),
      );
      await expectHistory('lab1', []);
    });

    test('delete it', () async {
      await repo.createExpense(
        _expense(
          's1',
          category: ExpenseCategory.salary,
          labourId: 'lab1',
          amount: 12000,
        ),
      );
      await repo.deleteExpense('s1');
      await expectHistory('lab1', []);
      expect(await repo.fetchExpense('s1'), isNull);
    });

    test(
      'full settlement and delete reload authoritative labour once',
      () async {
        var notifications = 0;
        repo.addListener(() => notifications++);

        await repo.createExpense(
          _expense(
            'full',
            category: ExpenseCategory.salary,
            labourId: 'lab1',
            amount: 20000,
          ),
        );
        final settled = repo.labourById('lab1')!;
        expect(settled.otHours, 0);
        expect(settled.payments.single.settlesThrough, isNotNull);
        expect(notifications, 1);

        await repo.deleteExpense('full');
        expect(repo.labourById('lab1')!.payments, isEmpty);
        expect(notifications, 2);
      },
    );

    test('a manual salary payment is left alone throughout', () async {
      await repo.recordLabourPayment(
        'lab1',
        SalaryPayment(id: 'manual', amount: 500, paidAt: _day, note: 'Advance'),
      );
      await repo.createExpense(
        _expense(
          's1',
          category: ExpenseCategory.salary,
          labourId: 'lab1',
          amount: 12000,
          spentAt: _day,
        ),
      );
      await repo.deleteExpense('s1');

      expect(_history(repo.labourById('lab1')), [('manual', 500, 'Advance')]);
    });
  });

  group('ExpenseFormPage', () {
    Future<void> openForm(
      WidgetTester tester,
      QuarryRepository repo, {
      Expense? expense,
    }) async {
      // Tall enough that the Save button is on screen without scrolling.
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.superuser,
          child: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ExpenseFormPage(expense: expense),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> drainToasts(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }

    testWidgets('a new expense calls createExpense', (tester) async {
      late QuarryRepository repo;
      late _Recording ds;
      (repo, ds) = await _localRepo();
      await openForm(tester, repo);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Amount *'),
        '640',
      );
      await tester.tap(find.text('Add Expense'));
      await tester.pumpAndSettle();

      expect((ds.inserts, ds.updates), (1, 0));
      expect(await ds.readExpenses(), hasLength(1));
      expect((await ds.readExpenses()).single['amount'], 640);
      await drainToasts(tester);
    });

    testWidgets('editing calls updateExpense and does not duplicate', (
      tester,
    ) async {
      late QuarryRepository repo;
      late _Recording ds;
      (repo, ds) = await _localRepo();
      await repo.createExpense(_expense('e1', amount: 500));
      ds
        ..inserts = 0
        ..updates = 0;
      await openForm(tester, repo, expense: await repo.fetchExpense('e1'));

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Amount *'),
        '750',
      );
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();

      expect((ds.inserts, ds.updates), (0, 1));
      expect(await ds.readExpenses(), hasLength(1));
      expect((await repo.fetchExpense('e1'))!.amount, 750);
      await drainToasts(tester);
    });

    testWidgets('an edit with nothing changed still calls updateExpense '
        '(the audit trigger already ignores no-op updates)', (tester) async {
      late QuarryRepository repo;
      late _Recording ds;
      (repo, ds) = await _localRepo();
      await repo.createExpense(_expense('e1', amount: 500));
      ds
        ..inserts = 0
        ..updates = 0;
      await openForm(tester, repo, expense: await repo.fetchExpense('e1'));

      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();

      expect((ds.inserts, ds.updates), (0, 1));
      expect(await ds.readExpenses(), hasLength(1));
      await drainToasts(tester);
    });
  });
}
