import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:laterite_app/core/data/local_store.dart';
import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/core/widgets/app_widgets.dart';
import 'package:laterite_app/core/widgets/list_filter_bar.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/customers/model/customer.dart';
import 'package:laterite_app/features/customers/view/customers_page.dart';
import 'package:laterite_app/features/labour/model/labour.dart';
import 'package:laterite_app/features/labour/view/labour_page.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/products/model/product.dart';
import 'package:laterite_app/features/products/view/products_page.dart';
import 'package:laterite_app/features/trucks/view/trucks_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// Step 5 as a whole: the four master lists (Customers, Trucks, Products,
/// Labour) share one search-and-chips bar and one "no matches" state, filter
/// only what is already on the phone, and behave the same way around Clear and
/// pull-to-refresh. Each screen's own rules are tested next to it; this file
/// checks that the four stay alike.
void main() {
  final specs = <_Spec>[
    _Spec(
      title: 'Customers',
      page: () => const CustomersPage(),
      seed: (repo) async {
        await seedMasters(repo);
        await seedTruckLoads(repo, truckId: 't1', count: 3);
        await repo.saveCustomer(
          Customer(
            id: 'c2',
            name: 'Beta Movers',
            createdAt: DateTime(2026, 1, 1),
          ),
        );
      },
      chip: 'Owing',
      query: 'alpha',
      keep: 'Alpha Traders',
      drop: 'Beta Movers',
      noMatch: "No customers match 'zzz'",
      add: 'Add Customer',
      emptyTitle: 'No customers found',
    ),
    _Spec(
      title: 'Trucks',
      page: () => const TrucksPage(),
      seed: (repo) async {
        await seedMasters(repo);
        await seedTruckLoads(repo, truckId: 't1', count: 2);
      },
      chip: 'With loads',
      query: 'kl01',
      keep: 'KL-01-AA-1111',
      drop: 'KL-02-BB-2222',
      noMatch: "No trucks match 'zzz'",
      add: 'Add Truck',
      emptyTitle: 'No trucks yet',
    ),
    _Spec(
      title: 'Products',
      page: () => const ProductsPage(),
      seed: (repo) async {
        await seedMasters(repo);
        await repo.saveProduct(
          Product(
            id: 'p2',
            name: 'Gravel',
            unit: MeasurementUnit.truckLoad,
            defaultRate: 80,
            active: false,
            createdAt: DateTime(2026, 1, 1),
          ),
        );
      },
      chip: 'Inactive',
      query: 'grav',
      keep: 'Gravel',
      drop: 'Laterite',
      noMatch: "No products match 'zzz'",
      add: 'Add Product',
      emptyTitle: 'No products yet',
    ),
    _Spec(
      title: 'Labour',
      page: () => const LabourPage(),
      seed: (repo) async {
        await repo.saveLabour(
          Labour(
            id: 'l1',
            name: 'Ramesh',
            salary: 1000,
            otHours: 2,
            otRate: 50,
            createdAt: DateTime(2026, 1, 1),
          ),
        );
        await repo.saveLabour(
          Labour(
            id: 'l2',
            name: 'Suresh',
            salary: 1000,
            createdAt: DateTime(2026, 1, 1),
          ),
        );
      },
      chip: 'Has overtime',
      query: 'ram',
      keep: 'Ramesh',
      drop: 'Suresh',
      noMatch: "No workers match 'zzz'",
      add: 'Add Labour',
      emptyTitle: 'No labour yet',
    ),
  ];

  Future<(QuarryRepository, _CountingSource)> build() async {
    SharedPreferences.setMockInitialValues({});
    final ds = _CountingSource(await LocalStore.create());
    final repo = QuarryRepository(ds, canWrite: true);
    await repo.init();
    return (repo, ds);
  }

  Future<void> pumpPage(
    WidgetTester tester,
    QuarryRepository repo,
    _Spec spec,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.superuser,
        child: spec.page(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder chip(String label) => find.widgetWithText(FilterChip, label);

  Future<void> tapChip(WidgetTester tester, String label) async {
    await tester.tap(chip(label));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pumpAndSettle();
  }

  Future<void> pull(WidgetTester tester) async {
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pumpAndSettle();
  }

  for (final spec in specs) {
    group(spec.title, () {
      testWidgets('uses the shared bar: one search box, All plus its chips, '
          'All selected', (tester) async {
        final (repo, _) = await build();
        await spec.seed(repo);
        await pumpPage(tester, repo, spec);

        expect(
          find.byWidgetPredicate((w) => w is ListFilterBar),
          findsOneWidget,
        );
        expect(find.byType(TextField), findsOneWidget);
        expect(chip('All'), findsOneWidget);
        expect(chip(spec.chip), findsOneWidget);
        expect(tester.widget<FilterChip>(chip('All')).selected, isTrue);
        expect(find.textContaining('Showing'), findsNothing);
      });

      testWidgets('typing, tapping chips and Clear send no request', (
        tester,
      ) async {
        final (repo, ds) = await build();
        await spec.seed(repo);
        await pumpPage(tester, repo, spec);
        // Let any reload the seeding triggered finish first.
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        final before = ds.requests;

        await type(tester, spec.query);
        await tapChip(tester, spec.chip);
        await type(tester, 'zzz');
        await tester.tap(find.text('Clear filters'));
        await tester.pumpAndSettle();
        await tapChip(tester, spec.chip);
        await tapChip(tester, 'All');
        await type(tester, '');
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();

        expect(ds.requests, before);
      });

      testWidgets('a search that matches nobody shows the shared '
          'NoMatchesState with Clear filters and no Add button', (
        tester,
      ) async {
        final (repo, _) = await build();
        await spec.seed(repo);
        await pumpPage(tester, repo, spec);

        await type(tester, 'zzz');

        expect(find.byType(NoMatchesState), findsOneWidget);
        expect(find.text('No matches'), findsOneWidget);
        expect(find.text(spec.noMatch), findsOneWidget);
        expect(find.text('Clear filters'), findsOneWidget);
        expect(find.text(spec.add), findsNothing);
        expect(find.text(spec.emptyTitle), findsNothing);

        // Inside the RefreshIndicator, on a list that can always be pulled.
        expect(
          find.descendant(
            of: find.byType(RefreshIndicator),
            matching: find.byType(NoMatchesState),
          ),
          findsOneWidget,
        );
        final list = tester.widget<ListView>(
          find
              .ancestor(
                of: find.byType(NoMatchesState),
                matching: find.byType(ListView),
              )
              .first,
        );
        expect(list.physics, isA<AlwaysScrollableScrollPhysics>());
      });

      testWidgets('Clear filters empties the search, selects All and brings '
          'the list back', (tester) async {
        final (repo, _) = await build();
        await spec.seed(repo);
        await pumpPage(tester, repo, spec);
        await tapChip(tester, spec.chip);
        await type(tester, 'zzz');
        expect(find.byType(NoMatchesState), findsOneWidget);

        await tester.tap(find.text('Clear filters'));
        await tester.pumpAndSettle();

        expect(find.byType(NoMatchesState), findsNothing);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '',
        );
        expect(tester.widget<FilterChip>(chip('All')).selected, isTrue);
        expect(find.text(spec.keep), findsOneWidget);
        expect(find.text(spec.drop), findsOneWidget);
      });

      testWidgets('the chip and the search narrow the list, and both survive '
          'a pull-to-refresh', (tester) async {
        final (repo, ds) = await build();
        await spec.seed(repo);
        await pumpPage(tester, repo, spec);

        await tapChip(tester, spec.chip);
        expect(find.text(spec.keep), findsOneWidget);
        expect(find.text(spec.drop), findsNothing);
        await type(tester, spec.query);
        expect(find.text(spec.keep), findsOneWidget);
        expect(find.text(spec.drop), findsNothing);
        final before = ds.requests;

        await pull(tester);

        expect(ds.requests, greaterThan(before), reason: 'the pull re-read');
        expect(tester.widget<FilterChip>(chip(spec.chip)).selected, isTrue);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          spec.query,
        );
        expect(find.text(spec.keep), findsOneWidget);
        expect(find.text(spec.drop), findsNothing);
      });

      testWidgets('with nothing saved yet: its own empty state, with the Add '
          'button, and no bar', (tester) async {
        final (repo, _) = await build();
        await pumpPage(tester, repo, spec);

        expect(find.text(spec.emptyTitle), findsOneWidget);
        expect(find.text(spec.add), findsOneWidget);
        expect(find.byWidgetPredicate((w) => w is ListFilterBar), findsNothing);
        expect(find.byType(NoMatchesState), findsNothing);
        expect(find.byType(TextField), findsNothing);
        expect(find.byType(FilterChip), findsNothing);
      });
    });
  }
}

