import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/apptheme/apptheme.dart';
import 'package:quarry_manager/core/utils/formatters.dart';
import 'package:quarry_manager/core/utils/quarry_time.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/labour/model/attendance_day.dart';
import 'package:quarry_manager/features/labour/model/attendance_status.dart';
import 'package:quarry_manager/features/labour/model/labour.dart';
import 'package:quarry_manager/features/labour/model/payroll_summary.dart';
import 'package:quarry_manager/features/labour/model/wage_type.dart';
import 'package:quarry_manager/features/labour/widgets/labour_advance_sheet.dart';
import 'package:quarry_manager/features/labour/widgets/labour_overtime_sheet.dart';
import 'package:quarry_manager/features/labour/widgets/labour_pay_wages_sheet.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';

import '../../helpers/failing_data_source.dart';
import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

class _AmbiguousPayrollDataSource extends FailingDataSource {
  final overtimeIds = <String>[];
  final advanceIds = <String>[];
  final paymentIds = <String>[];
  final overtimeRows = <String>{};
  final advanceRows = <String>{};
  final paymentRows = <String>{};
  Map<String, dynamic>? lastOvertime;
  Completer<void>? advanceGate;
  bool failOvertimeOnce = false;
  bool failAdvanceOnce = false;
  bool failPaymentOnce = false;

  @override
  Future<Map<String, dynamic>> logLabourOvertime(
    Map<String, dynamic> input,
  ) async {
    final id = input['id'].toString();
    overtimeIds.add(id);
    overtimeRows.add(id);
    lastOvertime = Map<String, dynamic>.from(input);
    if (failOvertimeOnce) {
      failOvertimeOnce = false;
      throw StateError('response lost after OT commit');
    }
    return Map<String, dynamic>.from(input);
  }

  @override
  Future<Map<String, dynamic>> recordLabourAdvance(
    Map<String, dynamic> input,
  ) async {
    final id = input['id'].toString();
    advanceIds.add(id);
    advanceRows.add(id);
    final gate = advanceGate;
    if (gate != null) await gate.future;
    if (failAdvanceOnce) {
      failAdvanceOnce = false;
      throw StateError('response lost after advance commit');
    }
    return Map<String, dynamic>.from(input);
  }

  @override
  Future<Map<String, dynamic>> payLabourWages(
    Map<String, dynamic> input,
  ) async {
    // payLabourWages is now only called by recordLabourPayment (direct
    // salary_payment writes). The Pay Wages sheet routes through insertExpense.
    return Map<String, dynamic>.from(input);
  }

  @override
  Future<Map<String, dynamic>> insertExpense(Map<String, dynamic> row) async {
    // Pay Wages now creates a salary expense. Track the id and simulate a
    // one-time failure so the retry test can verify id reuse.
    final id = row['id'].toString();
    paymentIds.add(id);
    paymentRows.add(id);
    if (failPaymentOnce) {
      failPaymentOnce = false;
      throw StateError('response lost after payment commit');
    }
    return Map<String, dynamic>.from(row);
  }

  @override
  Future<List<Map<String, dynamic>>> readLabourPayrollSummary(
    String asOf,
  ) async {
    // Keep returning a non-zero pending so the sheet stays operable between
    // the first (failed) and second (successful) submit taps.
    return [
      {
        'labourId': 'l1',
        'labourName': 'Ramesh',
        'labourRole': 'Crusher Operator',
        'wageType': 'daily',
        'wageRate': 950,
        'periodStart': asOf,
        'periodEnd': asOf,
        'needsWageReview': false,
        'earnedUnits': 1,
        'baseEarned': 950,
        'overtimeHours': 0,
        'overtimePay': 0,
        'advancesTotal': 0,
        'partialPaymentsTotal': 0,
        'pending': 950,
      },
    ];
  }
}

class _DateSummaryDataSource extends FailingDataSource {
  _DateSummaryDataSource(
    this.pendingByDate,
    this.periodStart, {
    this.gates = const {},
  });

