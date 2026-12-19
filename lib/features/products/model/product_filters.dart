import '../../../core/utils/list_filter.dart';
import 'product.dart';

/// The status chips on the Products screen.
enum ProductFilter { all, active, inactive }

/// What the Products list shows: search, status filter and order, as pure
/// functions of the data so they can be tested without a screen.
abstract final class ProductFilters {
  /// * Search: [query] (trimmed, case-insensitive) against the product name
  ///   and its category label. An empty or all-whitespace query matches
  ///   everything.
  /// * [ProductFilter.active] / [ProductFilter.inactive]: by `Product.active`.
  /// * Order: by name, case-insensitive. Ties fall back to the exact name and
  ///   then the id, so the order never depends on the input order.
  ///
  /// Returns a new list; [products] is not changed.
  static List<Product> apply({
    required List<Product> products,
    required String query,
    required ProductFilter filter,
  }) {
    final result = products.where((p) {
      if (!matchesQuery(query, [p.name, p.category?.label])) return false;
      return switch (filter) {
        ProductFilter.all => true,
        ProductFilter.active => p.active,
        ProductFilter.inactive => !p.active,
      };
    }).toList();
    result.sort(_byName);
    return result;
  }

  /// What to tell the user when [query] and [filter] hide every product.
  static String noMatchesMessage(String query, ProductFilter filter) {
    final q = query.trim();
    if (q.isEmpty) {
      return switch (filter) {
        ProductFilter.inactive => 'No inactive products',
        ProductFilter.active => 'No active products',
        ProductFilter.all => 'No products match',
      };
    }
    return switch (filter) {
      ProductFilter.all => "No products match '$q'",
      ProductFilter.active => "No active products match '$q'",
      ProductFilter.inactive => "No inactive products match '$q'",
    };
  }

  static int _byName(Product a, Product b) {
    final byLower = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (byLower != 0) return byLower;
    final byExact = a.name.compareTo(b.name);
    return byExact != 0 ? byExact : a.id.compareTo(b.id);
  }
}
