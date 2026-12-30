import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/trucks/model/truck.dart';
import 'package:quarry_manager/features/trucks/view/truck_form_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

class _Host extends StatelessWidget {
  const _Host();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Builder(
        builder: (context) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const TruckFormPage()));
          });
          return const Text('Home');
        },
      ),
    );
  }
}

/// The Add / Edit Truck form redesigned to the reference, and the read-only
/// guard it always had.
void main() {
  testWidgets('a read-only session pops the form immediately with a toast', (
    tester,
  ) async {
    final repo = await buildTestRepository(canWrite: false);

    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.user,
        child: const _Host(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Add Truck'), findsNothing);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Read-only access'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a superuser session keeps the form open', (tester) async {
    final repo = await buildTestRepository(canWrite: true);

    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.superuser,
        child: const _Host(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Add Truck'), findsOneWidget);
    expect(find.text('Read-only access'), findsNothing);
  });

  // ── The redesigned form ──────────────────────────────────────────────────

  final existing = Truck(
    id: 't1',
    number: 'KL-10-BK-4821',
    ownerName: 'Quarry Fleet',
    driverName: 'Ashraf K.',
    driverPhone: '9847155210',
    truckType: '10-Wheeler Tipper',
    capacity: 28.5,
    createdAt: DateTime(2026, 1, 1),
  );

  /// Pumps a page with an "open" button that pushes the form, and records
  /// what the form popped with.
  Future<List<Object?>> pumpForm(
    WidgetTester tester,
    QuarryRepository repo, {
    Truck? truck,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final results = <Object?>[];
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.superuser,
        child: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  results.add(
                    await Navigator.push<Object?>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => TruckFormPage(truck: truck),
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return results;
  }

  Finder field(String name) => find.byKey(ValueKey('truck-form-$name'));

  Future<void> submit(WidgetTester tester) async {
    await tester.tap(field('submit'));
    await tester.pumpAndSettle();
  }

  group('add', () {
    testWidgets('the reference layout with the defaults 10-Wheeler and 28', (
      tester,
    ) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpForm(tester, repo);

      expect(find.text('Add Truck'), findsOneWidget);
      expect(field('save-action'), findsOneWidget);
      for (final label in [
        'Plate number',
        'Truck type',
        'Capacity (tons)',
        'Owner name',
        'Driver name',
        'Driver phone',
        'Save Truck',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      for (final hint in [
        'e.g. KL-10-BK-4821',
        'e.g. Quarry Fleet / Nilambur Trans',
        'e.g. Ashraf K.',
        '+91 98470 00000',
      ]) {
        expect(find.text(hint), findsOneWidget, reason: hint);
      }
      expect(find.text('10-Wheeler'), findsOneWidget);
      expect(find.text('28'), findsOneWidget);
      // Add has no status switch and no delete.
      expect(field('service'), findsNothing);
      expect(field('delete'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('saving stores every field, Active by default, and closes', (
      tester,
    ) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpForm(tester, repo);

      await tester.enterText(field('plate'), '  kl-71-b-1940 ');
      await tester.enterText(field('owner'), 'Nilambur Trans');
      await tester.enterText(field('driver'), 'Basheer V.');
      await tester.enterText(field('phone'), '+91 98470 12345');
      await submit(tester);

      expect(find.byType(TruckFormPage), findsNothing);
      final saved = repo.trucks.single;
      expect(saved.number, 'KL-71-B-1940');
      expect(saved.truckType, '10-Wheeler');
      expect(saved.capacity, 28);
      expect(saved.ownerName, 'Nilambur Trans');
      expect(saved.driverName, 'Basheer V.');
      expect(saved.driverPhone, '9847012345');
      expect(saved.status, TruckStatus.active);
    });

    testWidgets('the header Save submits the same way', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpForm(tester, repo);

      await tester.enterText(field('plate'), 'KL-55-M-6034');
      await tester.tap(field('save-action'));
      await tester.pumpAndSettle();

      expect(find.byType(TruckFormPage), findsNothing);
      expect(repo.trucks.single.number, 'KL-55-M-6034');
    });

    testWidgets('choosing another type is saved', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpForm(tester, repo);

      await tester.enterText(field('plate'), 'KL-55-M-6034');
      await tester.tap(field('type'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tipper').last);
      await tester.pumpAndSettle();
      await submit(tester);

      expect(repo.trucks.single.truckType, 'Tipper');
    });
  });

  group('validation', () {
    testWidgets('a plate is required and must look like a plate', (
      tester,
    ) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpForm(tester, repo);

      await submit(tester);
      expect(find.text('Enter the plate number'), findsOneWidget);

      await tester.enterText(field('plate'), 'TRUCK 1');
      await submit(tester);
      expect(find.text('Use a format like KL-10-BK-4821'), findsOneWidget);
      expect(repo.trucks, isEmpty);
    });

    testWidgets('a duplicate plate is refused, ignoring dashes and spaces', (
      tester,
    ) async {
      final (repo, _) = await buildFlakyRepository();
      await repo.saveTruck(existing);
      await pumpForm(tester, repo);

      await tester.enterText(field('plate'), 'kl 10 bk 4821');
      await submit(tester);

      expect(find.text('This plate number is already saved'), findsOneWidget);
      expect(repo.trucks, hasLength(1));
    });

    testWidgets('capacity must be a number above 0', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpForm(tester, repo);
      await tester.enterText(field('plate'), 'KL-10-BK-4821');

      await tester.enterText(field('capacity'), '0');
      await submit(tester);
      expect(find.text('Enter a capacity above 0'), findsOneWidget);

      await tester.enterText(field('capacity'), '');
      await submit(tester);
      expect(find.text('Enter the capacity'), findsOneWidget);
      expect(repo.trucks, isEmpty);
    });

    testWidgets('an optional phone must be a 10-digit mobile', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpForm(tester, repo);
      await tester.enterText(field('plate'), 'KL-10-BK-4821');

      await tester.enterText(field('phone'), '12345');
      await submit(tester);
      expect(find.text('Enter a 10-digit mobile number'), findsOneWidget);

      await tester.enterText(field('phone'), '');
      await submit(tester);
      expect(repo.trucks.single.driverPhone, '');
    });
  });

  group('edit', () {
    testWidgets('is filled from the truck, keeps paise of capacity and the '
        'saved type', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await repo.saveTruck(existing);
      await pumpForm(tester, repo, truck: existing);

      expect(find.text('Edit Truck'), findsOneWidget);
      expect(find.text('KL-10-BK-4821'), findsOneWidget);
      expect(find.text('10-Wheeler Tipper'), findsOneWidget);
      expect(find.text('28.5'), findsOneWidget);
      expect(find.text('Quarry Fleet'), findsOneWidget);
      expect(find.text('9847155210'), findsOneWidget);
      expect(field('service'), findsOneWidget);
      expect(field('delete'), findsOneWidget);
    });

    testWidgets('an old free-text type is kept and saved unchanged', (
      tester,
    ) async {
      final (repo, _) = await buildFlakyRepository();
      final legacy = existing.copyWith(truckType: 'Lorry (old)');
      await repo.saveTruck(legacy);
      await pumpForm(tester, repo, truck: legacy);

      expect(find.text('Lorry (old)'), findsOneWidget);
      await submit(tester);
      expect(repo.trucks.single.truckType, 'Lorry (old)');
    });

    testWidgets('an unchanged old plate is not re-checked', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      final legacy = existing.copyWith(number: 'OLD TRUCK 7');
      await repo.saveTruck(legacy);
      await pumpForm(tester, repo, truck: legacy);

      await tester.enterText(field('driver'), 'Latheef P.');
      await submit(tester);

      expect(find.byType(TruckFormPage), findsNothing);
      expect(repo.trucks.single.driverName, 'Latheef P.');
    });

    testWidgets('a truck saved without a capacity can still be edited, and '
        'keeps 0', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      final legacy = Truck(
        id: 't1',
        number: 'KL-10-BK-4821',
        createdAt: DateTime(2026, 1, 1),
      );
      await repo.saveTruck(legacy);
      await pumpForm(tester, repo, truck: legacy);

      expect(
        tester.widget<TextFormField>(field('capacity')).controller!.text,
        '',
      );
      await tester.enterText(field('driver'), 'Latheef P.');
      await submit(tester);

      expect(find.byType(TruckFormPage), findsNothing);
      expect(repo.trucks.single.capacity, 0);
      expect(repo.trucks.single.driverName, 'Latheef P.');
    });

    testWidgets('In service sets the Service status', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await repo.saveTruck(existing);
      await pumpForm(tester, repo, truck: existing);

      await tester.ensureVisible(field('service'));
      await tester.tap(field('service'));
      await tester.pumpAndSettle();
      await submit(tester);

      expect(repo.trucks.single.status, TruckStatus.service);
      expect(repo.trucks.single.id, 't1');
    });
  });

  group('delete truck', () {
    Future<(QuarryRepository, FlakyReadDataSource)> withLoads(int n) async {
      final (repo, ds) = await buildFlakyRepository();
      await seedMasters(repo);
      await repo.saveTruck(existing);
      if (n > 0) await seedTruckLoads(repo, truckId: 't1', count: n);
      return (repo, ds);
    }

    Future<void> tapDelete(WidgetTester tester) async {
      await tester.ensureVisible(field('delete'));
      await tester.tap(field('delete'));
      await tester.pumpAndSettle();
    }

    testWidgets('confirms with the all-time load count, then deletes and '
        'pops with the deleted result', (tester) async {
      final (repo, _) = await withLoads(3);
      final results = await pumpForm(tester, repo, truck: existing);

      await tapDelete(tester);
      expect(find.text('Delete truck?'), findsOneWidget);
      expect(
        find.textContaining('Its 3 load(s) will show no truck until restored.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Delete Truck'));
      await tester.pumpAndSettle();

      expect(find.byType(TruckFormPage), findsNothing);
      expect(results, [TruckFormPage.deletedResult]);
      expect(repo.truckById('t1'), isNull);
    });

    testWidgets('a truck with no loads gets the short sentence', (
      tester,
    ) async {
      final (repo, _) = await withLoads(0);
      await pumpForm(tester, repo, truck: existing);

      await tapDelete(tester);

      expect(
        find.text(
          'Delete "KL-10-BK-4821"? You can restore it from Recently deleted '
          'for 30 days.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('load(s)'), findsNothing);
    });

    testWidgets('drops the count when the stats fail, never claiming 0', (
      tester,
    ) async {
      final (repo, ds) = await withLoads(3);
      ds.failStatsReads = true;
      await pumpForm(tester, repo, truck: existing);

      await tapDelete(tester);

      expect(
        find.textContaining('Its loads will show no truck until restored.'),
        findsOneWidget,
      );
      expect(find.textContaining('Its 0'), findsNothing);
    });

    testWidgets('a second tap while the count loads opens no second dialog, '
        'and the delete still closes the form', (tester) async {
      final (repo, ds) = await withLoads(2);
      final results = await pumpForm(tester, repo, truck: existing);
      ds.statsGate = Completer<void>();

      await tester.ensureVisible(field('delete'));
      await tester.tap(field('delete'));
      await tester.pump();
      expect(
        tester.widget<OutlinedButton>(field('delete')).onPressed,
        isNull,
        reason: 'disabled while the count loads',
      );
      await tester.tap(field('delete'), warnIfMissed: false);
      ds.statsGate!.complete();
      await tester.pumpAndSettle();

      expect(find.text('Delete truck?'), findsOneWidget);
      await tester.tap(find.text('Delete Truck'));
      await tester.pumpAndSettle();

      expect(find.byType(TruckFormPage), findsNothing);
      expect(find.text('Delete truck?'), findsNothing);
      expect(results, [TruckFormPage.deletedResult]);
    });

    testWidgets('Cancel keeps the truck', (tester) async {
      final (repo, _) = await withLoads(1);
      await pumpForm(tester, repo, truck: existing);

      await tapDelete(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.byType(TruckFormPage), findsOneWidget);
      expect(repo.truckById('t1'), isNotNull);
    });
  });

  testWidgets('a failed save shows the error, keeps the form and its input', (
    tester,
  ) async {
    final (repo, ds) = await buildFlakyRepository();
    ds.failTruckWrites = true;
    await pumpForm(tester, repo);

    await tester.enterText(field('plate'), 'KL-10-BK-4821');
    await submit(tester);

    expect(find.text('simulated truck save failure'), findsOneWidget);
    expect(find.byType(TruckFormPage), findsOneWidget);
    expect(find.text('KL-10-BK-4821'), findsOneWidget);
    expect(repo.trucks, isEmpty, reason: 'the repository rolled back');
    expect(
      tester.widget<ElevatedButton>(field('submit')).onPressed,
      isNotNull,
      reason: 'the button is usable again',
    );
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('Save shows a spinner and disables both buttons while it runs', (
    tester,
  ) async {
    final (repo, ds) = await buildFlakyRepository();
    final gate = Completer<void>();
    ds.writeGate = gate;
    await pumpForm(tester, repo);

    await tester.enterText(field('plate'), 'KL-10-BK-4821');
    await tester.tap(field('submit'));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tester.widget<ElevatedButton>(field('submit')).onPressed, isNull);
    expect(tester.widget<TextButton>(field('save-action')).onPressed, isNull);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(TruckFormPage), findsNothing);
  });
}
