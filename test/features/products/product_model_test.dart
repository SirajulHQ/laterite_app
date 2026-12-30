import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/data/supabase_mapper.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/features/products/model/product.dart';
import 'package:quarry_manager/features/products/model/product_labels.dart';
import 'package:quarry_manager/features/reports/model/product_report.dart';

/// The product category (0044), the rate and quantity words, and the text the
/// Products list shows.
void main() {
  Product product({
    String id = 'p1',
    MeasurementUnit unit = MeasurementUnit.tonnes,
    double rate = 900,
    ProductCategory? category,
  }) => Product(
    id: id,
    name: '20mm Crushed Aggregate',
    unit: unit,
    defaultRate: rate,
    category: category,
    createdAt: DateTime(2026, 1, 1),
  );

  group('category', () {
    test('round-trips through JSON by enum name', () {
      final json = product(category: ProductCategory.crushedAggregate).toJson();
      expect(json['category'], 'crushedAggregate');
      expect(Product.fromJson(json).category, ProductCategory.crushedAggregate);
    });

    test('unset, missing or unknown reads as null', () {
      final json = product().toJson();
      expect(json['category'], isNull);
      expect(Product.fromJson(json).category, isNull);
      expect(Product.fromJson({...json}..remove('category')).category, isNull);
      expect(
        Product.fromJson({...json, 'category': 'gravel'}).category,
        isNull,
      );
    });

    test('copyWith keeps it, replaces it, or clears it', () {
      final p = product(category: ProductCategory.sandDust);
      expect(p.copyWith(name: 'x').category, ProductCategory.sandDust);
      expect(
        p.copyWith(category: ProductCategory.other).category,
        ProductCategory.other,
      );
      expect(p.copyWith(clearCategory: true).category, isNull);
    });

    test('the enum names are exactly the six the database accepts', () {
      expect(ProductCategory.values.map((c) => c.name), [
        'lateriteStone',
        'crushedAggregate',
        'sandDust',
        'ballast',
        'boulders',
        'other',
      ]);
    });

    test('the Supabase mapper reads and writes the column', () {
      final row = SupabaseRowMapper.productUpdateRow(
        product(category: ProductCategory.boulders).toJson(),
      );
      expect(row['category'], 'boulders');

      final json = SupabaseRowMapper.productFromRow({
        'id': 'p1',
        'name': 'Boulders',
        'unit': 'tonnes',
        'default_rate': 500,
        'active': true,
        'category': 'boulders',
        'created_at': '2026-01-01T00:00:00Z',
      });
      expect(Product.fromJson(json).category, ProductCategory.boulders);

      final legacy = SupabaseRowMapper.productFromRow({
        'id': 'p1',
        'name': 'Old',
        'unit': 'tonnes',
        'default_rate': 500,
        'active': true,
        'created_at': '2026-01-01T00:00:00Z',
      });
      expect(Product.fromJson(legacy).category, isNull);
    });
  });

  group('unit words', () {
    test('singular for exactly one, plural otherwise', () {
      expect(MeasurementUnit.tonnes.noun(1), 'tonne');
      expect(MeasurementUnit.tonnes.noun(0), 'tonnes');
      expect(MeasurementUnit.tonnes.noun(1.5), 'tonnes');
      expect(MeasurementUnit.truckLoad.noun(2), 'loads');
      expect(MeasurementUnit.pieces.noun(1), 'piece');
      expect(MeasurementUnit.cubicFeet.noun(3), 'cu ft');
    });
  });

  group('ProductLabels', () {
    test('count: items, one item, or shown of total', () {
      expect(ProductLabels.count(shown: 4, total: 4), '4 items');
      expect(ProductLabels.count(shown: 1, total: 1), '1 item');
      expect(ProductLabels.count(shown: 0, total: 0), '0 items');
      expect(ProductLabels.count(shown: 2, total: 4), '2 of 4');
    });

    test('rate: per unit, keeping paise only when present', () {
      expect(ProductLabels.rate(product()), '₹900 / tonne');
      expect(ProductLabels.rate(product(rate: 3200)), '₹3,200 / tonne');
      expect(ProductLabels.rate(product(rate: 912.5)), '₹912.50 / tonne');
      expect(
        ProductLabels.rate(product(unit: MeasurementUnit.truckLoad, rate: 0)),
        '₹0 / load',
      );
    });

    test('sold this month: loading, failed, none and summed', () {
      final p = product();
      expect(
        ProductLabels.soldThisMonth(p, null, failed: false),
        'Sold this month: …',
      );
      expect(
        ProductLabels.soldThisMonth(p, null, failed: true),
        'Sold this month: —',
      );

      const empty = ProductReport(rows: []);
      expect(
        ProductLabels.soldThisMonth(p, empty, failed: false),
        'Sold this month: 0 tonnes',
      );

      const report = ProductReport(
        rows: [
          ProductReportRow(
            productId: 'p1',
            loads: 3,
            quantity: 420,
            amount: 1,
            quantityUnit: 'tonnes',
          ),
          ProductReportRow(
            productId: 'p2',
            loads: 1,
            quantity: 1,
            amount: 1,
            quantityUnit: 'tonnes',
          ),
        ],
      );
      expect(
        ProductLabels.soldThisMonth(p, report, failed: false),
        'Sold this month: 420 tonnes',
      );
      expect(
        ProductLabels.soldThisMonth(product(id: 'p2'), report, failed: true),
        'Sold this month: 1 tonne · stale',
      );

      const mixed = ProductReport(
        rows: [
          ProductReportRow(
            productId: 'p1',
            loads: 2,
            quantity: 15,
            amount: 1,
            quantityUnit: 'mixed',
          ),
        ],
      );
      expect(
        ProductLabels.soldThisMonth(p, mixed, failed: false),
        'Sold this month: 2 loads · mixed units',
      );
      expect(
        ProductLabels.soldThisMonth(p, report, failed: true),
        'Sold this month: 420 tonnes · stale',
      );
    });
  });
}