  final Map<String, double> pendingByDate;
  final String periodStart;
  final Map<String, Completer<void>> gates;

  @override
  Future<List<Map<String, dynamic>>> readLabourPayrollSummary(
    String asOf,
  ) async {
    final gate = gates[asOf];
    if (gate != null) await gate.future;
    return [
      {
        'labourId': 'l1',
        'labourName': 'Ramesh',
        'labourRole': 'Crusher Operator',
        'wageType': 'daily',
        'wageRate': 950,
        'periodStart': periodStart,
        'periodEnd': asOf,
        'needsWageReview': false,
        'earnedUnits': pendingByDate[asOf] == 0 ? 0 : 1,
        'baseEarned': pendingByDate[asOf] ?? 0,
        'overtimeHours': 0,
        'overtimePay': 0,
        'advancesTotal': 0,
        'partialPaymentsTotal': 0,
        'pending': pendingByDate[asOf] ?? 0,
      },
    ];
  }
}

void main() {
  Future<(QuarryRepository, Labour)> workerWithPending() async {
    final (repository, _) = await buildFlakyRepository();
    final today = QuarryTime.today();
    await repository.saveLabour(
      Labour(
        id: 'l1',
        name: 'Ramesh',
        wageRate: 950,
        wageEffectiveFrom: today,
        otRate: 150,
        createdAt: DateTime.now(),
      ),
    );
    await repository.setLabourAttendance(
      labourId: 'l1',
      date: today,
      status: AttendanceStatus.present,
    );
    return (repository, repository.labour.single);
  }

  PayrollSummary payrollSummary({
    required DateTime today,
    required double pending,
    DateTime? periodStart,
  }) => PayrollSummary(
    labourId: 'l1',
    labourName: 'Ramesh',
    labourRole: 'Crusher Operator',
    wageType: WageType.daily,
    wageRate: 950,
    periodStart: periodStart ?? today,
    periodEnd: today,
    needsWageReview: false,
    earnedUnits: 1,
    baseEarned: pending,
    overtimeHours: 0,
    overtimePay: 0,
    advancesTotal: 0,
    partialPaymentsTotal: 0,
    pending: pending,
  );

  Future<PayrollSummary> summaryFor(
    QuarryRepository repository,
    Labour labour,
  ) async => (await repository.fetchLabourPayrollSummary(
    QuarryTime.today(),
  )).singleWhere((summary) => summary.labourId == labour.id);

  Future<void> pumpHost(
    WidgetTester tester,
    QuarryRepository repository,
    WidgetBuilder sheet,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repository,
        role: AppRole.superuser,
        child: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                useSafeArea: true,
                builder: sheet,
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

  Future<void> pumpLauncher(
    WidgetTester tester,
    QuarryRepository repository,
    Future<void> Function(BuildContext) open,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repository,
        role: AppRole.superuser,
        child: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => open(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('OT preload, half-hour steps, quick chips and submit stay synced', (
    tester,
  ) async {
    final (repository, labour) = await workerWithPending();
    final today = QuarryTime.today();
    final attendance = [
      AttendanceDay(
        date: today,
        overtimeId: 'ot-today',
        overtimeHours: 2,
        overtimeRate: 150,
        overtimeNote: 'Existing',
      ),
      AttendanceDay(
        date: today.subtract(const Duration(days: 1)),
        overtimeId: 'ot-yesterday',
        overtimeHours: 1.5,
        overtimeRate: 150,
      ),
    ];
    await pumpHost(
      tester,
      repository,
      (_) => LabourOvertimeSheet(
        labour: labour,
        attendance: attendance,
        periodStart: today.subtract(const Duration(days: 1)),
        today: today,
      ),
    );

    expect(find.text('Log Overtime Hours'), findsOneWidget);
    expect(find.text('Ramesh · ${Fmt.rupees(150)} / hr'), findsOneWidget);
    expect(find.text('Date'), findsOneWidget);
    expect(find.text('Overtime Hours'), findsOneWidget);
    expect(find.text('2.0'), findsOneWidget);
    expect(find.text('hrs'), findsOneWidget);
    expect(find.text('Today · ${Fmt.dayMonth(today)}'), findsOneWidget);
    expect(
      find.text(
        'Yesterday · ${Fmt.dayMonth(today.subtract(const Duration(days: 1)))}',
      ),
      findsOneWidget,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('labour-date-selector'))).height,
      48,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('labour-ot-minus'))),
      const Size(48, 48),
    );
    expect(find.text('+ ${Fmt.rupees(300)}'), findsOneWidget);
    expect(find.text('2.0 hrs × ${Fmt.rupees(150)} / hr'), findsOneWidget);
    final summaryValue = tester.widget<Text>(find.text('+ ${Fmt.rupees(300)}'));
    final summaryFormula = tester.widget<Text>(
      find.text('2.0 hrs × ${Fmt.rupees(150)} / hr'),
    );
    expect(summaryValue.style!.color, AppColors.accent);
    expect(summaryValue.style!.fontSize, 20);
    expect(summaryFormula.style!.color, Colors.white);
    expect(
      tester.getTopLeft(find.text('Overtime Pay')).dx,
      lessThan(tester.getTopLeft(find.text('+ ${Fmt.rupees(300)}')).dx),
    );
    expect(
      tester.getTopLeft(find.text('2.0 hrs × ${Fmt.rupees(150)} / hr')).dy,
      greaterThan(tester.getTopLeft(find.text('Overtime Pay')).dy),
    );
    expect(find.text('Save OT (+ ${Fmt.rupees(300)})'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('labour-ot-plus')));
    await tester.pump();
    expect(find.text('2.5'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('labour-quick-4')));
    await tester.pump();
    expect(find.text('4.0'), findsOneWidget);
    expect(find.text('+ ${Fmt.rupees(600)}'), findsOneWidget);

    await tester.tap(
      find.text(
        'Yesterday · ${Fmt.dayMonth(today.subtract(const Duration(days: 1)))}',
      ),
    );
    await tester.pump();
    expect(find.text('1.5'), findsOneWidget);
    await tester.tap(find.text('Today · ${Fmt.dayMonth(today)}'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('labour-ot-submit')));
    await tester.pumpAndSettle();

    final month = await repository.fetchLabourAttendanceMonth(
      labourId: labour.id,
      month: today,
    );
    expect(
      month
          .singleWhere((day) => DateUtils.isSameDay(day.date, today))
          .overtimeHours,
      2,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('OT stepper enforces 0.5 and 16 bounds', (tester) async {
    final (repository, labour) = await workerWithPending();
    final today = QuarryTime.today();
    await pumpHost(
      tester,
      repository,
      (_) => LabourOvertimeSheet(
        labour: labour,
        attendance: const [],
        periodStart: today,
        today: today,
      ),
    );

    expect(find.text('Save OT (+ ${Fmt.rupees(150)})'), findsOneWidget);
    expect(tester.widget<Text>(find.text('1.0')).style!.fontSize, 30);
    for (var i = 0; i < 40; i++) {
      await tester.tap(
        find.byKey(const ValueKey('labour-ot-plus')),
        warnIfMissed: false,
      );
    }
    await tester.pump();
    expect(find.text('16.0'), findsOneWidget);
    final plus = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('labour-ot-plus')),
    );
    expect(plus.onPressed, isNull);
  });

  testWidgets('advance quick/typing sync, over-pending block and UPI mapping', (
    tester,
  ) async {
    final (repository, labour) = await workerWithPending();
    await pumpHost(
      tester,
      repository,
      (_) => LabourAdvanceSheet(
        labour: labour,
        pending: 950,
        periodStart: QuarryTime.today().subtract(const Duration(days: 1)),
        today: QuarryTime.today(),
      ),
    );

    expect(find.text('Record Cash Advance'), findsOneWidget);
    expect(find.text('Ramesh · Pending ${Fmt.rupees(950)}'), findsOneWidget);
    expect(find.text('Advance Amount (₹)'), findsOneWidget);
    expect(find.text('Date'), findsOneWidget);
    expect(find.text('Paid Via'), findsOneWidget);
    expect(find.text('Cash'), findsOneWidget);
    expect(find.text('UPI / GPay'), findsOneWidget);
    expect(find.text('Note (optional)'), findsOneWidget);
    expect(find.text('e.g. Personal / medical advance'), findsOneWidget);
    expect(
      find.text('Today · ${Fmt.dayMonth(QuarryTime.today())}'),
      findsOneWidget,
    );
    expect(find.text('₹ 500'), findsOneWidget);
    expect(find.text('₹ 1,000'), findsOneWidget);
    expect(find.text('₹ 2,000'), findsOneWidget);
    expect(find.text('₹ 3,000'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('labour-quick-500')));
    await tester.pump();
    expect(
      tester
          .getSize(find.byKey(const ValueKey('labour-advance-method')))
          .height,
      48,
    );
    final amount = tester.widget<TextField>(
      find.byKey(const ValueKey('labour-advance-amount')),
    );
    expect(amount.controller!.text, '500');
    expect(find.text(Fmt.rupees(450)), findsOneWidget);
    expect(
      find.text('${Fmt.rupees(950)} – ${Fmt.rupees(500)}'),
      findsOneWidget,
    );
    expect(find.text('Save Advance (- ${Fmt.rupees(500)})'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('labour-advance-amount')),
      '1000',
    );
    await tester.pump();
    expect(find.text('Amount cannot exceed pending wages'), findsOneWidget);
    final disabled = tester.widget<ElevatedButton>(
      find.byKey(const ValueKey('labour-advance-submit')),
    );
    expect(disabled.onPressed, isNull);

    await tester.enterText(
      find.byKey(const ValueKey('labour-advance-amount')),
      '500',
    );
    await tester.pump();
    await tester.tap(find.text('UPI / GPay'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('labour-advance-submit')));
    await tester.pumpAndSettle();

    final ledger = await repository.fetchLabourWageLedgerPage(
      labourId: labour.id,
      asOf: QuarryTime.today(),
      offset: 0,
      limit: 20,
    );
    expect(ledger.any((entry) => entry.subtitle.startsWith('UPI')), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Pay Wages supports partial payment and validates amount', (
    tester,
  ) async {
    final (repository, labour) = await workerWithPending();
    final currentSummary = await summaryFor(repository, labour);
    await pumpHost(
      tester,
      repository,
      (_) => LabourPayWagesSheet(
        labour: labour,
        summary: currentSummary,
        today: QuarryTime.today(),
      ),
    );

    expect(find.text('Pay Wages'), findsWidgets);
    expect(find.text('Ramesh · Pending ${Fmt.rupees(950)}'), findsOneWidget);
    expect(find.text('Payment Amount (₹)'), findsOneWidget);
    expect(find.text('Date'), findsOneWidget);
    expect(find.text('Note (optional)'), findsOneWidget);
    expect(
      find.text('Today · ${Fmt.dayMonth(QuarryTime.today())}'),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('labour-pay-amount')),
      '951',
    );
    await tester.pump();
    expect(find.text('Amount cannot exceed pending wages'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('labour-pay-amount')),
      '500',
    );
    await tester.pump();
    expect(
      find.text('${Fmt.rupees(950)} – ${Fmt.rupees(500)}'),
      findsOneWidget,
    );
    expect(find.text(Fmt.rupees(450)), findsOneWidget);
    expect(find.text('Pay Wages (${Fmt.rupees(500)})'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('labour-pay-submit')));
    await tester.pumpAndSettle();

    final summary = await repository.fetchLabourPayrollSummary(
      QuarryTime.today(),
    );
    expect(summary.single.pending, 450);
    expect(summary.single.partialPaymentsTotal, 500);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Pay Wages full amount becomes a full settlement', (
    tester,
  ) async {
    final (repository, labour) = await workerWithPending();
    final currentSummary = await summaryFor(repository, labour);
    await pumpHost(
      tester,
      repository,
      (_) => LabourPayWagesSheet(
        labour: labour,
        summary: currentSummary,
        today: QuarryTime.today(),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('labour-pay-full')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('labour-pay-submit')));
    await tester.pumpAndSettle();

    final summary = await repository.fetchLabourPayrollSummary(
      QuarryTime.today(),
    );
    expect(summary.single.pending, 0);
    final payments = await repository.fetchSalaryPaymentsPage(
      labourId: labour.id,
      offset: 0,
      limit: 10,
    );
    expect(payments.single.settlesThrough, QuarryTime.today());
    expect(tester.takeException(), isNull);
  });

  testWidgets('new OT retry reuses one draft id without a duplicate', (
    tester,
  ) async {
    final source = _AmbiguousPayrollDataSource()..failOvertimeOnce = true;
    final repository = QuarryRepository(source, canWrite: true);
    final today = QuarryTime.today();
    final labour = Labour(
      id: 'l1',
      name: 'Ramesh',
      otRate: 150,
      createdAt: today,
    );
    await pumpHost(
      tester,
      repository,
      (_) => LabourOvertimeSheet(
        labour: labour,
        attendance: const [],
        periodStart: today,
        today: today,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('labour-ot-submit')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.byKey(const ValueKey('labour-ot-submit')));
    await tester.pumpAndSettle();

    expect(source.overtimeIds, hasLength(2));
    expect(source.overtimeIds.toSet(), hasLength(1));
    expect(source.overtimeRows, hasLength(1));
  });

  testWidgets('advance retry reuses one operation id without a duplicate', (
    tester,
  ) async {
    final source = _AmbiguousPayrollDataSource()..failAdvanceOnce = true;
    final repository = QuarryRepository(source, canWrite: true);
    final today = QuarryTime.today();
    final labour = Labour(id: 'l1', name: 'Ramesh', createdAt: today);
    await pumpHost(
      tester,
      repository,
      (_) => LabourAdvanceSheet(
        labour: labour,
        pending: 950,
        periodStart: today,
        today: today,
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('labour-advance-amount')),
      '500',
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('labour-advance-submit')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.byKey(const ValueKey('labour-advance-submit')));
    await tester.pumpAndSettle();

    expect(source.advanceIds, hasLength(2));
    expect(source.advanceIds.toSet(), hasLength(1));
    expect(source.advanceRows, hasLength(1));
  });

  testWidgets('payment retry reuses one operation id without a duplicate', (
    tester,
  ) async {
    final source = _AmbiguousPayrollDataSource()..failPaymentOnce = true;
    final repository = QuarryRepository(source, canWrite: true);
    final today = QuarryTime.today();
    final labour = Labour(id: 'l1', name: 'Ramesh', createdAt: today);
    await pumpHost(
      tester,
      repository,
      (_) => LabourPayWagesSheet(
        labour: labour,
        summary: payrollSummary(today: today, pending: 950),
        today: today,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('labour-pay-submit')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.byKey(const ValueKey('labour-pay-submit')));
    await tester.pumpAndSettle();

    expect(source.paymentIds, hasLength(2));
    expect(source.paymentIds.toSet(), hasLength(1));
    expect(source.paymentRows, hasLength(1));
  });

  testWidgets('unresolved advance locks controls, close, back and route', (
    tester,
  ) async {
    final source = _AmbiguousPayrollDataSource()
      ..advanceGate = Completer<void>();
    final repository = QuarryRepository(source, canWrite: true);
    final today = QuarryTime.today();
    final labour = Labour(id: 'l1', name: 'Ramesh', createdAt: today);
    await pumpLauncher(tester, repository, (context) async {
      await showLabourAdvanceSheet(
        context,
        labour: labour,
        pending: 950,
        periodStart: today,
        today: today,
      );
    });
    await tester.enterText(
      find.byKey(const ValueKey('labour-advance-amount')),
      '500',
    );
    await tester.pump();
    tester
        .widget<ElevatedButton>(
          find.byKey(const ValueKey('labour-advance-submit')),
        )
        .onPressed!();
    await tester.pump();
    expect(source.advanceIds, hasLength(1));

    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('labour-sheet-close')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(const ValueKey('labour-sheet-cancel')),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('labour-quick-500')))
          .onSelected,
      isNull,
    );
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('labour-advance-amount')),
          )
          .enabled,
      isFalse,
    );
    expect(
      tester.widget<ModalBarrier>(find.byType(ModalBarrier).last).dismissible,
      isFalse,
    );

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Record Cash Advance'), findsOneWidget);

    source.advanceGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Record Cash Advance'), findsNothing);
  });

  testWidgets('period start disables Yesterday in every payroll sheet', (
    tester,
  ) async {
    final source = _AmbiguousPayrollDataSource();
    final repository = QuarryRepository(source, canWrite: true);
    final today = QuarryTime.today();
    final labour = Labour(
      id: 'l1',
      name: 'Ramesh',
      otRate: 150,
      createdAt: today,
    );

    Future<void> expectYesterdayDisabled(WidgetBuilder builder) async {
      await pumpHost(tester, repository, builder);
      final semantics = tester.widget<Semantics>(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label?.startsWith('Yesterday') == true,
        ),
      );
      expect(semantics.properties.enabled, isFalse);
      await tester.tap(find.byKey(const ValueKey('labour-sheet-cancel')));
      await tester.pumpAndSettle();
    }

    await expectYesterdayDisabled(
      (_) => LabourOvertimeSheet(
        labour: labour,
        attendance: const [],
        periodStart: today,
        today: today,
      ),
    );
    await expectYesterdayDisabled(
      (_) => LabourAdvanceSheet(
        labour: labour,
        pending: 950,
        periodStart: today,
        today: today,
      ),
    );
    await expectYesterdayDisabled(
      (_) => LabourPayWagesSheet(
        labour: labour,
        summary: payrollSummary(today: today, pending: 950),
        today: today,
      ),
    );
  });

  testWidgets(
    'Yesterday pay reloads that date instead of using today earnings',
    (tester) async {
      final today = QuarryTime.today();
      final yesterday = today.subtract(const Duration(days: 1));
      String key(DateTime date) => date.toIso8601String().substring(0, 10);
      final source = _DateSummaryDataSource({
        key(today): 950,
        key(yesterday): 0,
      }, key(yesterday));
      final repository = QuarryRepository(source, canWrite: true);
      final labour = Labour(id: 'l1', name: 'Ramesh', createdAt: today);
      await pumpHost(
        tester,
        repository,
        (_) => LabourPayWagesSheet(
          labour: labour,
          summary: payrollSummary(
            today: today,
            pending: 950,
            periodStart: yesterday,
          ),
          today: today,
        ),
      );

      await tester.tap(find.text('Yesterday · ${Fmt.dayMonth(yesterday)}'));
      await tester.pumpAndSettle();

      expect(find.text('Ramesh · Pending ${Fmt.rupees(0)}'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('labour-pay-amount')))
            .controller!
            .text,
        '0',
      );
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(const ValueKey('labour-pay-full')),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<ElevatedButton>(
              find.byKey(const ValueKey('labour-pay-submit')),
            )
            .onPressed,
        isNull,
      );
      expect(find.text('${Fmt.rupees(0)} – ${Fmt.rupees(0)}'), findsOneWidget);
    },
  );

  testWidgets('pay date loading disables writes and stale result cannot win', (
    tester,
  ) async {
    final today = QuarryTime.today();
    final yesterday = today.subtract(const Duration(days: 1));
    String key(DateTime date) => date.toIso8601String().substring(0, 10);
    final gate = Completer<void>();
    final source = _DateSummaryDataSource(
      {key(today): 950, key(yesterday): 100},
      key(yesterday),
      gates: {key(yesterday): gate},
    );
    final repository = QuarryRepository(source, canWrite: true);
    final labour = Labour(id: 'l1', name: 'Ramesh', createdAt: today);
    await pumpHost(
      tester,
      repository,
      (_) => LabourPayWagesSheet(
        labour: labour,
        summary: payrollSummary(
          today: today,
          pending: 950,
          periodStart: yesterday,
        ),
        today: today,
      ),
    );

    await tester.tap(find.text('Yesterday · ${Fmt.dayMonth(yesterday)}'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('labour-pay-amount')))
          .enabled,
      isFalse,
    );
    expect(
      tester
          .widget<ElevatedButton>(
            find.byKey(const ValueKey('labour-pay-submit')),
          )
          .onPressed,
      isNull,
    );

    await tester.tap(find.text('Today · ${Fmt.dayMonth(today)}'));
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();

    expect(find.text('Ramesh · Pending ${Fmt.rupees(950)}'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('labour-pay-amount')))
          .controller!
          .text,
      '950',
    );
  });

  testWidgets('existing OT keeps its stored rate snapshot when saved', (
    tester,
  ) async {
    final source = _AmbiguousPayrollDataSource();
    final repository = QuarryRepository(source, canWrite: true);
    final today = QuarryTime.today();
    final labour = Labour(
      id: 'l1',
      name: 'Ramesh',
      otRate: 200,
      createdAt: today,
    );
    await pumpHost(
      tester,
      repository,
      (_) => LabourOvertimeSheet(
        labour: labour,
        attendance: [
          AttendanceDay(
            date: today,
            overtimeId: 'ot-existing',
            overtimeHours: 2,
            overtimeRate: 150,
            overtimeNote: 'Existing',
          ),
        ],
        periodStart: today,
        today: today,
      ),
    );

    expect(find.text('2.0 hrs × ${Fmt.rupees(150)} / hr'), findsOneWidget);
    expect(find.text('+ ${Fmt.rupees(300)}'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('labour-ot-submit')));
    await tester.pumpAndSettle();

    expect(source.lastOvertime?['id'], 'ot-existing');
    expect(source.lastOvertime?['rate'], 150);
  });

  testWidgets('390px sheet summaries fit maximum supported amounts', (
    tester,
  ) async {
    final repository = QuarryRepository(
      _AmbiguousPayrollDataSource(),
      canWrite: true,
    );
    final today = QuarryTime.today();
    const maximum = 999999999999.99;
    final labour = Labour(
      id: 'l1',
      name: 'Ramesh',
      otRate: 9999999999.99,
      createdAt: today,
    );

    await pumpHost(
      tester,
      repository,
      (_) => LabourOvertimeSheet(
        labour: labour,
        attendance: [
          AttendanceDay(
            date: today,
            overtimeId: 'ot-max',
            overtimeHours: 16,
            overtimeRate: 9999999999.99,
          ),
        ],
        periodStart: today,
        today: today,
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('labour-sheet-cancel')));
    await tester.pumpAndSettle();

    await pumpHost(
      tester,
      repository,
      (_) => LabourAdvanceSheet(
        labour: labour,
        pending: maximum,
        periodStart: today,
        today: today,
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('labour-advance-amount')),
      '999999999999.99',
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('labour-sheet-cancel')));
    await tester.pumpAndSettle();

    await pumpHost(
      tester,
      repository,
      (_) => LabourPayWagesSheet(
        labour: labour,
        summary: payrollSummary(today: today, pending: maximum),
        today: today,
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
