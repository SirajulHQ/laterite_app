import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/utils/quarry_time.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/labour/model/labour.dart';
import 'package:quarry_manager/features/labour/view/labour_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

/// Labour now follows the reference search-only master-list contract. Its
/// feature suite covers payroll summaries; this file keeps the shared master
/// list expectations around local search, clear, refresh and empty state.
void main() {
  testWidgets('Labour search is local, clearable and pull-refreshable', (
    tester,
  ) async {
    final (repository, source) = await buildFlakyRepository();
    for (final worker in [
      Labour(
        id: 'l1',
        name: 'Ramesh',
        role: 'Crusher Operator',
        wageRate: 950,
        wageEffectiveFrom: QuarryTime.today(),
        createdAt: DateTime.now(),
      ),
      Labour(
        id: 'l2',
        name: 'Suresh',
        role: 'Driver',
        wageRate: 950,
        wageEffectiveFrom: QuarryTime.today(),
        createdAt: DateTime.now(),
      ),
    ]) {
      await repository.saveLabour(worker);
    }
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repository,
        role: AppRole.superuser,
        child: const LabourPage(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('labour-search')),
      'driver',
    );
    await tester.pump();
    expect(find.text('Suresh'), findsOneWidget);
    expect(find.text('Ramesh'), findsNothing);
    expect(find.byType(FilterChip), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('labour-search')), 'zzz');
    await tester.pump();
    expect(find.text("No workers match 'zzz'"), findsOneWidget);
    await tester.tap(find.text('Clear filters'));
    await tester.pump();
    expect(find.text('Ramesh'), findsOneWidget);
    expect(find.text('Suresh'), findsOneWidget);

    source.failMasterReads = true;
    await tester.drag(find.byType(ListView).first, const Offset(0, 350));
    await tester.pumpAndSettle();
    expect(find.text('simulated reload outage'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('Labour empty state uses the new worker terminology', (
    tester,
  ) async {
    final repository = await buildTestRepository(canWrite: true);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repository,
        role: AppRole.superuser,
        child: const LabourPage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No workers yet'), findsOneWidget);
    expect(find.text('Add Worker'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });
}
