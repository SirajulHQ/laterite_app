import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/products/model/product.dart';
import 'package:quarry_manager/features/products/view/product_form_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

/// The Add / Edit Product form redesigned to the Quarry Manager reference:
/// name, unit, rate, category and "Active for dispatch", with Save in the app
/// bar and a Save Product button at the bottom.
void main() {
  final existing = Product(
    id: 'p1',
    name: '20mm Crushed Aggregate',
    unit: MeasurementUnit.tonnes,
    defaultRate: 912.5,
    category: ProductCategory.crushedAggregate,
    createdAt: DateTime(2026, 1, 1),
  );

  Future<void> pumpForm(
    WidgetTester tester,
    QuarryRepository repo, {
    Product? product,
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.superuser,
        child: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ProductFormPage(product: product),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder field(String name) => find.byKey(ValueKey('product-form-$name'));

  Future<void> choose(WidgetTester tester, String field, String label) async {
    await tester.tap(find.byKey(ValueKey('product-form-$field')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> submit(WidgetTester tester) async {
    await tester.tap(field('submit'));
    await tester.pumpAndSettle();
  }

  testWidgets('edit shows the reference layout, filled from the product', (
    tester,
  ) async {
    final (repo, _) = await buildFlakyRepository();
    await repo.saveProduct(existing);
    await pumpForm(tester, repo, product: existing);

    expect(find.text('Edit Product'), findsOneWidget);
    expect(field('save-action'), findsOneWidget);
    for (final label in [
      'Product name',
      'Unit',
      'Rate (₹)',
      'Category',
      'Active for dispatch',
      'Show this product in Load Entry',
      'Save Product',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('20mm Crushed Aggregate'), findsOneWidget);
    expect(find.text('Tonnes'), findsOneWidget);
    // The saved paise are shown, not rounded away.
    expect(find.text('912.5'), findsOneWidget);
    expect(find.text('Crushed Aggregate'), findsOneWidget);
    expect(tester.widget<Switch>(field('active')).value, isTrue);
    expect(field('delete'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('add starts empty, with no delete button', (tester) async {
    final (repo, _) = await buildFlakyRepository();
    await pumpForm(tester, repo);

    expect(find.text('Add Product'), findsOneWidget);
    expect(find.text('Truck Load'), findsOneWidget);
    expect(find.text('Choose a category'), findsOneWidget);
    expect(field('delete'), findsNothing);
  });

  testWidgets('saving a new product stores every field and closes', (
    tester,
  ) async {
    final (repo, _) = await buildFlakyRepository();
    await pumpForm(tester, repo);

    await tester.enterText(field('name'), '  M-Sand  ');
    await choose(tester, 'unit', 'Tonnes');
    await tester.enterText(field('rate'), '3200.75');
    await choose(tester, 'category', 'Sand / Dust');
    await tester.tap(field('active'));
    await tester.pumpAndSettle();
    await submit(tester);

    expect(find.byType(ProductFormPage), findsNothing);
    final saved = repo.products.single;
    expect(saved.name, 'M-Sand');
    expect(saved.unit, MeasurementUnit.tonnes);
    expect(saved.defaultRate, 3200.75);
    expect(saved.category, ProductCategory.sandDust);
    expect(saved.active, isFalse);
  });

  testWidgets('the app bar Save saves too; an edit keeps the id', (
    tester,
  ) async {
    final (repo, _) = await buildFlakyRepository();
    await repo.saveProduct(existing);
    await pumpForm(tester, repo, product: existing);

    await tester.enterText(field('rate'), '950');
    await tester.tap(field('save-action'));
    await tester.pumpAndSettle();

    expect(find.byType(ProductFormPage), findsNothing);
    final saved = repo.products.single;
    expect(saved.id, 'p1');
    expect(saved.defaultRate, 950);
    expect(saved.category, ProductCategory.crushedAggregate);
  });

  testWidgets('tapping the Active card toggles the switch', (tester) async {
    final (repo, _) = await buildFlakyRepository();
    await pumpForm(tester, repo);

    await tester.tap(find.text('Show this product in Load Entry'));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(field('active')).value, isFalse);
  });

  group('validation', () {
    testWidgets('a name and a rate are required', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpForm(tester, repo);

      await submit(tester);

      expect(find.text('Enter a name'), findsOneWidget);
      expect(find.text('Enter a rate'), findsOneWidget);
      expect(find.text('Select a category'), findsOneWidget);
      expect(repo.products, isEmpty);
    });

    testWidgets('the rate allows at most 2 decimals and 10 digits', (
      tester,
    ) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpForm(tester, repo);
      await tester.enterText(field('name'), 'Sand');

      await tester.enterText(field('rate'), '10.555');
      await submit(tester);
      expect(find.text('Up to 2 decimals'), findsOneWidget);

      await tester.enterText(field('rate'), '12345678901');
      await submit(tester);
      expect(find.text('Rate is too large'), findsOneWidget);

      await tester.enterText(field('rate'), '12,50');
      await submit(tester);
      expect(find.text('Use a decimal point, not commas'), findsOneWidget);
      expect(repo.products, isEmpty);
    });

    testWidgets('a name over 120 characters is refused', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpForm(tester, repo);

      await tester.enterText(field('name'), 'x' * 121);
      await tester.enterText(field('rate'), '1');
      await submit(tester);

      expect(find.text('Use 120 characters or fewer'), findsOneWidget);
      expect(repo.products, isEmpty);
    });
  });

  testWidgets('a read-only session cannot open the form', (tester) async {
    final repo = await buildTestRepository(canWrite: false);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.user,
        child: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ProductFormPage()),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byType(ProductFormPage), findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });
}
