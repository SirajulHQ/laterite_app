import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/apptheme/apptheme.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/formatters.dart';
import 'package:quarry_manager/core/utils/quarry_time.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/labour/model/attendance_status.dart';
import 'package:quarry_manager/features/labour/model/labour.dart';
import 'package:quarry_manager/features/labour/model/labour_advance.dart';
import 'package:quarry_manager/features/labour/model/overtime_entry.dart';
import 'package:quarry_manager/features/labour/view/labour_detail_page.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';

import '../../helpers/failing_data_source.dart';
import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

class _FirstDayDetailDataSource extends FailingDataSource {
  @override
  Future<List<Map<String, dynamic>>> readLabourPayrollSummary(
    String asOf,
  ) async => [
    {
      'labourId': 'l1',
      'labourName': 'Ramesh',
      'labourRole': 'Crusher Operator',
      'wageType': 'daily',
      'wageRate': 950,
      'periodStart': '2026-11-30',
      'periodEnd': asOf,
      'needsWageReview': false,
      'earnedUnits': 0,
      'baseEarned': 0,
      'overtimeHours': 1.5,
      'overtimePay': 225,
      'advancesTotal': 0,
      'partialPaymentsTotal': 0,
      'pending': 225,
    },
  ];

  @override
  Future<List<Map<String, dynamic>>> readLabourAttendanceMonth({
    required String labourId,
    required String month,
  }) async => month.startsWith('2026-11')
      ? [
          {
            'date': '2026-11-30',
            'attendanceId': null,
            'status': null,
            'overtimeId': 'ot-prior-month',
            'overtimeHours': 1.5,
            'overtimeRate': 150,
            'overtimeNote': 'Month-end work',
          },
        ]
      : const [];

  @override
  Future<List<Map<String, dynamic>>> readLabourWageLedgerPage({
    required String labourId,
    required String asOf,
    required int offset,
    required int limit,
  }) async => const [];
}

