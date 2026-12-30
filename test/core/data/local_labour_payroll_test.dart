import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/core/data/quarry_data_source.dart';
import 'package:quarry_manager/core/utils/quarry_time.dart';
import 'package:quarry_manager/features/labour/model/labour.dart';
import 'package:shared_preferences/shared_preferences.dart';

String day(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

Map<String, dynamic> worker({
  required String id,
  required DateTime effective,
  String wageType = 'daily',
  double wageRate = 100,
}) => {
  'id': id,
  'name': id,
  'phone': '',
  'role': 'Loader',
  'wageType': wageType,
  'wageRate': wageRate,
  'wageEffectiveFrom': day(effective),
  'salary': 0,
  'otHours': 0,
  'otRate': 40,
  'legacyOtOpeningHours': 0,
  'legacyOtOpeningRate': 40,
  'createdAt': QuarryTime.noonUtc(effective).toIso8601String(),
  'payments': <Map<String, dynamic>>[],
};

Future<LocalDataSource> source() async {
  SharedPreferences.setMockInitialValues({});
  final source = LocalDataSource(await LocalStore.create());
  await source.initialize();
  return source;
}

void main() {
  test('new canonical worker ignores legacy compatibility input', () async {
    final data = await source();
    final today = QuarryTime.today();
    final saved = await data.saveLabourWorker({
      ...worker(id: 'new-canonical', effective: today),
      'salary': 9000,
      'otHours': 7,
      'legacyOtOpeningHours': 5,
      'legacyOtOpeningRate': 30,
    });

    expect(saved['salary'], 0);
    expect(saved['otHours'], 0);
    expect(saved['legacyOtOpeningHours'], 0);
    expect(saved['legacyOtOpeningRate'], 40);
    final stored = (await data.readLabour()).single;
    expect(stored['salary'], 0);
    expect(stored['otHours'], 0);
    expect(stored['legacyOtOpeningHours'], 0);
    expect(stored['legacyOtOpeningRate'], 40);
  });

  test('reviewed worker edit preserves legacy compatibility fields', () async {
    final data = await source();
    final today = QuarryTime.today();
    final original = {
      ...worker(id: 'reviewed', effective: today),
      'salary': 9000,
      'otHours': 7,
      'legacyOtOpeningHours': 5,
      'legacyOtOpeningRate': 30,
      'payments': [
        {
          'id': 'legacy-payment',
          'amount': 100,
          'paidAt': QuarryTime.noonUtc(today).toIso8601String(),
        },
      ],
    };
    await data.writeLabour([original]);

    final saved = await data.saveLabourWorker({
      ...worker(id: 'reviewed', effective: today),
      'name': 'Edited',
      'salary': 1,
      'otHours': 1,
      'legacyOtOpeningHours': 1,
      'legacyOtOpeningRate': 1,
    });

    expect(saved['name'], 'Edited');
    expect(saved['salary'], 9000);
    expect(saved['otHours'], 7);
    expect(saved['legacyOtOpeningHours'], 5);
    expect(saved['legacyOtOpeningRate'], 30);
    expect(saved['createdAt'], original['createdAt']);
    expect(saved['payments'], original['payments']);
  });

  test(
    'daily pending includes OT, advances, partial and full settlement reopen',
    () async {
      final data = await source();
      final today = QuarryTime.today();
      final yesterday = today.subtract(const Duration(days: 1));
      await data.writeLabour([worker(id: 'daily', effective: yesterday)]);

      await data.setLabourAttendance(
        labourId: 'daily',
        date: day(yesterday),
        status: 'present',
      );
      await data.setLabourAttendance(
        labourId: 'daily',
        date: day(today),
        status: 'present',
      );
      await data.logLabourOvertime({
        'id': 'ot1',
        'labourId': 'daily',
        'workDate': day(today),
        'hours': 1.5,
        'rate': 40,
        'note': '',
      });
      await data.recordLabourAdvance({
        'id': 'a1',
        'labourId': 'daily',
        'advanceDate': day(today),
        'amount': 50,
        'method': 'cash',
        'note': '',
      });

      var summary = (await data.readLabourPayrollSummary(day(today))).single;
      expect(summary['earnedUnits'], 2);
      expect(summary['baseEarned'], 200);
      expect(summary['overtimePay'], 60);
      expect(summary['advancesTotal'], 50);
      expect(summary['pending'], 210);

      await data.payLabourWages({
        'id': 'partial',
        'labourId': 'daily',
        'amount': 10,
        'paidAt': QuarryTime.noonUtc(today).toIso8601String(),
        'note': '',
      });
      summary = (await data.readLabourPayrollSummary(day(today))).single;
      expect(summary['partialPaymentsTotal'], 10);
      expect(summary['pending'], 200);

      final full = await data.payLabourWages({
        'id': 'full',
        'labourId': 'daily',
        'amount': 200,
        'paidAt': QuarryTime.noonUtc(today).toIso8601String(),
        'note': '',
      });
      expect(full['settlesThrough'], day(today));
      expect(
        (await data.readLabourPayrollSummary(day(today))).single['pending'],
        0,
      );

      await data.deleteLabourPayment('daily', 'full');
      summary = (await data.readLabourPayrollSummary(day(today))).single;
      expect(summary['periodStart'], day(yesterday));
      expect(summary['pending'], 200);
    },
  );

  test(
    'per-load workers count live assigned loads in the open period',
    () async {
      final data = await source();
      final today = QuarryTime.today();
      final yesterday = today.subtract(const Duration(days: 1));
      await data.writeLabour([
        worker(
          id: 'loads',
          effective: yesterday,
          wageType: 'per_load',
          wageRate: 250,
        ),
      ]);
      await data.writeLoads([
        {
          'id': 'l1',
          'loadedAt': QuarryTime.noonUtc(yesterday).toIso8601String(),
          'labourAssignments': [
            {'id': 'loads', 'name': 'loads'},
          ],
        },
        {
          'id': 'l2',
          'loadedAt': QuarryTime.noonUtc(today).toIso8601String(),
          'labourAssignments': [
            {'id': 'loads', 'name': 'loads'},
          ],
        },
      ]);

      final summary = (await data.readLabourPayrollSummary(day(today))).single;
      expect(summary['earnedUnits'], 2);
      expect(summary['baseEarned'], 500);
      expect(summary['pending'], 500);
    },
  );

  test('closed per-load periods block deleting an earned load', () async {
    final data = await source();
    final today = QuarryTime.today();
    await data.writeLabour([
      worker(
        id: 'loads',
        effective: today,
        wageType: 'per_load',
        wageRate: 250,
      ),
    ]);
    await data.writeLoads([
      {
        'id': 'l1',
        'loadedAt': QuarryTime.noonUtc(today).toIso8601String(),
        'labourAssignments': [
          {'id': 'loads', 'name': 'loads'},
        ],
      },
    ]);
    await data.payLabourWages({
      'id': 'full-load',
      'labourId': 'loads',
      'amount': 250,
      'paidAt': QuarryTime.noonUtc(today).toIso8601String(),
      'note': '',
    });

    await expectLater(
      data.softDelete(QuarryCollection.loads, 'l1'),
      throwsA(isA<StateError>()),
    );
  });

  test(
    'unreviewed workers stay zero and advance and OT rules are enforced',
    () async {
      final data = await source();
      final today = QuarryTime.today();
      await data.writeLabour([
        {
          ...worker(id: 'u', effective: today),
          'wageRate': 0,
          'wageEffectiveFrom': null,
        },
      ]);
      final summary = (await data.readLabourPayrollSummary(day(today))).single;
      expect(summary['needsWageReview'], isTrue);
      expect(summary['pending'], 0);

      await expectLater(
        data.logLabourOvertime({
          'id': 'bad',
          'labourId': 'u',
          'workDate': day(today),
          'hours': 0.25,
          'rate': 40,
        }),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        data.recordLabourAdvance({
          'id': 'bad-a',
          'labourId': 'u',
          'advanceDate': day(today),
          'amount': 1,
          'method': 'cash',
        }),
        throwsA(isA<StateError>()),
      );
    },
  );

  test('attendance and overtime are one row per worker date', () async {
    final data = await source();
    final today = QuarryTime.today();
    await data.writeLabour([worker(id: 'w', effective: today)]);
    final first = await data.setLabourAttendance(
      labourId: 'w',
      date: day(today),
      status: 'present',
    );
    final second = await data.setLabourAttendance(
      labourId: 'w',
      date: day(today),
      status: 'off',
    );
    expect(second!['id'], first!['id']);

    final ot1 = await data.logLabourOvertime({
      'id': '',
      'labourId': 'w',
      'workDate': day(today),
      'hours': 1,
      'rate': 40,
    });
    final ot2 = await data.logLabourOvertime({
      'id': '',
      'labourId': 'w',
      'workDate': day(today),
      'hours': 2,
      'rate': 40,
    });
    expect(ot2['id'], ot1['id']);
    expect(ot2['hours'], 2);
    expect(
      (await data.readLabourAttendanceMonth(
        labourId: 'w',
        month: day(today),
      )).single['overtimeHours'],
      2,
    );
  });

  test(
    'legacy embedded payment migration is idempotent and normalized',
    () async {
      final today = QuarryTime.today();
      final paymentAt = QuarryTime.noonUtc(today).toIso8601String();
      SharedPreferences.setMockInitialValues({
        'labour': jsonEncode([
          {
            'id': 'legacy',
            'name': 'Legacy',
            'salary': 100,
            'otHours': 2,
            'otRate': 30,
            'createdAt': paymentAt,
            'payments': [
              {'id': 'p1', 'amount': 100, 'paidAt': paymentAt, 'note': ''},
            ],
          },
        ]),
      });
      final data = LocalDataSource(await LocalStore.create());
      await data.initialize();
      await data.initialize();

      final payments = await data.readSalaryPaymentsPage(
        labourId: 'legacy',
        offset: 0,
        limit: 20,
      );
      expect(payments, hasLength(1));
      expect(payments.single['labourId'], 'legacy');
      expect(payments.single['settlesThrough'], day(today));
      final legacy = (await data.readLabour()).single;
      expect((legacy['payments'] as List), hasLength(1));
      expect(legacy['legacyOtOpeningHours'], 2);
      expect(legacy['otHours'], 0);
    },
  );

  test('legacy form shape edits an existing unreviewed worker only', () async {
    final data = await source();
    final today = QuarryTime.today();
    await data.writeLabour([
      {
        ...worker(id: 'legacy-form', effective: today),
        'name': 'Old',
        'salary': 9000,
        'otHours': 7,
        'legacyOtOpeningHours': 5,
        'legacyOtOpeningRate': 30,
        'wageRate': 0,
        'wageEffectiveFrom': null,
      },
    ]);
    final formShape =
        Labour(
          id: 'legacy-form',
          name: 'Old',
          createdAt: QuarryTime.noonUtc(today),
        ).copyWith(
          name: 'Edited',
          phone: '123',
          salary: 12000,
          otHours: 1,
          otRate: 55,
        );

    final saved = await data.saveLabourWorker(formShape.toJson());
    expect(saved['name'], 'Edited');
    expect(saved['phone'], '123');
    expect(saved['otRate'], 55);
    expect(saved['salary'], 9000, reason: 'legacy salary is not reinterpreted');
    expect(saved['otHours'], 7);
    expect(saved['legacyOtOpeningHours'], 5);
    expect(saved['legacyOtOpeningRate'], 30);
    expect(saved['wageRate'], 0);
    expect(saved['wageEffectiveFrom'], isNull);
  });

  test('legacy form shape cannot add an unreviewed worker', () async {
    final data = await source();
    final formShape = Labour(
      id: 'new-form',
      name: '',
      createdAt: DateTime.now(),
    ).copyWith(name: 'New', salary: 1000, otHours: 1, otRate: 20);

    await expectLater(
      data.saveLabourWorker(formShape.toJson()),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('new worker needs a canonical wage review'),
        ),
      ),
    );
    expect(await data.readLabour(), isEmpty);
  });

  test(
    'compatibility payment delegates to canonical settlement rules',
    () async {
      final data = await source();
      final today = QuarryTime.today();
      await data.writeLabour([worker(id: 'compat', effective: today)]);
      await data.setLabourAttendance(
        labourId: 'compat',
        date: day(today),
        status: 'present',
      );

      await expectLater(
        data.recordLabourPayment({
          'id': 'too-much',
          'labourId': 'compat',
          'amount': 101,
          'paidAt': QuarryTime.noonUtc(today).toIso8601String(),
          'note': '',
        }),
        throwsA(isA<StateError>()),
      );
      final full = await data.recordLabourPayment({
        'id': 'compat-full',
        'labourId': 'compat',
        'amount': 100,
        'paidAt': QuarryTime.noonUtc(today).toIso8601String(),
        'note': 'full',
      });
      expect(full['settlesThrough'], day(today));

      final retry = await data.recordLabourPayment({
        'id': 'compat-full',
        'labourId': 'compat',
        'amount': 100,
        'paidAt': QuarryTime.noonUtc(
          today,
        ).add(const Duration(hours: 1)).toIso8601String(),
        'note': 'full',
      });
      expect(retry['paidAt'], full['paidAt']);
    },
  );

  test(
    'salary expense mirrors partial, full, update, overpay and delete',
    () async {
      final data = await source();
      final today = QuarryTime.today();
      final instant = QuarryTime.noonUtc(today).toIso8601String();
      await data.writeLabour([worker(id: 'expense-worker', effective: today)]);
      await data.setLabourAttendance(
        labourId: 'expense-worker',
        date: day(today),
        status: 'present',
      );

      Map<String, dynamic> expense(String id, double amount) => {
        'id': id,
        'category': 'salary',
        'title': '',
        'amount': amount,
        'labourId': 'expense-worker',
        'otHours': 0,
        'spentAt': instant,
        'createdAt': instant,
      };

      await data.insertExpense(expense('salary-expense', 40));
      var payment = (await data.readSalaryPaymentsPage(
        labourId: 'expense-worker',
        offset: 0,
        limit: 20,
      )).single;
      expect(payment['settlesThrough'], isNull);

      await expectLater(
        data.updateExpense(expense('salary-expense', 101)),
        throwsA(isA<StateError>()),
      );
      expect((await data.readExpenses()).single['amount'], 40);

      await data.updateExpense(expense('salary-expense', 100));
      payment = (await data.readSalaryPaymentsPage(
        labourId: 'expense-worker',
        offset: 0,
        limit: 20,
      )).single;
      expect(payment['settlesThrough'], day(today));

      await data.softDelete(QuarryCollection.expenses, 'salary-expense');
      expect(
        await data.readSalaryPaymentsPage(
          labourId: 'expense-worker',
          offset: 0,
          limit: 20,
        ),
        isEmpty,
      );
      expect(
        (await data.readLabourPayrollSummary(day(today))).single['pending'],
        100,
      );
    },
  );

  test(
    'startup reconciles a missing salary expense mirror every time',
    () async {
      final today = QuarryTime.today();
      final instant = QuarryTime.noonUtc(today).toIso8601String();
      final seededWorker = {
        ...worker(id: 'repair', effective: today),
        'otHours': 2,
        'otRate': 50,
        'legacyOtOpeningHours': 2,
        'legacyOtOpeningRate': 50,
        'payments': [
          {
            'id': 'stale',
            'labourId': 'repair',
            'amount': 1,
            'paidAt': instant,
            'note': 'Salary expense',
          },
        ],
      };
      SharedPreferences.setMockInitialValues({
        'labour_payroll_v1_migrated': true,
        'labour': jsonEncode([seededWorker]),
        'expenses': jsonEncode([
          {
            'id': 'mirror',
            'category': 'salary',
            'amount': 100,
            'labourId': 'repair',
            'otHours': 0,
            'spentAt': instant,
            'createdAt': instant,
          },
        ]),
        'salary_payments_v1': jsonEncode([]),
      });
      final data = LocalDataSource(await LocalStore.create());

      await data.initialize();
      await data.initialize();

      final payments = await data.readSalaryPaymentsPage(
        labourId: 'repair',
        offset: 0,
        limit: 20,
      );
      expect(payments.map((row) => row['id']), ['mirror']);
      expect(payments.single['settlesThrough'], day(today));
      expect((await data.readLabour()).single['payments'], hasLength(1));
    },
  );

  test('migration orders mixed offsets by instant then id', () async {
    final today = QuarryTime.today();
    final date = day(today);
    SharedPreferences.setMockInitialValues({
      'labour': jsonEncode([
        {
          'id': 'offsets',
          'name': 'Offsets',
          'salary': 0,
          'otHours': 0,
          'otRate': 0,
          'createdAt': '${date}T00:00:00Z',
          'payments': [
            {
              'id': 'a-local-later-text',
              'amount': 1,
              'paidAt': '${date}T10:00:00+05:30',
            },
            {
              'id': 'b-latest-instant',
              'amount': 1,
              'paidAt': '${date}T06:00:00Z',
            },
            {'id': 'y-equal', 'amount': 1, 'paidAt': '${date}T12:00:00+05:30'},
            {'id': 'z-equal', 'amount': 1, 'paidAt': '${date}T06:30:00Z'},
          ],
        },
      ]),
    });
    final data = LocalDataSource(await LocalStore.create());
    await data.initialize();

    final payments = await data.readSalaryPaymentsPage(
      labourId: 'offsets',
      offset: 0,
      limit: 20,
    );
    expect(
      payments.singleWhere((row) => row['settlesThrough'] != null)['id'],
      'z-equal',
    );
  });

  test(
    'future migration payment fails before writes and leaves marker unset',
    () async {
      final tomorrow = QuarryTime.today().add(const Duration(days: 1));
      final instant = QuarryTime.noonUtc(tomorrow).toIso8601String();
      SharedPreferences.setMockInitialValues({
        'labour': jsonEncode([
          {
            'id': 'future',
            'name': 'Future',
            'salary': 0,
            'otHours': 3,
            'otRate': 10,
            'createdAt': instant,
            'payments': [
              {'id': 'future-payment', 'amount': 1, 'paidAt': instant},
            ],
          },
        ]),
        'salary_payments_v1': jsonEncode([
          {
            'id': 'future-normalized',
            'labourId': 'future',
            'amount': 1,
            'paidAt': instant,
          },
        ]),
      });
      final store = await LocalStore.create();
      final data = LocalDataSource(store);

      await expectLater(data.initialize(), throwsA(isA<StateError>()));
      expect(store.getBool('labour_payroll_v1_migrated'), isFalse);
      expect(
        store.readList('salary_payments_v1').single['id'],
        'future-normalized',
      );
      expect(store.readList('labour').single['otHours'], 3);
    },
  );

  test(
    'legacy labourIds participate in calculation and closed guards',
    () async {
      final data = await source();
      final today = QuarryTime.today();
      await data.writeLabour([
        worker(
          id: 'legacy-load',
          effective: today,
          wageType: 'per_load',
          wageRate: 250,
        ),
      ]);
      await data.writeLoads([
        {
          'id': 'legacy-row',
          'loadedAt': QuarryTime.noonUtc(today).toIso8601String(),
          'labourIds': ['legacy-load'],
        },
      ]);
      expect(
        (await data.readLabourPayrollSummary(day(today))).single['pending'],
        250,
      );
      await expectLater(
        data.saveLabourWorker(
          worker(
            id: 'legacy-load',
            effective: today,
            wageType: 'per_load',
            wageRate: 300,
          ),
        ),
        throwsA(isA<StateError>()),
      );
      await data.payLabourWages({
        'id': 'close-legacy',
        'labourId': 'legacy-load',
        'amount': 250,
        'paidAt': QuarryTime.noonUtc(today).toIso8601String(),
        'note': '',
      });

      await expectLater(
        data.softDelete(QuarryCollection.loads, 'legacy-row'),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        data.updateLoad({
          'id': 'legacy-row',
          'loadedAt': QuarryTime.noonUtc(
            today.add(const Duration(days: 1)),
          ).toIso8601String(),
        }),
        throwsA(isA<StateError>()),
      );
    },
  );

  test('payroll page bounds and future ledger are rejected locally', () async {
    final data = await source();
    final tomorrow = QuarryTime.today().add(const Duration(days: 1));
    await expectLater(
      data.readLabourWageLedgerPage(
        labourId: 'none',
        asOf: day(tomorrow),
        offset: 0,
        limit: 20,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      data.readLabourWageLedgerPage(
        labourId: 'none',
        asOf: day(QuarryTime.today()),
        offset: 0,
        limit: 200,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      data.readSalaryPaymentsPage(labourId: 'none', offset: -1, limit: 20),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      data.readSalaryPaymentsPage(labourId: 'none', offset: 0, limit: 200),
      throwsA(isA<StateError>()),
    );
  });

  // Local startup compatibility regressions seed the exact pre-0050 storage
  // shape before initialize runs.
  test(
    'legacy salary expense survives migration for an unreviewed worker',
    () async {
      final today = QuarryTime.today();
      final instant = QuarryTime.noonUtc(today).toIso8601String();
      SharedPreferences.setMockInitialValues({
        'labour': jsonEncode([
          {
            'id': 'legacy-expense-worker',
            'name': 'Legacy Worker',
            'salary': 100,
            'otHours': 0,
            'otRate': 0,
            'createdAt': instant,
            'payments': [
              {
                'id': 'legacy-expense',
                'amount': 100,
                'paidAt': instant,
                'note': 'Salary expense',
              },
            ],
          },
        ]),
        'expenses': jsonEncode([
          {
            'id': 'legacy-expense',
            'category': 'salary',
            'amount': 100,
            'labourId': 'legacy-expense-worker',
            'otHours': 0,
            'spentAt': instant,
            'createdAt': instant,
          },
        ]),
      });
      final data = LocalDataSource(await LocalStore.create());

      await data.initialize();
      await data.initialize();

      final payments = await data.readSalaryPaymentsPage(
        labourId: 'legacy-expense-worker',
        offset: 0,
        limit: 20,
      );
      expect(payments, hasLength(1));
      expect(payments.single['id'], 'legacy-expense');
      expect(payments.single['settlesThrough'], day(today));
      expect((await data.readLabour()).single['wageRate'], 0);
      expect((await data.readLabour()).single['wageEffectiveFrom'], isNull);

      await data.saveLabourWorker({
        'id': 'legacy-expense-worker',
        'name': 'Legacy Worker',
        'phone': '',
        'role': 'Other',
        'wageType': 'daily',
        'wageRate': 950,
        'otRate': 0,
        'wageEffectiveFrom': day(today),
      });
      final restarted = LocalDataSource(await LocalStore.create());
      await restarted.initialize();
      await restarted.initialize();
      final afterReview = await restarted.readSalaryPaymentsPage(
        labourId: 'legacy-expense-worker',
        offset: 0,
        limit: 20,
      );
      expect(afterReview, hasLength(1));
      expect(afterReview.single['id'], 'legacy-expense');
      expect(afterReview.single['settlesThrough'], day(today));
    },
  );

  test(
    'direct payment with a salary-expense note survives reconciliation',
    () async {
      final today = QuarryTime.today();
      final instant = QuarryTime.noonUtc(today).toIso8601String();
      SharedPreferences.setMockInitialValues({
        'labour_payroll_v1_migrated': true,
        'labour': jsonEncode([worker(id: 'direct-note', effective: today)]),
        'salary_payments_v1': jsonEncode([
          {
            'id': 'direct-payment',
            'labourId': 'direct-note',
            'amount': 10,
            'paidAt': instant,
            'settlesThrough': null,
            'createdAt': instant,
            'note': 'Salary expense',
          },
        ]),
        'expenses': jsonEncode([]),
      });
      final data = LocalDataSource(await LocalStore.create());

      await data.initialize();
      await data.initialize();

      final payments = await data.readSalaryPaymentsPage(
        labourId: 'direct-note',
        offset: 0,
        limit: 20,
      );
      expect(payments, hasLength(1));
      expect(payments.single['id'], 'direct-payment');
      expect(payments.single['note'], 'Salary expense');
    },
  );
}
