import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/widgets/app_search_field.dart';
import 'package:quarry_manager/core/widgets/app_widgets.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/trucks/model/truck.dart';
import 'package:quarry_manager/features/trucks/view/truck_detail_page.dart';
import 'package:quarry_manager/features/trucks/view/truck_form_page.dart';
import 'package:quarry_manager/features/trucks/view/trucks_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// The Trucks & Fleet list redesigned to the reference: the fleet count in the
/// header, the search pill (no filter chips), the truck cards, and how the
/// search behaves around refreshes and writes.
///
/// Fixture, in number order ("now" is 15 April 2026):
///   KL-01-AA-1111  Ravi, 9847012345, Sunil Transports, 10-Wheeler 28 t  3 trips
///   KL-02-BB-2222  (no driver)                                           0 trips
///   kl-03-cc-3333  Anil, in service                                      1 trip
///   KL-04-DD-4444  Mohan, 9000011111                                     0 trips
void main() {
  const all = [
    'KL-01-AA-1111',
    'KL-02-BB-2222',
    'kl-03-cc-3333',
    'KL-04-DD-4444',
  ];
  DateTime clock() => DateTime(2026, 4, 15, 12);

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
        truckType: '10-Wheeler',
        capacity: 28,
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    await repo.saveTruck(
      Truck(
        id: 't3',
        number: 'kl-03-cc-3333',
        driverName: 'Anil',
        status: TruckStatus.service,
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

  Future<void> pumpTrucks(
    WidgetTester tester,
    QuarryRepository repo, {
    AppRole role = AppRole.superuser,
    Size size = const Size(800, 1600),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: role,
        child: TrucksPage(clock: clock),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pull(WidgetTester tester) async {
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pumpAndSettle();
  }

  Future<void> flushToast(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 4));

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pumpAndSettle();
  }

  String searchText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  String headerCount(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const ValueKey('trucks-count'))).data!;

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

  Finder card(String id) => find.byKey(ValueKey('truck-card-$id'));

  Finder inCard(String id, String text) =>
      find.descendant(of: card(id), matching: find.text(text));

  group('the list', () {
    testWidgets('every truck by number, the reference header, the search '
        'pill and no filter chips', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      expect(find.text('Trucks & Fleet'), findsOneWidget);
      expect(headerCount(tester), '4 vehicles');
      expect(find.byType(AppSearchField), findsOneWidget);
      expect(find.text('Search KL plate, driver, owner...'), findsOneWidget);
      expect(find.byType(FilterChip), findsNothing);
      expect(shown(tester), all);
    });

    testWidgets('a card shows plate, status, people, type and trips', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      expect(inCard('t1', 'Active'), findsOneWidget);
      expect(
        inCard('t1', 'Driver: Ravi · Owner: Sunil Transports'),
        findsOneWidget,
      );
      expect(inCard('t1', '10-Wheeler · 28 tons'), findsOneWidget);
      expect(inCard('t1', '3 trips'), findsOneWidget);
      expect(inCard('t3', 'Service'), findsOneWidget);
      expect(inCard('t3', '1 trip'), findsOneWidget);
      expect(inCard('t2', 'No driver or owner set'), findsOneWidget);
    });

    testWidgets('tapping a card opens the truck detail', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      await tester.tap(find.text('KL-04-DD-4444'));
      await tester.pumpAndSettle();

      final detail = tester.widget<TruckDetailPage>(
        find.byType(TruckDetailPage),
      );
      expect(detail.truckId, 't4');
    });

    testWidgets('the amber add button opens the empty Add Truck form', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();

      final form = tester.widget<TruckFormPage>(find.byType(TruckFormPage));
      expect(form.truck, isNull);
      expect(find.text('Add Truck'), findsOneWidget);
    });

    testWidgets('at the 390×844 baseline nothing overflows', (tester) async {
      final (repo, _) = await seeded();
      await repo.saveTruck(
        Truck(
          id: 't9',
          number: 'KL-99-ZZZ-9999',
          driverName: 'A very long driver name that cannot fit',
          ownerName: 'An even longer owner and company name',
          truckType: '10-Wheeler Tipper',
          capacity: 12345.5,
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      await pumpTrucks(tester, repo, size: const Size(390, 844));

      expect(tester.takeException(), isNull);
    });
  });

  group('search', () {
    testWidgets('ignores dashes, spaces and case in a plate', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      await type(tester, 'kl01aa1111');
      expect(shown(tester), ['KL-01-AA-1111']);

      await type(tester, 'KL 03 CC');
      expect(shown(tester), ['kl-03-cc-3333']);

      await type(tester, 'kl-04 dd');
      expect(shown(tester), ['KL-04-DD-4444']);
    });

    testWidgets('finds driver, owner and phone', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      await type(tester, 'anil');
      expect(shown(tester), ['kl-03-cc-3333']);

      await type(tester, 'SUNIL trans');
      expect(shown(tester), ['KL-01-AA-1111']);

      await type(tester, '98470 12345');
      expect(shown(tester), ['KL-01-AA-1111']);

      await type(tester, '+91 90000-11111');
      expect(shown(tester), ['KL-04-DD-4444']);
    });

    testWidgets('the header still counts the whole fleet', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      await type(tester, 'ravi');

      expect(shown(tester), ['KL-01-AA-1111']);
      expect(headerCount(tester), '4 vehicles');
    });

    testWidgets('a query of only punctuation matches nothing', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      await type(tester, '-');

      expect(find.byType(NoMatchesState), findsOneWidget);
      expect(find.text("No trucks match '-'"), findsOneWidget);
      expect(shown(tester), isEmpty);
    });

    testWidgets('no match shows the empty state; Clear filters brings every '
        'truck back', (tester) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);

      await type(tester, 'zzz');
      expect(find.byType(NoMatchesState), findsOneWidget);
      expect(find.text("No trucks match 'zzz'"), findsOneWidget);
      expect(find.text('Add Truck'), findsNothing);
      expect(find.byType(FloatingActionButton), findsOneWidget);

      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();

      expect(searchText(tester), '');
      expect(shown(tester), all);
    });

    testWidgets('typing causes no stats read', (tester) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      final reads = ds.truckRangeCalls;

      await type(tester, 'ravi');
      await type(tester, 'kl');
      await type(tester, '');
      await tester.pump(const Duration(seconds: 3));

      expect(ds.truckRangeCalls, reads);
    });
  });

  group('the search survives', () {
    testWidgets('a pull-to-refresh', (tester) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await type(tester, 'dd');
      final reads = ds.truckRangeCalls;

      await pull(tester);

      expect(ds.truckRangeCalls, reads + 1, reason: 'the pull re-read');
      expect(searchText(tester), 'dd');
      expect(shown(tester), ['KL-04-DD-4444']);
    });

    testWidgets('a failed pull', (tester) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await type(tester, 'mohan');

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(shown(tester), ['KL-04-DD-4444']);
      await flushToast(tester);
    });

    testWidgets('a repository write: a new truck joins and the count grows', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpTrucks(tester, repo);
      await type(tester, 'kl-0');

      await repo.saveTruck(
        Truck(
          id: 't5',
          number: 'KL-05-EE-5555',
          createdAt: DateTime(2026, 1, 2),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pumpAndSettle();

      expect(searchText(tester), 'kl-0');
      expect(shown(tester), [...all, 'KL-05-EE-5555']);
      expect(headerCount(tester), '5 vehicles');
    });
  });

  group('empty states', () {
    testWidgets('no trucks at all: the Add button, no search, 0 vehicles', (
      tester,
    ) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpTrucks(tester, repo);

      expect(find.text('No trucks yet'), findsOneWidget);
      expect(find.text('Add Truck'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(headerCount(tester), '0 vehicles');
    });

    testWidgets('a read-only session sees no Add button when there are no '
        'trucks', (tester) async {
      final repo = await buildTestRepository(canWrite: false);
      await pumpTrucks(tester, repo, role: AppRole.user);

      expect(find.text('No trucks yet'), findsOneWidget);
      expect(find.text('Add Truck'), findsNothing);
    });

    testWidgets('a filtered-empty list can still be pulled', (tester) async {
      final (repo, ds) = await seeded();
      await pumpTrucks(tester, repo);
      await type(tester, 'zzz');

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.byType(NoMatchesState), findsOneWidget);
      await flushToast(tester);
    });
  });
}