class _ClosedPeriodDetailDataSource extends FailingDataSource {
  @override
  Future<List<Map<String, dynamic>>> readLabourPayrollSummary(
    String asOf,
  ) async => [
    {
      'labourId': 'l1',
      'labourName': 'Ramesh',
      'labourRole': 'Crusher Operator',
      'wageType': 'daily',
      'wageRate': 950,
      'periodStart': '2026-10-15',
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

  @override
  Future<List<Map<String, dynamic>>> readLabourAttendanceMonth({
    required String labourId,
    required String month,
  }) async => const [];

  @override
  Future<List<Map<String, dynamic>>> readLabourWageLedgerPage({
    required String labourId,
    required String asOf,
    required int offset,
    required int limit,
  }) async => const [];
}

class _MaximumDetailDataSource extends _ClosedPeriodDetailDataSource {
  static const maximum = 999999999999.99;

  @override
  Future<List<Map<String, dynamic>>> readLabourPayrollSummary(
    String asOf,
  ) async => [
    {
      ...(await super.readLabourPayrollSummary(asOf)).single,
      'periodStart': asOf,
      'pending': maximum,
      'baseEarned': maximum,
    },
  ];

  @override
  Future<List<Map<String, dynamic>>> readLabourWageLedgerPage({
    required String labourId,
    required String asOf,
    required int offset,
    required int limit,
  }) async => [
    {
      'entryId': 'earned-max',
      'entryType': 'earned',
      'date': asOf,
      'amount': maximum,
      'title': 'Daily wages earned',
      'subtitle': 'Maximum supported amount',
    },
  ];
}

void main() {
  Future<(QuarryRepository, Labour)> seeded() async {
    final (repository, _) = await buildFlakyRepository();
    final today = QuarryTime.today();
    final labour = Labour(
      id: 'l1',
      name: 'Ramesh',
      phone: '9847012345',
      role: 'Crusher Operator',
      wageRate: 950,
      wageEffectiveFrom: today,
      otRate: 150,
      createdAt: QuarryTime.noonUtc(today),
    );
    await repository.saveLabour(labour);
    await repository.setLabourAttendance(
      labourId: labour.id,
      date: today,
      status: AttendanceStatus.absent,
    );
    await repository.logLabourOvertime(
      OvertimeEntry(
        id: 'ot1',
        labourId: labour.id,
        workDate: today,
        hours: 2,
        rate: labour.otRate,
        note: 'Crusher cleanup',
      ),
    );
    await repository.recordLabourAdvance(
      LabourAdvance(
        id: 'a1',
        labourId: labour.id,
        advanceDate: today,
        amount: 100,
        method: PaymentMethod.cash,
        note: 'Tea',
      ),
    );
    return (repository, repository.labour.single);
  }

  Future<void> pumpDetail(
    WidgetTester tester,
    QuarryRepository repository, {
    AppRole role = AppRole.superuser,
    DateTime Function()? clock,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repository,
        role: role,
        child: LabourDetailPage(labourId: 'l1', clock: clock),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('390px detail shows canonical pending, attendance and ledger', (
    tester,
  ) async {
    final (repository, _) = await seeded();
    await pumpDetail(tester, repository);

    expect(find.text(Fmt.rupees(200)), findsWidgets);
    expect(find.text('Pending'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('Pending')).style!.color,
      AppColors.textMuted,
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('labour-detail-pending')))
          .style!
          .fontSize,
      20,
    );
    expect(find.textContaining('hrs OT'), findsOneWidget);
    expect(find.text('Wage Ledger & Advances'), findsOneWidget);
    expect(find.text('Overtime'), findsOneWidget);
    expect(find.text('Advance'), findsOneWidget);
    expect(find.text('+${Fmt.rupees(300)}'), findsOneWidget);
    expect(tester.widget<Text>(find.text('Overtime')).style!.fontSize, 15);
    expect(
      tester.widget<Text>(find.text('+${Fmt.rupees(300)}')).style!.fontSize,
      16,
    );
    final logOt = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('labour-log-overtime')),
    );
    final logOtShape =
        logOt.style?.shape?.resolve({}) as RoundedRectangleBorder;
    expect(logOtShape.borderRadius, BorderRadius.circular(12));
    expect(find.text(Fmt.rupees(-100)), findsOneWidget);
    expect(find.byKey(const ValueKey('labour-pay-wages')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('today is amber while chooser selects the underlying status', (
    tester,
  ) async {
    final (repository, _) = await seeded();
    await pumpDetail(tester, repository);
    final today = QuarryTime.today();
    final dayFinder = find.byKey(ValueKey('labour-attendance-${today.day}'));
    final decorated = find.descendant(
      of: dayFinder,
      matching: find.byWidgetPredicate(
        (widget) => widget is Container && widget.decoration is BoxDecoration,
      ),
    );
    final box =
        tester.widget<Container>(decorated.last).decoration! as BoxDecoration;
    expect(box.color, AppColors.accent);

    await tester.tap(dayFinder);
    await tester.pumpAndSettle();
    final absent = tester.widget<ListTile>(
      find.byKey(const ValueKey('attendance-choice-absent')),
    );
    expect(absent.selected, isTrue);
  });

  testWidgets('attendance statuses use reference container colors', (
    tester,
  ) async {
    final (repository, source) = await buildFlakyRepository();
    final current = QuarryTime.today();
    final previousMonth = DateTime(current.year, current.month - 1);
    final fixed = DateTime(previousMonth.year, previousMonth.month, 16);
    final worker = Labour(
      id: 'l1',
      name: 'Ramesh',
      wageRate: 950,
      wageEffectiveFrom: DateTime(fixed.year, fixed.month, 1),
      otRate: 150,
      createdAt: QuarryTime.noonUtc(fixed),
    );
    await source.writeLabour([worker.toJson()]);
    await repository.refresh();
    for (final entry in <(int, AttendanceStatus)>[
      (10, AttendanceStatus.present),
      (11, AttendanceStatus.absent),
      (12, AttendanceStatus.off),
    ]) {
      await repository.setLabourAttendance(
        labourId: 'l1',
        date: DateTime(fixed.year, fixed.month, entry.$1),
        status: entry.$2,
      );
    }
    await pumpDetail(tester, repository, clock: () => fixed);

    BoxDecoration decorationFor(int day) {
      final decorated = find.descendant(
        of: find.byKey(ValueKey('labour-attendance-$day')),
        matching: find.byWidgetPredicate(
          (widget) => widget is Container && widget.decoration is BoxDecoration,
        ),
      );
      return tester.widget<Container>(decorated.last).decoration!
          as BoxDecoration;
    }

    Color? textColorFor(int day) => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(ValueKey('labour-attendance-$day')),
            matching: find.text('$day'),
          ),
        )
        .style!
        .color;

    final colors = tester
        .element(find.byKey(const ValueKey('labour-attendance-card')))
        .colors;
    expect(decorationFor(10).color, AppColors.successContainer);
    expect(textColorFor(10), AppColors.success);
    expect(decorationFor(11).color, AppColors.errorContainer);
    expect(textColorFor(11), AppColors.error);
    expect(decorationFor(12).color, colors.surfaceLight);
    expect(textColorFor(12), AppColors.textMuted);
    expect(decorationFor(13).color, Colors.white);
    expect(decorationFor(13).border, isNotNull);
    expect(decorationFor(16).color, AppColors.accent);
    expect(textColorFor(16), isNot(Colors.white));
    expect(tester.takeException(), isNull);
  });

  testWidgets('calendar is M-S aligned and future days are disabled', (
    tester,
  ) async {
    final (repository, _) = await seeded();
    await pumpDetail(tester, repository);

    expect(find.text('M'), findsOneWidget);
    expect(find.text('T'), findsNWidgets(2));
    expect(find.text('W'), findsOneWidget);
    expect(find.text('F'), findsOneWidget);
    expect(find.text('S'), findsNWidgets(2));
    final tops = [
      tester.getTopLeft(find.text('M')).dy,
      tester.getTopLeft(find.text('T').first).dy,
      tester.getTopLeft(find.text('W')).dy,
      tester.getTopLeft(find.text('T').last).dy,
      tester.getTopLeft(find.text('F')).dy,
      tester.getTopLeft(find.text('S').first).dy,
      tester.getTopLeft(find.text('S').last).dy,
    ];
    expect(tops.toSet(), hasLength(1));

    final today = QuarryTime.today();
    final todayText = tester.widget<Text>(
      find.descendant(
        of: find.byKey(ValueKey('labour-attendance-${today.day}')),
        matching: find.text('${today.day}'),
      ),
    );
    expect(todayText.style!.fontSize, 13);
    final title = tester.widget<Text>(
      find.text('${Fmt.monthYear(today)} Attendance'),
    );
    expect(title.style!.fontSize, 16);

    final daysInMonth = DateTime(today.year, today.month + 1, 0).day;
    if (today.day < daysInMonth) {
      final future = tester.widget<InkWell>(
        find.byKey(ValueKey('labour-attendance-${today.day + 1}')),
      );
      expect(future.onTap, isNull);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('read-only detail hides every mutating control', (tester) async {
    final (repository, _) = await seeded();
    await pumpDetail(tester, repository, role: AppRole.user);

    expect(find.byKey(const ValueKey('labour-detail-edit')), findsNothing);
    expect(find.byKey(const ValueKey('labour-detail-menu')), findsNothing);
    expect(find.byKey(const ValueKey('labour-log-overtime')), findsNothing);
    expect(find.byKey(const ValueKey('labour-pay-wages')), findsNothing);

    final today = QuarryTime.today();
    final day = tester.widget<InkWell>(
      find.byKey(ValueKey('labour-attendance-${today.day}')),
    );
    expect(day.onTap, isNull);
  });

  testWidgets('unreviewed worker shows review state and disables payment', (
    tester,
  ) async {
    final (repository, source) = await buildFlakyRepository();
    final worker = Labour(
      id: 'l1',
      name: 'Legacy',
      wageRate: 0,
      createdAt: DateTime.now(),
    );
    await source.writeLabour([worker.toJson()]);
    await repository.refresh();
    await pumpDetail(tester, repository);

    expect(find.text('Review wage rate'), findsOneWidget);
    expect(find.text(Fmt.rupees(0)), findsWidgets);
    final pay = tester.widget<ElevatedButton>(
      find.byKey(const ValueKey('labour-pay-wages')),
    );
    expect(pay.onPressed, isNull);
  });

  testWidgets('closed attendance days stay visible but are inert', (
    tester,
  ) async {
    final source = _ClosedPeriodDetailDataSource();
    final repository = QuarryRepository(source, canWrite: true);
    final fixed = DateTime(2026, 10, 20);
    await repository.saveLabour(
      Labour(
        id: 'l1',
        name: 'Ramesh',
        wageRate: 950,
        wageEffectiveFrom: DateTime(2026, 10, 1),
        createdAt: fixed,
      ),
    );
    await pumpDetail(tester, repository, clock: () => fixed);

    final closed = tester.widget<InkWell>(
      find.byKey(const ValueKey('labour-attendance-14')),
    );
    final open = tester.widget<InkWell>(
      find.byKey(const ValueKey('labour-attendance-15')),
    );
    expect(closed.onTap, isNull);
    expect(open.onTap, isNotNull);
    expect(find.text('14'), findsOneWidget);
  });

  testWidgets('day-one detail preloads Yesterday OT from the previous month', (
    tester,
  ) async {
    final source = _FirstDayDetailDataSource();
    final repository = QuarryRepository(source, canWrite: true);
    final fixed = DateTime(2026, 12, 1);
    await repository.saveLabour(
      Labour(
        id: 'l1',
        name: 'Ramesh',
        wageRate: 950,
        wageEffectiveFrom: DateTime(2026, 11, 30),
        otRate: 200,
        createdAt: fixed,
      ),
    );
    await pumpDetail(tester, repository, clock: () => fixed);

    await tester.ensureVisible(
      find.byKey(const ValueKey('labour-log-overtime')),
    );
    await tester.tap(find.byKey(const ValueKey('labour-log-overtime')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text('Yesterday · ${Fmt.dayMonth(DateTime(2026, 11, 30))}'),
    );
    await tester.pump();

    expect(find.text('1.5'), findsOneWidget);
    expect(find.text('1.5 hrs × ${Fmt.rupees(150)} / hr'), findsOneWidget);
    expect(find.text('Month-end work'), findsOneWidget);
  });

  testWidgets('390px detail and ledger fit numeric 14 scale amounts', (
    tester,
  ) async {
    final source = _MaximumDetailDataSource();
    final repository = QuarryRepository(source, canWrite: true);
    final fixed = DateTime(2026, 10, 20);
    await repository.saveLabour(
      Labour(
        id: 'l1',
        name: 'Ramesh',
        wageRate: 950,
        wageEffectiveFrom: fixed,
        createdAt: fixed,
      ),
    );
    await pumpDetail(tester, repository, clock: () => fixed);

    expect(
      find.text(Fmt.rupees(_MaximumDetailDataSource.maximum)),
      findsWidgets,
    );
    expect(
      find.text('+${Fmt.rupees(_MaximumDetailDataSource.maximum)}'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
