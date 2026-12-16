import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/widgets/app_widgets.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/loading/controller/quarry_repository.dart';
import 'package:laterite_app/features/trucks/model/truck.dart';
import 'package:laterite_app/features/trucks/view/trucks_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// The Trucks screen: search, the All / With loads / No loads chips, load
/// counts that may not have arrived, and how the filter behaves around
/// refreshes and writes.
///
/// Fixture, in number order:
///   KL-01-AA-1111  Ravi, 9847012345, Sunil Transports   3 loads
///   KL-02-BB-2222  (no driver)                          no loads
///   kl-03-cc-3333  Anil                                 1 load
///   KL-04-DD-4444  Mohan, 9000011111                    no loads
void main() {
  const all = [
    'KL-01-AA-1111',
    'KL-02-BB-2222',
    'kl-03-cc-3333',
    'KL-04-DD-4444',
  ];
  const withLoads = ['KL-01-AA-1111', 'kl-03-cc-3333'];
  const noLoads = ['KL-02-BB-2222', 'KL-04-DD-4444'];

  Future<(QuarryRepository, FlakyReadDataSource)> seeded() async {
    final built = await buildFlakyRepository();
    final repo = built.$1;
    await seedMasters(repo);
    await repo.saveTruck(
      Truck(
        id: 't1',
        number: 'KL-01-AA-1111',
        driverName: 'Ravi',
        driverPhone: '9847012345',
        ownerName: 'Sunil Transports',
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    await repo.saveTruck(
      Truck(
        id: 't3',
        number: 'kl-03-cc-3333',
        driverName: 'Anil',
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    await repo.saveTruck(
      Truck(
        id: 't4',
        number: 'KL-04-DD-4444',
        driverName: 'Mohan',
        driverPhone: '9000011111',
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    await seedTruckLoads(repo, truckId: 't1', count: 3);
    await seedTruckLoads(repo, truckId: 't3', count: 1);
    return built;
  }

  Future<void> bigScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> pumpTrucks(
    WidgetTester tester,
    QuarryRepository repo, {
    AppRole role = AppRole.superuser,
    bool settle = true,
  }) async {
    await bigScreen(tester);
    await tester.pumpWidget(
      wrapWithScopes(repository: repo, role: role, child: const TrucksPage()),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  Future<void> pull(WidgetTester tester) async {
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pumpAndSettle();
  }

  Future<void> flushToast(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 4));

  Finder chip(String label) => find.widgetWithText(FilterChip, label);

  bool chipEnabled(WidgetTester tester, String label) =>
      tester.widget<FilterChip>(chip(label)).onSelected != null;

  bool chipSelected(WidgetTester tester, String label) =>
      tester.widget<FilterChip>(chip(label)).selected;

  Future<void> tapChip(WidgetTester tester, String label) async {
    await tester.tap(chip(label));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pumpAndSettle();
  }

  String searchText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  /// The truck numbers on screen, top to bottom.
  List<String> shown(WidgetTester tester) {
    final found = [
      for (final n in [...all, 'KL-05-EE-5555'])
        if (find.text(n).evaluate().isNotEmpty) n,
    ];
    found.sort(
      (a, b) => tester
          .getTopLeft(find.text(a))
          .dy
          .compareTo(tester.getTopLeft(find.text(b)).dy),
    );
    return found;
  }

  Finder tileOf(String number) =>
      find.ancestor(of: find.text(number), matching: find.byType(InkWell));

  Finder inTile(String number, String text) =>
      find.descendant(of: tileOf(number), matching: find.text(text));

  group('the chips', () {
    testWidgets('All lists every truck by number, ignoring case', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      expect(shown(tester), all);
      expect(chipSelected(tester, 'All'), isTrue);
      expect(inTile('KL-01-AA-1111', '3 loads'), findsOneWidget);
      expect(inTile('KL-02-BB-2222', '0 loads'), findsOneWidget);
    });

    testWidgets('With loads shows only trucks that have carried a load', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      await tapChip(tester, 'With loads');

      expect(shown(tester), withLoads);
      expect(chipSelected(tester, 'With loads'), isTrue);
      expect(find.text('Showing 2 of 4'), findsOneWidget);
    });

    testWidgets('No loads shows trucks with a zero count', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      await tapChip(tester, 'No loads');

      expect(shown(tester), noLoads);
      expect(chipSelected(tester, 'No loads'), isTrue);
      expect(find.text('Showing 2 of 4'), findsOneWidget);
    });

    testWidgets('the search narrows the chip\'s list', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      await tapChip(tester, 'No loads');
      await type(tester, 'mohan');
      expect(shown(tester), ['KL-04-DD-4444']);

      await type(tester, 'ravi');
      expect(find.byType(NoMatchesState), findsOneWidget);
      expect(find.text("No trucks without loads match 'ravi'"), findsOneWidget);

      await tapChip(tester, 'With loads');
      expect(shown(tester), ['KL-01-AA-1111']);
    });

    testWidgets('a plate typed without dashes or in another case finds it', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      await type(tester, 'kl01aa1111');
      expect(shown(tester), ['KL-01-AA-1111']);

      await type(tester, 'KL 03 CC');
      expect(shown(tester), ['kl-03-cc-3333']);
    });

    testWidgets('driver, owner and phone are searched', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      await type(tester, 'anil');
      expect(shown(tester), ['kl-03-cc-3333']);

      await type(tester, 'sunil trans');
      expect(shown(tester), ['KL-01-AA-1111']);

      await type(tester, '98470 12345');
      expect(shown(tester), ['KL-01-AA-1111']);

      await type(tester, '+91 90000-11111');
      expect(shown(tester), ['KL-04-DD-4444']);
    });

    testWidgets('a query of only punctuation matches nothing', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      await type(tester, '-');

      expect(find.byType(NoMatchesState), findsOneWidget);
      expect(find.text("No trucks match '-'"), findsOneWidget);
      expect(shown(tester), isEmpty);
    });

    testWidgets('the count line and Clear appear only while something is '
        'active', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);
      expect(find.textContaining('Showing'), findsNothing);

      await tapChip(tester, 'With loads');
      expect(find.text('Showing 2 of 4'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('list-filter-clear')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Showing'), findsNothing);
      expect(shown(tester), all);
      expect(chipSelected(tester, 'All'), isTrue);
    });
  });

  group('stats that have not arrived', () {
    testWidgets('while loading, the load chips are disabled and tiles say '
        '"… loads"', (tester) async {
      final (repo, ds) = await seeded();
      ds.statsGate = Completer<void>();
      await pumpTrucks(tester, repo, settle: false);

      expect(chipEnabled(tester, 'All'), isTrue);
      expect(chipEnabled(tester, 'With loads'), isFalse);
      expect(chipEnabled(tester, 'No loads'), isFalse);
      expect(find.text('… loads'), findsNWidgets(4));
      expect(shown(tester), all, reason: 'the list is already there');

      await tester.tap(chip('No loads'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Stats loading'), findsOneWidget);
      expect(shown(tester), all, reason: 'a disabled chip does nothing');

      // Search works without stats.
      await tester.enterText(find.byType(TextField), 'mohan');
      await tester.pump();
      expect(shown(tester), ['KL-04-DD-4444']);
      await tester.enterText(find.byType(TextField), '');
      await tester.pump();

      ds.statsGate!.complete();
      await tester.pumpAndSettle();

      expect(chipEnabled(tester, 'With loads'), isTrue);
      expect(chipEnabled(tester, 'No loads'), isTrue);
      expect(find.text('… loads'), findsNothing);
      expect(inTile('KL-01-AA-1111', '3 loads'), findsOneWidget);
    });

    testWidgets('when they cannot be read, the chips stay disabled and tiles '
        'say "— loads"', (tester) async {
      final (repo, ds) = await seeded();
      ds.failStatsReads = true;
      await pumpTrucks(tester, repo);

      expect(chipEnabled(tester, 'With loads'), isFalse);
      expect(chipEnabled(tester, 'No loads'), isFalse);
      expect(find.text('— loads'), findsNWidgets(4));
      expect(find.text('… loads'), findsNothing);
      expect(shown(tester), all);
      expect(
        find.text('simulated stats outage'),
        findsNothing,
        reason: 'the first read says nothing, as before',
      );

      await tester.tap(chip('With loads'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Stats unavailable'), findsOneWidget);
      expect(find.text('Stats loading'), findsNothing);
    });

    testWidgets('a pull recovers from the dash', (tester) async {
      final (repo, ds) = await seeded();
      ds.failStatsReads = true;
      await pumpTrucks(tester, repo);
      expect(find.text('— loads'), findsNWidgets(4));

      await pull(tester);
      expect(find.text('simulated stats outage'), findsOneWidget);
      expect(find.text('— loads'), findsNWidgets(4), reason: 'still failing');
      await flushToast(tester);

      ds.failStatsReads = false;
      await pull(tester);

      expect(find.text('— loads'), findsNothing);
      expect(chipEnabled(tester, 'With loads'), isTrue);
      expect(inTile('KL-01-AA-1111', '3 loads'), findsOneWidget);
    });

    testWidgets('a failed background reload keeps the counts and the '
        'chips', (tester) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tapChip(tester, 'With loads');

      ds.failStatsReads = true;
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(chipEnabled(tester, 'With loads'), isTrue);
      expect(chipSelected(tester, 'With loads'), isTrue);
      expect(shown(tester), withLoads);
      expect(find.text('— loads'), findsNothing);
    });
  });

  group('empty states', () {
    testWidgets('no trucks at all is unchanged: the Add button, no search or '
        'chips', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpTrucks(tester, repo);

      expect(find.text('No trucks yet'), findsOneWidget);
      expect(find.text('Add Truck'), findsOneWidget);
      expect(find.byType(NoMatchesState), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(FilterChip), findsNothing);
    });

    testWidgets('a read-only session sees no Add button when there are no '
        'trucks', (tester) async {
      final repo = await buildTestRepository(canWrite: false);
      await pumpTrucks(tester, repo, role: AppRole.user);

      expect(find.text('No trucks yet'), findsOneWidget);
      expect(find.text('Add Truck'), findsNothing);
    });

    testWidgets('a search that matches nobody says so, with Clear filters and '
        'no Add button', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      await type(tester, 'zzz');

      expect(find.byType(NoMatchesState), findsOneWidget);
      expect(find.text('No matches'), findsOneWidget);
      expect(find.text("No trucks match 'zzz'"), findsOneWidget);
      expect(find.text('Clear filters'), findsOneWidget);
      expect(find.text('Add Truck'), findsNothing);
      expect(find.text('No trucks yet'), findsNothing);
    });

    testWidgets('Clear filters brings every truck back and empties the '
        'search', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);
      await tapChip(tester, 'With loads');
      await type(tester, 'zzz');
      expect(find.text("No trucks with loads match 'zzz'"), findsOneWidget);

      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();

      expect(searchText(tester), '');
      expect(chipSelected(tester, 'All'), isTrue);
      expect(shown(tester), all);
      expect(find.byType(NoMatchesState), findsNothing);
    });

    testWidgets('With loads when no truck has any says so', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await seedMasters(repo);
      await pumpTrucks(tester, repo);

      await tapChip(tester, 'With loads');

      expect(find.text('No trucks have any loads yet'), findsOneWidget);
      expect(find.text('Clear filters'), findsOneWidget);
      expect(find.text('Add Truck'), findsNothing);
    });

    testWidgets('a filtered-empty list can still be pulled', (tester) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await type(tester, 'zzz');
      expect(find.byType(NoMatchesState), findsOneWidget);

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.byType(NoMatchesState), findsOneWidget);
      await flushToast(tester);
    });
  });

  group('the filter is the page\'s, and survives', () {
    testWidgets('a pull-to-refresh', (tester) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tapChip(tester, 'No loads');
      await type(tester, 'kl');
      await type(tester, 'dd');
      final reads = ds.truckStatsCalls;

      await pull(tester);

      expect(
        ds.truckStatsCalls,
        greaterThan(reads),
        reason: 'the pull re-read',
      );
      expect(chipSelected(tester, 'No loads'), isTrue);
      expect(searchText(tester), 'dd');
      expect(shown(tester), ['KL-04-DD-4444']);
    });

    testWidgets('a failed pull', (tester) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await tapChip(tester, 'No loads');

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(chipSelected(tester, 'No loads'), isTrue);
      expect(shown(tester), noLoads);
      await flushToast(tester);
    });

    testWidgets('a repository write: a new truck joins No loads, a load '
        'moves one out', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);
      await tapChip(tester, 'No loads');

      // A truck added now has no stats row yet, which counts as no loads.
      await repo.saveTruck(
        Truck(
          id: 't5',
          number: 'KL-05-EE-5555',
          createdAt: DateTime(2026, 1, 2),
        ),
      );
      await tester.pump();
      expect(shown(tester), [...noLoads, 'KL-05-EE-5555']);
      expect(chipSelected(tester, 'No loads'), isTrue);

      // The server's answer arrives after the window and agrees.
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pumpAndSettle();
      expect(shown(tester), [...noLoads, 'KL-05-EE-5555']);

      // A load for the second truck: after the reload it is out of No loads.
      await seedTruckLoads(repo, truckId: 't2', count: 1);
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pumpAndSettle();

      expect(shown(tester), ['KL-04-DD-4444', 'KL-05-EE-5555']);
      expect(chipSelected(tester, 'No loads'), isTrue);
    });

    testWidgets('a write keeps the search too', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);
      await type(tester, 'kl-0');
      await tapChip(tester, 'With loads');

      await seedTruckLoads(repo, truckId: 't4', count: 2);
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pumpAndSettle();

      expect(searchText(tester), 'kl-0');
      expect(shown(tester), [
        'KL-01-AA-1111',
        'kl-03-cc-3333',
        'KL-04-DD-4444',
      ]);
    });
  });

  group('requests', () {
    testWidgets('typing and choosing chips cause no stats read', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      final reads = ds.truckStatsCalls;

      await type(tester, 'ravi');
      await tapChip(tester, 'With loads');
      await tapChip(tester, 'No loads');
      await type(tester, '');
      await tapChip(tester, 'All');
      await tester.pump(const Duration(seconds: 3));

      expect(ds.truckStatsCalls, reads);
    });

    testWidgets('a burst of notifications causes ONE stats read', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      final reads = ds.truckStatsCalls;

      for (var i = 0; i < 5; i++) {
        await repo.refresh();
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect(ds.truckStatsCalls, reads, reason: 'still inside the window');

      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(ds.truckStatsCalls, reads + 1);
    });
  });
}