class _Spec {
  const _Spec({
    required this.title,
    required this.page,
    required this.seed,
    required this.chip,
    required this.query,
    required this.keep,
    required this.drop,
    required this.noMatch,
    required this.add,
    required this.emptyTitle,
  });

  final String title;
  final Widget Function() page;
  final Future<void> Function(QuarryRepository repo) seed;

  /// A non-"All" chip that keeps [keep] and hides [drop].
  final String chip;

  /// A search that matches [keep] only.
  final String query;
  final String keep;
  final String drop;

  /// The message for the search "zzz" with All chosen.
  final String noMatch;

  /// The Add button of the page's own empty state.
  final String add;
  final String emptyTitle;
}

/// Counts every read a master-list screen could trigger, over the existing
/// [FlakyReadDataSource] call counters.
class _CountingSource extends FlakyReadDataSource {
  _CountingSource(super.store);

  int masterReads = 0;

  @override
  Future<List<Map<String, dynamic>>> readProducts() {
    masterReads++;
    return super.readProducts();
  }

  @override
  Future<List<Map<String, dynamic>>> readCustomers() {
    masterReads++;
    return super.readCustomers();
  }

  @override
  Future<List<Map<String, dynamic>>> readTrucks() {
    masterReads++;
    return super.readTrucks();
  }

  @override
  Future<List<Map<String, dynamic>>> readLabour() {
    masterReads++;
    return super.readLabour();
  }

  /// Every read so far: master data, and the per-screen reads the Customers
  /// (balances) and Trucks (stats) pages make.
  int get requests =>
      masterReads +
      balancesCalls +
      balanceCalls +
      truckStatsCalls +
      summaryCalls +
      loadsPageCalls +
      paymentsPageCalls +
      expensesPageCalls +
      ledgerPageCalls +
      countCalls;
}
