import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/trucks/view/trucks_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// The Trucks list takes each truck's load count from the server's per-truck
/// stats (`v_truck_stats`), not from filtering the repository's loads.
void main() {
  Future<(QuarryRepository, FlakyReadDataSource)> seeded() async {
    final (repo, ds) = await buildFlakyRepository();
    await seedMasters(repo);
    await seedTruckLoads(repo, truckId: 't1', count: 3);
    // t2 has no loads at all.
    return (repo, ds);
  }

  Future<void> pumpTrucks(WidgetTester tester, QuarryRepository repo) async {
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.superuser,
        child: const TrucksPage(),
      ),
    );
  }

  Future<void> pull(WidgetTester tester) async {
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pumpAndSettle();
  }

  group('counts', () {
    testWidgets('come from the stats; a truck with no row shows 0', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();

      expect(find.text('3 loads'), findsOneWidget);
      expect(find.text('0 loads'), findsOneWidget);
      expect(ds.truckStatsCalls, 1, reason: 'one read for the whole screen');

      // Each count is on ITS truck's tile.
      Finder tile(String number) =>
          find.ancestor(of: find.text(number), matching: find.byType(InkWell));
      expect(
        find.descendant(
          of: tile('KL-01-AA-1111'),
          matching: find.text('3 loads'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: tile('KL-02-BB-2222'),
          matching: find.text('0 loads'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('are the data source\'s, not the in-memory loads\'', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      // Two loads for t2 written straight to the data source.
      for (var i = 0; i < 2; i++) {
        await ds.createLoad({
          'id': 'sneaky-$i',
          'customerId': 'c1',
          'truckId': 't2',
          'productId': 'p1',
          'driverName': '',
          'driverPhone': '',
          'quantity': 1,
          'unit': 'truckLoad',
          'rate': 5,
          'totalAmount': 5,
          'paymentStatus': 'credit',
          'paymentMethod': 'cash',
          'paidAmount': 0,
          'notes': '',
          'loadedAt': DateTime(
            2026,
            5,
            1,
          ).add(Duration(hours: i)).toIso8601String(),
        });
      }
      expect(repo.loadsForTruck('t2'), isEmpty, reason: 'memory is stale');

      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();

      expect(find.text('2 loads'), findsOneWidget);
      expect(find.text('3 loads'), findsOneWidget);
    });

    testWidgets('show a placeholder until the stats arrive', (tester) async {
      final (repo, ds) = await seeded();
      ds.statsGate = Completer<void>();
      await pumpTrucks(tester, repo);
      await tester.pump();

      expect(find.text('… loads'), findsNWidgets(2));
      expect(find.text('0 loads'), findsNothing, reason: 'no premature zero');
      expect(find.text('— loads'), findsNothing);
      // The trucks themselves are listed straight away.
      expect(find.text('KL-01-AA-1111'), findsOneWidget);

      ds.statsGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('… loads'), findsNothing);
      expect(find.text('3 loads'), findsOneWidget);
    });

    testWidgets('show a dash, never a 0, when the stats cannot be read', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      ds.failStatsReads = true;
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();

      expect(find.text('— loads'), findsNWidgets(2));
      expect(find.text('0 loads'), findsNothing);
      expect(find.text('3 loads'), findsNothing);
      expect(find.text('KL-01-AA-1111'), findsOneWidget, reason: 'list intact');
      expect(
        find.text('simulated stats outage'),
        findsNothing,
        reason: 'the first read says nothing; the dash is the signal',
      );
    });

    testWidgets('a pull recovers from the dash', (tester) async {
      final (repo, ds) = await seeded();
      ds.failStatsReads = true;
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();
      expect(find.text('— loads'), findsNWidgets(2));

      ds.failStatsReads = false;
      await pull(tester);

      expect(find.text('— loads'), findsNothing);
      expect(find.text('3 loads'), findsOneWidget);
      expect(find.text('0 loads'), findsOneWidget);
    });
  });

  group('reloading', () {
    testWidgets('a load saved elsewhere updates the count after the window', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();
      expect(find.text('3 loads'), findsOneWidget);
      final reads = ds.truckStatsCalls;

      await seedTruckLoads(repo, truckId: 't2', count: 4, base: 5000);

      // Inside the window nothing has been re-read yet...
      await tester.pump(const Duration(milliseconds: 500));
      expect(ds.truckStatsCalls, reads);
      // ...after it, one read, and the new counts.
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(ds.truckStatsCalls, reads + 1);
      expect(find.text('4 loads'), findsOneWidget);
      expect(find.text('3 loads'), findsOneWidget);
    });

    testWidgets('a burst of notifications causes ONE read', (tester) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();
      final reads = ds.truckStatsCalls;

      for (var i = 0; i < 5; i++) {
        await repo.refresh();
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect(ds.truckStatsCalls, reads, reason: 'still inside the window');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(ds.truckStatsCalls, reads + 1);

      await tester.pump(const Duration(seconds: 5));
      expect(ds.truckStatsCalls, reads + 1, reason: 'nothing more pending');
    });

    testWidgets(
      'a failed background reload keeps the counts and says nothing',
      (tester) async {
        final (repo, ds) = await seeded();
        await pumpTrucks(tester, repo);
        await tester.pumpAndSettle();

        ds.failStatsReads = true;
        await repo.refresh();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        expect(find.text('3 loads'), findsOneWidget, reason: 'counts kept');
        expect(find.text('— loads'), findsNothing);
        expect(find.text('simulated stats outage'), findsNothing);
      },
    );

    testWidgets('leaving the page cancels a pending reload', (tester) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();
      final reads = ds.truckStatsCalls;

      await repo.refresh(); // opens the window
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));

      expect(ds.truckStatsCalls, reads);
      expect(tester.takeException(), isNull);
    });
  });

  group('pull-to-refresh', () {
    testWidgets('a failed stats read toasts ONCE and keeps the counts', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();

      ds.failStatsReads = true;
      await pull(tester);

      expect(find.text('simulated stats outage'), findsOneWidget);
      expect(find.text('3 loads'), findsOneWidget, reason: 'counts kept');
      expect(find.text('KL-01-AA-1111'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4)); // let the toast leave
    });

    testWidgets('a failed reload of the repository is the one toast', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();
      final reads = ds.truckStatsCalls;

      ds.failMasterReads = true;
      ds.failStatsReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.text('simulated stats outage'), findsNothing);
      expect(ds.truckStatsCalls, reads, reason: 'stats not read after that');
      expect(find.text('3 loads'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a successful pull re-reads the counts', (tester) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();
      final reads = ds.truckStatsCalls;

      await pull(tester);

      expect(ds.truckStatsCalls, greaterThan(reads));
      expect(find.text('3 loads'), findsOneWidget);
    });
  });

  group('read-only', () {
    testWidgets('a read-only session sees the same counts and can pull', (
      tester,
    ) async {
      final (_, ds) = await seeded();
      final readOnly = QuarryRepository(ds, canWrite: false);
      await readOnly.init();

      await tester.pumpWidget(
        wrapWithScopes(
          repository: readOnly,
          role: AppRole.user,
          child: const TrucksPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('3 loads'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);

      ds.failStatsReads = true;
      await pull(tester);
      expect(find.text('simulated stats outage'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
