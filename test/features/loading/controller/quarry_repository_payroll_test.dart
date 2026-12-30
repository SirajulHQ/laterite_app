import 'package:quarry_manager/core/utils/quarry_time.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/features/auth/model/permissions.dart';
import 'package:quarry_manager/features/labour/model/attendance_status.dart';
import 'package:quarry_manager/features/labour/model/labour.dart';
import 'package:quarry_manager/features/labour/model/labour_advance.dart';
import 'package:quarry_manager/features/labour/model/overtime_entry.dart';
import 'package:quarry_manager/features/labour/model/wage_type.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';

import '../../../helpers/failing_data_source.dart';

class _ReloadFailureDataSource extends FailingDataSource {
  bool failLabourReload = false;

  @override
  Future<List<Map<String, dynamic>>> readLabour() {
    if (failLabourReload) {
      throw StateError('simulated labour reload failure');
    }
    return super.readLabour();
  }
}

class _RecordingWorkerDataSource extends FailingDataSource {
  final workerInputs = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> saveLabourWorker(Map<String, dynamic> input) {
    workerInputs.add(Map<String, dynamic>.from(input));
    return super.saveLabourWorker(input);
  }
}

void main() {
  final today = DateTime(2026, 10, 24);
  final overtime = OvertimeEntry(
    id: 'ot1',
    labourId: 'l1',
    workDate: today,
    hours: 1,
    rate: 40,
  );
  final advance = LabourAdvance(
    id: 'a1',
    labourId: 'l1',
    advanceDate: today,
    amount: 10,
    method: PaymentMethod.cash,
  );
  final payment = SalaryPayment(
    id: 'p1',
    labourId: 'l1',
    amount: 10,
    paidAt: today,
  );

  test(
    'every canonical payroll write fails closed before the data source',
    () async {
      final source = FailingDataSource()..shouldFail = true;
      final repository = QuarryRepository(source);
      final writes = <Future<dynamic> Function()>[
        () => repository.setLabourAttendance(
          labourId: 'l1',
          date: today,
          status: AttendanceStatus.present,
        ),
        () => repository.logLabourOvertime(overtime),
        () => repository.deleteLabourOvertime('ot1'),
        () => repository.restoreLabourOvertime('ot1'),
        () => repository.recordLabourAdvance(advance),
        () => repository.deleteLabourAdvance('a1'),
        () => repository.restoreLabourAdvance('a1'),
        () => repository.payLabourWages('l1', payment),
      ];

      for (final write in writes) {
        await expectLater(write(), throwsA(isA<PermissionDenied>()));
      }
    },
  );

  test(
    'confirmed payroll write notifies once and failure does not notify',
    () async {
      final source = FailingDataSource();
      final repository = QuarryRepository(source, canWrite: true);
      var notifications = 0;
      repository.addListener(() => notifications++);

      await repository.setLabourAttendance(
        labourId: 'l1',
        date: today,
        status: AttendanceStatus.present,
      );
      expect(notifications, 1);

      source.shouldFail = true;
      await expectLater(
        repository.recordLabourAdvance(advance),
        throwsA(isA<StateError>()),
      );
      expect(notifications, 1);
    },
  );

  test('payroll reads are on-demand, uncached and do not notify', () async {
    final source = FailingDataSource();
    final repository = QuarryRepository(source);
    var notifications = 0;
    repository.addListener(() => notifications++);

    expect(await repository.fetchLabourPayrollSummary(today), isEmpty);
    expect(
      await repository.fetchLabourAttendanceMonth(labourId: 'l1', month: today),
      isEmpty,
    );
    expect(
      await repository.fetchLabourWageLedgerPage(
        labourId: 'l1',
        asOf: today,
        offset: 0,
        limit: 20,
      ),
      isEmpty,
    );
    expect((await repository.countLabourHistory('l1')).hasHistory, isFalse);
    expect(
      await repository.fetchSalaryPaymentsPage(
        labourId: 'l1',
        offset: 0,
        limit: 20,
      ),
      isEmpty,
    );
    expect(notifications, 0);
  });

  test('canonical worker save keeps master state and server result', () async {
    final source = FailingDataSource();
    final repository = QuarryRepository(source, canWrite: true);
    final worker = Labour(
      id: 'l1',
      name: 'Worker',
      role: 'Loader',
      wageType: WageType.daily,
      wageRate: 100,
      wageEffectiveFrom: today,
      createdAt: today,
    );
    await repository.saveLabour(worker);
    expect(repository.labourById('l1')?.role, 'Loader');
    expect(repository.labourById('l1')?.wageRate, 100);
  });

  test('canonical worker save sends no legacy compatibility fields', () async {
    final source = _RecordingWorkerDataSource();
    final repository = QuarryRepository(source, canWrite: true);
    final worker = Labour(
      id: 'l1',
      name: 'Worker',
      phone: '123',
      role: 'Loader',
      wageType: WageType.perLoad,
      wageRate: 125,
      wageEffectiveFrom: today,
      salary: 9000,
      otHours: 7,
      otRate: 40,
      legacyOtOpeningHours: 5,
      legacyOtOpeningRate: 30,
      createdAt: today,
      payments: [payment],
    );

    await repository.saveLabour(worker);
    await repository.saveLabour(worker.copyWith(name: 'Edited'));

    expect(source.workerInputs, [
      {
        'id': 'l1',
        'name': 'Worker',
        'phone': '123',
        'role': 'Loader',
        'wageType': 'per_load',
        'wageRate': 125.0,
        'wageEffectiveFrom': '2026-10-24',
        'otRate': 40.0,
      },
      {
        'id': 'l1',
        'name': 'Edited',
        'phone': '123',
        'role': 'Loader',
        'wageType': 'per_load',
        'wageRate': 125.0,
        'wageEffectiveFrom': '2026-10-24',
        'otRate': 40.0,
      },
    ]);
  });

  test(
    'committed wage payment reload failure notifies once and propagates',
    () async {
      final source = _ReloadFailureDataSource();
      final repository = QuarryRepository(source, canWrite: true);
      await repository.saveLabour(
        Labour(
          id: 'l1',
          name: 'Worker',
          wageRate: 100,
          wageEffectiveFrom: today,
          createdAt: today,
        ),
      );
      var notifications = 0;
      repository.addListener(() => notifications++);
      source.failLabourReload = true;

      await expectLater(
        repository.payLabourWages('l1', payment),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'simulated labour reload failure',
          ),
        ),
      );
      expect(notifications, 1);
    },
  );

  test('repository rejects payroll bounds before the data source', () async {
    final source = FailingDataSource()..shouldFail = true;
    final repository = QuarryRepository(source);
    // Tomorrow on the quarry (IST) calendar, whatever the test machine's zone.
    final tomorrow = QuarryTime.today().add(const Duration(days: 1));

    await expectLater(
      repository.fetchLabourWageLedgerPage(
        labourId: 'l1',
        asOf: tomorrow,
        offset: 0,
        limit: 20,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      repository.fetchLabourWageLedgerPage(
        labourId: 'l1',
        asOf: today,
        offset: 0,
        limit: 200,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      repository.fetchSalaryPaymentsPage(labourId: 'l1', offset: -1, limit: 20),
      throwsA(isA<StateError>()),
    );
  });
}
