import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/core/widgets/app_widgets.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/loading/controller/quarry_repository.dart';
import 'package:laterite_app/features/products/model/product.dart';
import 'package:laterite_app/features/products/view/product_form_page.dart';
import 'package:laterite_app/features/products/view/products_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

/// The Products screen: search, the All / Active / Inactive chips, and how the
/// filter behaves around refreshes and writes. The add button, editing and the
/// read-only behaviour are as they were.
///
/// Fixture, in the order the screen lists it:
///   Brick Dust        active
///   Gravel            inactive
///   laterite 6 inch   active
///   Laterite 8 inch   active
///   Sand              inactive
void main() {
  const all = [
    'Brick Dust',
    'Gravel',
    'laterite 6 inch',
    'Laterite 8 inch',
    'Sand',
  ];
  const active = ['Brick Dust', 'laterite 6 inch', 'Laterite 8 inch'];
  const inactive = ['Gravel', 'Sand'];

  Product product(String id, String name, {bool active = true}) => Product(
    id: id,
    name: name,
    unit: MeasurementUnit.truckLoad,
    defaultRate: 100,
    active: active,
    createdAt: DateTime(2026, 1, 1),
  );

  Future<(QuarryRepository, FlakyReadDataSource)> seeded() async {
    final built = await buildFlakyRepository();
    for (final p in [
      product('p1', 'Laterite 8 inch'),
      product('p2', 'laterite 6 inch'),
      product('p3', 'Gravel', active: false),
      product('p4', 'Brick Dust'),
      product('p5', 'Sand', active: false),
    ]) {
      await built.$1.saveProduct(p);
    }
    return built;
  }

  Future<void> bigScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> pumpProducts(
    WidgetTester tester,
    QuarryRepository repo, {
    AppRole role = AppRole.superuser,
  }) async {
    await bigScreen(tester);
    await tester.pumpWidget(
      wrapWithScopes(repository: repo, role: role, child: const ProductsPage()),
    );
    await tester.pumpAndSettle();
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

  Finder tileOf(String name) =>
      find.ancestor(of: find.text(name), matching: find.byType(InkWell));

  Finder inTile(String name, String text) =>
      find.descendant(of: tileOf(name), matching: find.text(text));

  group('the chips', () {
    testWidgets('All lists every product by name, ignoring case', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);

      expect(shown(tester), all);
      expect(chipSelected(tester, 'All'), isTrue);
    });

    testWidgets('no chip is ever disabled, and there is no unit row', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);

      expect(find.byType(FilterChip), findsNWidgets(3));
      for (final label in ['All', 'Active', 'Inactive']) {
        expect(chipEnabled(tester, label), isTrue, reason: label);
      }
    });

    testWidgets('Active shows only active products', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);

      await tapChip(tester, 'Active');

      expect(shown(tester), active);
      expect(chipSelected(tester, 'Active'), isTrue);
      expect(find.text('Showing 3 of 5'), findsOneWidget);
    });

    testWidgets('Inactive shows only inactive products', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);

      await tapChip(tester, 'Inactive');

      expect(shown(tester), inactive);
      expect(inTile('Gravel', 'Inactive'), findsOneWidget);
      expect(chipSelected(tester, 'Inactive'), isTrue);
      expect(find.text('Showing 2 of 5'), findsOneWidget);
    });

    testWidgets('a search narrows the chip\'s list', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);
      await tapChip(tester, 'Active');

      await type(tester, 'laterite');
      expect(shown(tester), ['laterite 6 inch', 'Laterite 8 inch']);

      await type(tester, '8');
      expect(shown(tester), ['Laterite 8 inch']);

      await tapChip(tester, 'Inactive');
      expect(find.byType(NoMatchesState), findsOneWidget);
      expect(find.text("No inactive products match '8'"), findsOneWidget);
    });

    testWidgets('the search ignores case and surrounding spaces', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);

      await type(tester, '  GRAVEL ');

      expect(shown(tester), ['Gravel']);
    });

    testWidgets('the count line and Clear appear only while something is '
        'active', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);
      expect(find.textContaining('Showing'), findsNothing);

      await tapChip(tester, 'Inactive');
      expect(find.text('Showing 2 of 5'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('list-filter-clear')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Showing'), findsNothing);
      expect(shown(tester), all);
      expect(chipSelected(tester, 'All'), isTrue);
    });
  });

  group('add, edit and read-only are as before', () {
    testWidgets('a superuser sees the add button; it opens the empty form', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);

      expect(find.byType(FloatingActionButton), findsOneWidget);
      expect(find.text('Product'), findsOneWidget);

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();

      final form = tester.widget<ProductFormPage>(find.byType(ProductFormPage));
      expect(form.product, isNull);
    });

    testWidgets('tapping a filtered product opens it for editing', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);
      await tapChip(tester, 'Inactive');

      await tester.tap(find.text('Sand'));
      await tester.pumpAndSettle();

      final form = tester.widget<ProductFormPage>(find.byType(ProductFormPage));
      expect(form.product?.id, 'p5');
    });

    testWidgets('the add button stays while the filter hides everything', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);

      await type(tester, 'zzz');

      expect(find.byType(NoMatchesState), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
    });

    testWidgets('a read-only session has no add button and tiles do nothing, '
        'but can search and filter', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo, role: AppRole.user);

      expect(find.byType(FloatingActionButton), findsNothing);
      expect(shown(tester), all);

      await tapChip(tester, 'Active');
      expect(shown(tester), active);
      await type(tester, 'brick');
      expect(shown(tester), ['Brick Dust']);

      await tester.tap(find.text('Brick Dust'));
      await tester.pumpAndSettle();
      expect(find.byType(ProductFormPage), findsNothing);
    });
  });

  group('empty states', () {
    testWidgets('no products at all is unchanged: the Add button, no search '
        'or chips and no add FAB', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpProducts(tester, repo);

      expect(find.text('No products yet'), findsOneWidget);
      expect(find.text('Add Product'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byType(NoMatchesState), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(FilterChip), findsNothing);
    });

    testWidgets('a read-only session sees no Add button when there are no '
        'products', (tester) async {
      final repo = await buildTestRepository(canWrite: false);
      await pumpProducts(tester, repo, role: AppRole.user);

      expect(find.text('No products yet'), findsOneWidget);
      expect(find.text('Add Product'), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
    });

    testWidgets('a search that matches nothing says so, with Clear filters '
        'and no Add button', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);

      await type(tester, 'zzz');

      expect(find.byType(NoMatchesState), findsOneWidget);
      expect(find.text('No matches'), findsOneWidget);
      expect(find.text("No products match 'zzz'"), findsOneWidget);
      expect(find.text('Clear filters'), findsOneWidget);
      expect(find.text('Add Product'), findsNothing);
      expect(find.text('No products yet'), findsNothing);
    });

    testWidgets('Clear filters brings everything back and empties the '
        'search', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);
      await tapChip(tester, 'Active');
      await type(tester, 'zzz');
      expect(find.text("No active products match 'zzz'"), findsOneWidget);

      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();

      expect(searchText(tester), '');
      expect(chipSelected(tester, 'All'), isTrue);
      expect(shown(tester), all);
      expect(find.byType(NoMatchesState), findsNothing);
    });

    testWidgets('Inactive with nothing inactive says so', (tester) async {
      final built = await buildFlakyRepository();
      await built.$1.saveProduct(product('p1', 'Sand'));
      await pumpProducts(tester, built.$1);

      await tapChip(tester, 'Inactive');

      expect(find.text('No inactive products'), findsOneWidget);
      expect(find.text('Clear filters'), findsOneWidget);
      expect(find.text('Add Product'), findsNothing);
    });

    testWidgets('a filtered-empty list can still be pulled', (tester) async {
      final (repo, ds) = await seeded();
      await pumpProducts(tester, repo);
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
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);
      await tapChip(tester, 'Active');
      await type(tester, 'laterite');

      await pull(tester);

      expect(chipSelected(tester, 'Active'), isTrue);
      expect(searchText(tester), 'laterite');
      expect(shown(tester), ['laterite 6 inch', 'Laterite 8 inch']);
    });

    testWidgets('a failed pull', (tester) async {
      final (repo, ds) = await seeded();
      await pumpProducts(tester, repo);
      await tapChip(tester, 'Inactive');

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(chipSelected(tester, 'Inactive'), isTrue);
      expect(shown(tester), inactive);
      await flushToast(tester);
    });

    testWidgets('a repository write: a new product joins, an edited one '
        'moves between Active and Inactive', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);
      await tapChip(tester, 'Active');

      await repo.saveProduct(product('p6', 'Cement'));
      await tester.pumpAndSettle();
      expect(shown(tester), ['Brick Dust', 'Cement', ...active.skip(1)]);
      expect(chipSelected(tester, 'Active'), isTrue);

      // Brick Dust is switched off: it leaves Active.
      await repo.saveProduct(product('p4', 'Brick Dust', active: false));
      await tester.pumpAndSettle();
      expect(shown(tester), ['Cement', ...active.skip(1)]);
      expect(chipSelected(tester, 'Active'), isTrue);

      await tapChip(tester, 'Inactive');
      expect(shown(tester), ['Brick Dust', ...inactive]);
    });

    testWidgets('a write keeps the search too', (tester) async {
      final (repo, _) = await seeded();
      await pumpProducts(tester, repo);
      await type(tester, 'laterite');

      await repo.saveProduct(product('p6', 'Laterite 10 inch'));
      await tester.pumpAndSettle();

      expect(searchText(tester), 'laterite');
      expect(shown(tester), ['laterite 6 inch', 'Laterite 8 inch']);
      expect(find.text('Laterite 10 inch'), findsOneWidget);
      expect(find.text('Gravel'), findsNothing);
    });
  });
}
