import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/features/products/model/product.dart';
import 'package:quarry_manager/features/products/model/product_filters.dart';

Product p(String id, String name, {bool active = true}) => Product(
  id: id,
  name: name,
  unit: MeasurementUnit.truckLoad,
  defaultRate: 100,
  active: active,
  createdAt: DateTime(2026, 1, 1),
);

List<String> names(List<Product> list) => list.map((e) => e.name).toList();

void main() {
  List<Product> apply(
    List<Product> products, {
    String query = '',
    ProductFilter filter = ProductFilter.all,
  }) => ProductFilters.apply(products: products, query: query, filter: filter);

  final range = [
    p('1', 'Laterite 8 inch'),
    p('2', 'laterite 6 inch'),
    p('3', 'Gravel', active: false),
    p('4', 'Brick Dust'),
    p('5', 'Sand', active: false),
  ];

  group('search', () {
    test('an empty or blank query matches everything', () {
      expect(apply(range, query: ''), hasLength(5));
      expect(apply(range, query: '   '), hasLength(5));
    });

    test('matches part of the name, ignoring case', () {
      expect(names(apply(range, query: 'LATERITE')), [
        'laterite 6 inch',
        'Laterite 8 inch',
      ]);
      expect(names(apply(range, query: 'dust')), ['Brick Dust']);
      expect(names(apply(range, query: '6 in')), ['laterite 6 inch']);
    });

    test('the query is trimmed', () {
      expect(names(apply(range, query: '  gravel  ')), ['Gravel']);
    });

    test('a query that matches no name gives an empty list', () {
      expect(apply(range, query: 'zzz'), isEmpty);
    });

    test('the unit and the status are not searched', () {
      expect(apply(range, query: 'truck'), isEmpty);
      expect(apply(range, query: 'inactive'), isEmpty);
    });

    test('the category label is searched too; an unset one never matches', () {
      final withCategories = [
        p(
          '1',
          '20mm Metal',
        ).copyWith(category: ProductCategory.crushedAggregate),
        p('2', 'M-Sand').copyWith(category: ProductCategory.sandDust),
        p('3', 'Aggregate Mix'),
        p('4', 'Laterite 8 inch'),
      ];

      expect(names(apply(withCategories, query: 'AGGREGATE')), [
        '20mm Metal',
        'Aggregate Mix',
      ]);
      expect(names(apply(withCategories, query: 'sand / dust')), ['M-Sand']);
      expect(apply(withCategories, query: 'other'), isEmpty);
    });
  });

  group('the status filter', () {
    test('All keeps active and inactive products', () {
      expect(apply(range), hasLength(5));
    });

    test('Active keeps only active products', () {
      expect(names(apply(range, filter: ProductFilter.active)), [
        'Brick Dust',
        'laterite 6 inch',
        'Laterite 8 inch',
      ]);
    });

    test('Inactive keeps only inactive products', () {
      expect(names(apply(range, filter: ProductFilter.inactive)), [
        'Gravel',
        'Sand',
      ]);
    });

    test('Active and Inactive together cover everyone, without overlap', () {
      final a = apply(range, filter: ProductFilter.active).map((e) => e.id);
      final i = apply(range, filter: ProductFilter.inactive).map((e) => e.id);
      expect(a.toSet().intersection(i.toSet()), isEmpty);
      expect({...a, ...i}, {'1', '2', '3', '4', '5'});
    });

    test('a search and a chip must both hold', () {
      expect(names(apply(range, query: 'a', filter: ProductFilter.inactive)), [
        'Gravel',
        'Sand',
      ]);
      expect(
        names(apply(range, query: 'gravel', filter: ProductFilter.active)),
        isEmpty,
      );
      expect(
        names(apply(range, query: 'laterite', filter: ProductFilter.active)),
        ['laterite 6 inch', 'Laterite 8 inch'],
      );
    });
  });

  group('order', () {
    test('alphabetical by name, ignoring case', () {
      expect(names(apply(range)), [
        'Brick Dust',
        'Gravel',
        'laterite 6 inch',
        'Laterite 8 inch',
        'Sand',
      ]);
    });

    test('same name in different case: exact name, then id', () {
      final dup = [p('b', 'stone'), p('a', 'Stone'), p('c', 'Stone')];
      expect(apply(dup).map((e) => e.id), ['a', 'c', 'b']);
    });

    test('same name: by id, whatever the input order', () {
      final forward = [p('1', 'Sand'), p('2', 'Sand'), p('3', 'Sand')];
      final backward = forward.reversed.toList();
      expect(apply(forward).map((e) => e.id), ['1', '2', '3']);
      expect(apply(backward).map((e) => e.id), ['1', '2', '3']);
    });

    test('the same result for any input order', () {
      expect(names(apply(range.reversed.toList())), names(apply(range)));
    });
  });

  group('the input', () {
    test('is not changed, and the result is a new list', () {
      final input = List<Product>.of(range);
      final before = input.map((e) => e.id).toList();

      final out = apply(input, query: 'a', filter: ProductFilter.active);
      out.clear();

      expect(input.map((e) => e.id), before);
    });

    test('an unfiltered result is a copy too', () {
      final input = List<Product>.of(range);
      final out = apply(input);
      expect(identical(out, input), isFalse);
      expect(input.map((e) => e.id), ['1', '2', '3', '4', '5']);
    });

    test('an empty list stays empty', () {
      expect(apply(const []), isEmpty);
      expect(
        apply(const [], query: 'x', filter: ProductFilter.inactive),
        isEmpty,
      );
    });
  });

  group('the "nothing matches" message', () {
    String msg(String q, ProductFilter f) =>
        ProductFilters.noMatchesMessage(q, f);

    test('names the search when there is one', () {
      expect(msg('zzz', ProductFilter.all), "No products match 'zzz'");
      expect(
        msg(' zzz ', ProductFilter.active),
        "No active products match 'zzz'",
      );
      expect(
        msg('zzz', ProductFilter.inactive),
        "No inactive products match 'zzz'",
      );
    });

    test('names the chip when there is no search', () {
      expect(msg('', ProductFilter.inactive), 'No inactive products');
      expect(msg('  ', ProductFilter.active), 'No active products');
      expect(msg('', ProductFilter.all), 'No products match');
    });
  });
}
