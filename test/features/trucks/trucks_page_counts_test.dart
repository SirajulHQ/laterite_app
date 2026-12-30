import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/trucks/view/trucks_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// The Trucks list takes each truck's trip count from the server's per-truck
/// stats for the current IST month (`truck_stats_range`, 0048), not from
/// filtering the repository's loads.
///
/// "Now" is 15 April 2026; the seeded loads are on 1 April.
void main() {
  DateTime clock() => DateTime(2026, 4, 15, 12);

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
        child: TrucksPage(clock: clock),
      ),
    );
  }

  Future<void> pull(WidgetTester tester) async {
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pumpAndSettle();
  }

  Finder card(String number) =>
      find.ancestor(of: find.text(number), matching: find.byType(InkWell));

  group('counts', () {
    testWidgets('come from the month stats; a truck with no row shows 0', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();

      expect(find.text('3 trips'), findsOneWidget);
      expect(find.text('0 trips'), findsOneWidget);
      expect(ds.truckRangeCalls, 1, reason: 'one read for the whole screen');
      expect(ds.truckStatsCalls, 0, reason: 'the all-time view is not read');

      expect(
        find.descendant(
          of: card('KL-01-AA-1111'),
          matching: find.text('3 trips'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card('KL-02-BB-2222'),
          matching: find.text('0 trips'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('only count this IST month', (tester) async {
      final (repo, _) = await seeded();
      // March and May loads for t2 are outside April.
      await seedTruckLoads(
        repo,
        truckId: 't2',
        count: 2,
        start: DateTime(2026, 3, 31, 12),
      );
      await seedTruckLoads(
        repo,
        truckId: 't2',
        count: 1,
        start: DateTime(2026, 5, 1, 9),
      );
      // "This month" runs to today (15 April): a load on the 14th counts.
      await seedTruckLoads(
        repo,
        truckId: 't2',
        count: 1,
        start: DateTime(2026, 4, 14, 9),
      );

      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: card('KL-02-BB-2222'),
          matching: find.text('1 trip'),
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
            4,
            10,
          ).add(Duration(hours: i)).toIso8601String(),
        });
      }

      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();

      expect(find.text('2 trips'), findsOneWidget);
      expect(find.text('3 trips'), findsOneWidget);
    });

    testWidgets('show a placeholder until the stats arrive', (tester) async {
      final (repo, ds) = await seeded();
      ds.statsGate = Completer<void>();
      await pumpTrucks(tester, repo);
      await tester.pump();

      expect(find.text('… trips'), findsNWidgets(2));
      expect(find.text('0 trips'), findsNothing, reason: 'no premature zero');
      expect(find.text('— trips'), findsNothing);
      // The trucks themselves are listed straight away.
      expect(find.text('KL-01-AA-1111'), findsOneWidget);

      ds.statsGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('… trips'), findsNothing);
      expect(find.text('3 trips'), findsOneWidget);
    });

    testWidgets('show a dash, never a 0, when the stats cannot be read', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      ds.failStatsReads = true;
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();

      expect(find.text('— trips'), findsNWidgets(2));
      expect(find.text('0 trips'), findsNothing);
      expect(find.text('3 trips'), findsNothing);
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
      expect(find.text('— trips'), findsNWidgets(2));

      ds.failStatsReads = false;
      await pull(tester);

      expect(find.text('— trips'), findsNothing);
      expect(find.text('3 trips'), findsOneWidget);
      expect(find.text('0 trips'), findsOneWidget);
    });
  });

  group('reloading', () {
    testWidgets('a load saved elsewhere updates the count after the window', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();
      expect(find.text('3 trips'), findsOneWidget);
      final reads = ds.truckRangeCalls;

      await seedTruckLoads(repo, truckId: 't2', count: 4, base: 5000);

      // Inside the window nothing has been re-read yet...
      await tester.pump(const Duration(milliseconds: 500));
      expect(ds.truckRangeCalls, reads);
      // ...after it, one read, and the new counts.
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(ds.truckRangeCalls, reads + 1);
      expect(find.text('4 trips'), findsOneWidget);
      expect(find.text('3 trips'), findsOneWidget);
    });

    testWidgets('a burst of notifications causes ONE read', (tester) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();
      final reads = ds.truckRangeCalls;

      for (var i = 0; i < 5; i++) {
        await repo.refresh();
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect(ds.truckRangeCalls, reads, reason: 'still inside the window');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(ds.truckRangeCalls, reads + 1);

      await tester.pump(const Duration(seconds: 5));
      expect(ds.truckRangeCalls, reads + 1, reason: 'nothing more pending');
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

        expect(find.text('3 trips'), findsOneWidget, reason: 'counts kept');
        expect(find.text('— trips'), findsNothing);
        expect(find.text('simulated stats outage'), findsNothing);
      },
    );

    testWidgets('leaving the page cancels a pending reload', (tester) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();
      final reads = ds.truckRangeCalls;

      await repo.refresh(); // opens the window
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));

      expect(ds.truckRangeCalls, reads);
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
      expect(find.text('3 trips'), findsOneWidget, reason: 'counts kept');
      expect(find.text('KL-01-AA-1111'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4)); // let the toast leave
    });

    testWidgets('a failed reload of the repository is the one toast', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();
      final reads = ds.truckRangeCalls;

      ds.failMasterReads = true;
      ds.failStatsReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.text('simulated stats outage'), findsNothing);
      expect(ds.truckRangeCalls, reads, reason: 'stats not read after that');
      expect(find.text('3 trips'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a successful pull re-reads the counts exactly once', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tester.pumpAndSettle();
      final reads = ds.truckRangeCalls;

      await pull(tester);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(
        ds.truckRangeCalls,
        reads + 1,
        reason: 'the repository notification does not add a second read',
      );
      expect(find.text('3 trips'), findsOneWidget);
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
          child: TrucksPage(clock: clock),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('3 trips'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);

      ds.failStatsReads = true;
      await pull(tester);
      expect(find.text('simulated stats outage'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
