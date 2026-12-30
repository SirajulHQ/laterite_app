import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/utils/formatters.dart';
import 'package:quarry_manager/core/utils/quarry_time.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/labour/model/attendance_status.dart';
import 'package:quarry_manager/features/labour/model/labour.dart';
import 'package:quarry_manager/features/labour/model/wage_type.dart';
import 'package:quarry_manager/features/labour/view/labour_detail_page.dart';
import 'package:quarry_manager/features/labour/view/labour_form_page.dart';
import 'package:quarry_manager/features/labour/view/labour_page.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';

import '../../helpers/failing_data_source.dart';
import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

class _MaximumListDataSource extends FailingDataSource {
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
      'periodStart': asOf,
      'periodEnd': asOf,
      'needsWageReview': false,
      'earnedUnits': 1,
      'baseEarned': 999999999999.99,
      'overtimeHours': 0,
      'overtimePay': 0,
      'advancesTotal': 0,
      'partialPaymentsTotal': 0,
      'pending': 999999999999.99,
    },
  ];
}

void main() {
  final today = QuarryTime.today();

  Labour worker(
    String id,
    String name, {
    String role = 'Crusher Operator',
    WageType wageType = WageType.daily,
    double wageRate = 950,
    DateTime? effective,
  }) => Labour(
    id: id,
    name: name,
    role: role,
    wageType: wageType,
    wageRate: wageRate,
    wageEffectiveFrom: effective ?? today,
    otRate: 150,
    createdAt: QuarryTime.noonUtc(today),
  );

  Future<(QuarryRepository, FlakyReadDataSource)> seeded() async {
    final built = await buildFlakyRepository();
    await built.$1.saveLabour(worker('l1', 'Ramesh'));
    await built.$1.saveLabour(
      worker(
        'l2',
        'Suresh',
        role: 'Driver',
        wageType: WageType.perLoad,
        wageRate: 120,
      ),
    );
    await built.$2.writeLabour([
      ...built.$1.labour.map((item) => item.toJson()),
      worker(
        'l3',
        'Mahesh',
        role: 'Helper',
        wageRate: 0,
      ).copyWith(wageRate: 0).toJson()..['wageEffectiveFrom'] = null,
    ]);
    await built.$1.refresh();
    await built.$1.setLabourAttendance(
      labourId: 'l1',
      date: today,
      status: AttendanceStatus.present,
    );
    return built;
  }

  Future<void> pumpPage(
    WidgetTester tester,
    QuarryRepository repository, {
    AppRole role = AppRole.superuser,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repository,
        role: role,
        child: LabourPage(clock: () => today),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder search() => find.byKey(const ValueKey('labour-search'));

  testWidgets('390px list sums only positive pending and has no legacy chips', (
    tester,
  ) async {
    final (repository, _) = await seeded();
    await pumpPage(tester, repository);

    expect(find.text('Labour & Wages'), findsOneWidget);
    expect(find.text('${Fmt.rupees(950)} due'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('Settled'), findsOneWidget);
    expect(find.text('Review wage rate'), findsOneWidget);
    expect(
      find.text('Crusher Operator · ${Fmt.rupees(950)} / day'),
      findsOneWidget,
    );
    expect(find.text('Driver · ${Fmt.rupees(120)} / load'), findsOneWidget);
    expect(find.text(Fmt.rupees(0)), findsWidgets);
    expect(find.byType(FilterChip), findsNothing);
    expect(find.textContaining('Total payout'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('390px list card fits a numeric 14 scale pending amount', (
    tester,
  ) async {
    final source = _MaximumListDataSource();
    final repository = QuarryRepository(source, canWrite: true);
    await repository.saveLabour(worker('l1', 'Ramesh'));
    await pumpPage(tester, repository);

    expect(find.text(Fmt.rupees(999999999999.99)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search is local, case-insensitive, and matches name or role', (
    tester,
  ) async {
    final (repository, _) = await seeded();
    await pumpPage(tester, repository);

    await tester.enterText(search(), '  driver ');
    await tester.pump();
    expect(find.text('Suresh'), findsOneWidget);
    expect(find.text('Ramesh'), findsNothing);

    await tester.enterText(search(), 'mAh');
    await tester.pump();
    expect(find.text('Mahesh'), findsOneWidget);
    expect(find.text('Suresh'), findsNothing);
  });

  testWidgets('read-only users can search and open detail but see no FAB', (
    tester,
  ) async {
    final (repository, _) = await seeded();
    await pumpPage(tester, repository, role: AppRole.user);

    expect(find.byKey(const ValueKey('labour-add')), findsNothing);
    await tester.tap(find.text('Ramesh'));
    await tester.pumpAndSettle();
    expect(find.byType(LabourDetailPage), findsOneWidget);
  });

  testWidgets('FAB opens the canonical add-worker form', (tester) async {
    final (repository, _) = await seeded();
    await pumpPage(tester, repository);

    await tester.tap(find.byKey(const ValueKey('labour-add')));
    await tester.pumpAndSettle();
    expect(find.byType(LabourFormPage), findsOneWidget);
    expect(find.text('Add Worker'), findsWidgets);
  });

  testWidgets('no-match state clears back to the full list', (tester) async {
    final (repository, _) = await seeded();
    await pumpPage(tester, repository);

    await tester.enterText(search(), 'zzz');
    await tester.pump();
    expect(find.text("No workers match 'zzz'"), findsOneWidget);
    await tester.tap(find.text('Clear filters'));
    await tester.pump();
    expect(find.text('Ramesh'), findsOneWidget);
    expect(find.text('Suresh'), findsOneWidget);
    expect(find.text('Mahesh'), findsOneWidget);
  });

  testWidgets('empty state preserves writable and read-only permissions', (
    tester,
  ) async {
    final writable = await buildTestRepository(canWrite: true);
    await pumpPage(tester, writable);
    expect(find.text('No workers yet'), findsOneWidget);
    expect(find.text('Add Worker'), findsOneWidget);

    final readOnly = await buildTestRepository(canWrite: false);
    await pumpPage(tester, readOnly, role: AppRole.user);
    expect(find.text('No workers yet'), findsOneWidget);
    expect(find.text('Add Worker'), findsNothing);
    expect(find.byKey(const ValueKey('labour-add')), findsNothing);
  });
}
