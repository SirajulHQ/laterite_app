import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/widgets/app_widgets.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/products/model/product.dart';
import 'package:quarry_manager/features/products/view/product_form_page.dart';
import 'package:quarry_manager/features/products/view/products_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// The Products list redesigned to the Quarry Manager reference: a search
/// pill, a count in the app bar, and one card per product with its status,
/// this month's sold quantity (from the bounded product report) and its rate.
///
/// Fixture, in the order the screen lists it:
///   20mm Crushed Aggregate  active    tonnes  ₹900       Crushed Aggregate
///   Gravel                  inactive  load    ₹80
///   Laterite                active    load    ₹100       Laterite Stone
///   M-Sand                  active    tonnes  ₹912.50    Sand / Dust
///
/// "Now" is 15 April 2026, so April's loads count and March's do not.
void main() {
  const all = ['20mm Crushed Aggregate', 'Gravel', 'Laterite', 'M-Sand'];
  DateTime clock() => DateTime(2026, 4, 15, 12);

  Product product(
    String id,
    String name, {
    MeasurementUnit unit = MeasurementUnit.truckLoad,
    double rate = 100,
    bool active = true,
    ProductCategory? category,
  }) => Product(
    id: id,
    name: name,
    unit: unit,
    defaultRate: rate,
    active: active,
    category: category,
    createdAt: DateTime(2026, 1, 1),
  );

  Future<void> load(
    QuarryRepository repo,
    String productId,
    double quantity,
    DateTime at, {
    String unit = 'truckLoad',
  }) => repo.createLoad(
    customerId: 'c1',
    truckId: 't1',
    productId: productId,
    driverName: '',
    driverPhone: '',
    quantity: quantity,
    unit: unit,
    rate: 900,
    totalAmount: 900 * quantity,
    paymentStatus: PaymentStatus.credit,
    paymentMethod: PaymentMethod.cash,
    paidAmount: 0,
    loadedAt: at,
  );

  Future<(QuarryRepository, FlakyReadDataSource)> seeded() async {
    final built = await buildFlakyRepository();
    final repo = built.$1;
    await seedMasters(repo);
    for (final p in [
      product('p1', 'Laterite', category: ProductCategory.lateriteStone),
      product(
        'p2',
        '20mm Crushed Aggregate',
        unit: MeasurementUnit.tonnes,
        rate: 900,
        category: ProductCategory.crushedAggregate,
      ),
      product('p3', 'Gravel', rate: 80, active: false),
      product(
        'p4',
        'M-Sand',
        unit: MeasurementUnit.tonnes,
        rate: 912.5,
        category: ProductCategory.sandDust,
      ),
    ]) {
      await repo.saveProduct(p);
    }
    await load(repo, 'p2', 12, DateTime(2026, 4, 10, 12), unit: 'tonnes');
    await load(repo, 'p2', 8.5, DateTime(2026, 4, 11, 12), unit: 'tonnes');
    await load(repo, 'p2', 100, DateTime(2026, 3, 10, 12), unit: 'tonnes');
    await load(repo, 'p4', 1, DateTime(2026, 4, 12, 12), unit: 'tonnes');
    return built;
  }

  Future<void> pumpProducts(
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
        child: ProductsPage(clock: clock),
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

  String count(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const ValueKey('products-count'))).data!;

  /// The product names on screen, top to bottom.
  List<String> shown(WidgetTester tester) {
    final found = [
      for (final n in [...all, 'Cement'])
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

  Finder card(String id) => find.byKey(ValueKey('product-card-$id'));

  Finder inCard(String id, String text) =>
      find.descendant(of: card(id), matching: find.text(text));

  group('the cards', () {
    testWidgets('every product by name, with its status, rate and the count '
        'in the app bar; no filter chips', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);

      expect(find.text('Products'), findsOneWidget);
      expect(shown(tester), all);
      expect(count(tester), '4 items');
      expect(find.byType(FilterChip), findsNothing);

      expect(inCard('p2', 'Active'), findsOneWidget);
      expect(inCard('p3', 'Inactive'), findsOneWidget);
      expect(inCard('p2', '₹900 / tonne'), findsOneWidget);
      expect(inCard('p3', '₹80 / load'), findsOneWidget);
      expect(inCard('p4', '₹912.50 / tonne'), findsOneWidget);
    });

    testWidgets('this month\'s sold quantity comes from one product report '
        'for the IST month', (tester) async {
      final (repo, ds) = await seeded();
      await pumpProducts(tester, repo);

      expect(ds.productReportCalls, 1);
      // 12 + 8.5 in April; March's 100 is outside the month.
      expect(inCard('p2', 'Sold this month: 20.5 tonnes'), findsOneWidget);
      expect(inCard('p4', 'Sold this month: 1 tonne'), findsOneWidget);
      expect(inCard('p1', 'Sold this month: 0 loads'), findsOneWidget);
      expect(inCard('p3', 'Sold this month: 0 loads'), findsOneWidget);
    });

    testWidgets('a failed report says so quietly and keeps the list', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      ds.failReportReads = true;
      await pumpProducts(tester, repo);

      expect(shown(tester), all);
      expect(find.text('Sold this month: —'), findsNWidgets(4));
      expect(find.text(ds.reportError), findsNothing);
    });

    testWidgets('a failed background reload marks retained figures stale', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpProducts(tester, repo);
      expect(inCard('p2', 'Sold this month: 20.5 tonnes'), findsOneWidget);

      ds.failReportReads = true;
      await repo.saveProduct(
        repo.productById('p2')!.copyWith(defaultRate: 901),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(
        inCard('p2', 'Sold this month: 20.5 tonnes · stale'),
        findsOneWidget,
      );
      expect(find.text(ds.reportError), findsNothing);
    });

    testWidgets('mixed historical units show a load count, not a false sum', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await load(repo, 'p1', 2, DateTime(2026, 4, 13, 12));
      await load(repo, 'p1', 5, DateTime(2026, 4, 14, 12), unit: 'tonnes');
      await pumpProducts(tester, repo);

      expect(
        inCard('p1', 'Sold this month: 2 loads · mixed units'),
        findsOneWidget,
      );
      expect(inCard('p1', 'Sold this month: 7 loads'), findsNothing);
    });

    testWidgets('a write reloads the month\'s figures once, after the burst', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpProducts(tester, repo);
      expect(ds.productReportCalls, 1);

      await load(repo, 'p1', 2, DateTime(2026, 4, 14, 12));
      await load(repo, 'p1', 1, DateTime(2026, 4, 14, 13));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(ds.productReportCalls, 2);
      expect(inCard('p1', 'Sold this month: 3 loads'), findsOneWidget);
    });

    testWidgets('at the 390×844 baseline nothing overflows', (tester) async {
      final (repo, _) = await seeded();
      await repo.saveProduct(
        product(
          'p5',
          'Very long product name that cannot fit on one line of the card',
          unit: MeasurementUnit.cubicMetre,
          rate: 1234567.89,
        ),
      );
      await pumpProducts(tester, repo, size: const Size(390, 844));

      expect(tester.takeException(), isNull);
      expect(inCard('p5', '₹12,34,567.89 / cu m'), findsOneWidget);
    });
  });

  group('search', () {
    testWidgets('narrows by name, ignoring case and spaces, and the count '
        'shows how many are left', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);

      await type(tester, '  GRAVEL ');
      expect(shown(tester), ['Gravel']);
      expect(count(tester), '1 of 4');
    });

    testWidgets('matches the category label too', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);

      await type(tester, 'dust');
      expect(shown(tester), ['M-Sand']);

      await type(tester, 'stone');
      expect(shown(tester), ['Laterite']);
    });

    testWidgets('typing and clearing send no request', (tester) async {
      final (repo, ds) = await seeded();
      await pumpProducts(tester, repo);
      final reports = ds.productReportCalls;

      await type(tester, 'lat');
      await tester.tap(find.byKey(const ValueKey('list-search-clear')));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(searchText(tester), '');
      expect(shown(tester), all);
      expect(ds.productReportCalls, reports);
    });

    testWidgets('nothing matching shows NoMatchesState; Clear filters brings '
        'everything back', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);

      await type(tester, 'zzz');
      expect(find.byType(NoMatchesState), findsOneWidget);
      expect(find.text("No products match 'zzz'"), findsOneWidget);
      expect(find.text('Add Product'), findsNothing);
      expect(find.byType(FloatingActionButton), findsOneWidget);

      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();

      expect(searchText(tester), '');
      expect(shown(tester), all);
    });

    testWidgets('survives a pull-to-refresh, which re-reads the report', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpProducts(tester, repo);
      await type(tester, 'a');
      final reports = ds.productReportCalls;

      await pull(tester);

      expect(searchText(tester), 'a');
      expect(ds.productReportCalls, reports + 1);
      expect(shown(tester), all);
    });

    testWidgets('a delayed failed pull makes one report call and shows one '
        'toast', (tester) async {
      final (repo, ds) = await seeded();
      await pumpProducts(tester, repo);
      final reports = ds.productReportCalls;
      ds.productReportLatency = (call) =>
          call == reports + 1 ? const Duration(seconds: 2) : null;

      await tester.drag(find.byType(ListView).first, const Offset(0, 400));
      await tester.pump();
      ds.failReportReads = true;
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(ds.productReportCalls, reports + 1);
      expect(find.text('simulated report outage'), findsOneWidget);
      expect(
        inCard('p2', 'Sold this month: 20.5 tonnes · stale'),
        findsOneWidget,
      );
      await flushToast(tester);
    });

    testWidgets('survives a failed pull, with one toast', (tester) async {
      final (repo, ds) = await seeded();
      await pumpProducts(tester, repo);
      await type(tester, 'sand');

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(searchText(tester), 'sand');
      expect(shown(tester), ['M-Sand']);
      await flushToast(tester);
    });

    testWidgets('a write keeps the search', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);
      await type(tester, 'aggregate');

      await repo.saveProduct(product('p6', 'Cement'));
      await tester.pumpAndSettle();

      expect(searchText(tester), 'aggregate');
      expect(shown(tester), ['20mm Crushed Aggregate']);
    });
  });

  group('add, edit and read-only', () {
    testWidgets('the amber add button opens the empty form', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();

      final form = tester.widget<ProductFormPage>(find.byType(ProductFormPage));
      expect(form.product, isNull);
    });

    testWidgets('tapping a card opens it for editing', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);

      await tester.tap(find.text('Gravel'));
      await tester.pumpAndSettle();

      final form = tester.widget<ProductFormPage>(find.byType(ProductFormPage));
      expect(form.product?.id, 'p3');
    });

    testWidgets('a read-only session has no add button and cards do '
        'nothing, but can search', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo, role: AppRole.user);

      expect(find.byType(FloatingActionButton), findsNothing);
      await type(tester, 'lat');
      expect(shown(tester), ['Laterite']);

      await tester.tap(find.text('Laterite'));
      await tester.pumpAndSettle();
      expect(find.byType(ProductFormPage), findsNothing);
    });
  });

  group('empty states', () {
    testWidgets('no products: the Add button, no search, count or FAB', (
      tester,
    ) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpProducts(tester, repo);

      expect(find.text('No products yet'), findsOneWidget);
      expect(find.text('Add Product'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.byKey(const ValueKey('products-count')), findsNothing);
    });

    testWidgets('a read-only session sees no Add button', (tester) async {
      final repo = await buildTestRepository(canWrite: false);
      await pumpProducts(tester, repo, role: AppRole.user);

      expect(find.text('No products yet'), findsOneWidget);
      expect(find.text('Add Product'), findsNothing);
    });

    testWidgets('a filtered-empty list can still be pulled', (tester) async {
      final (repo, ds) = await seeded();
      await pumpProducts(tester, repo);
      await type(tester, 'zzz');

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.byType(NoMatchesState), findsOneWidget);
      await flushToast(tester);
    });
  });
}
