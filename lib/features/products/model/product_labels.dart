import '../../../core/enums/enums.dart';
import '../../../core/utils/formatters.dart';
import '../../reports/model/product_report.dart';
import 'product.dart';

/// Text shown on the Products list, as pure functions so it can be tested
/// without a screen.
abstract final class ProductLabels {
  /// The app bar count: "4 items" / "1 item", or "2 of 4" while a search hides
  /// some products.
  static String count({required int shown, required int total}) {
    if (shown != total) return '$shown of $total';
    return total == 1 ? '1 item' : '$total items';
  }

  /// "₹900 / tonne", keeping paise when the rate has them.
  static String rate(Product product) =>
      '${Fmt.moneyExact(product.defaultRate)} / ${product.unit.singular}';

  /// The quantity sold this month (IST), from the month's product report.
  ///
  /// [report] is null while it loads ("…") or if it could not be read ("—"
  /// when [failed]). A product with no loads this month has no report row and
  /// reads as zero in its current unit. If historical loads used more than one
  /// frozen unit, the load count is shown instead of adding unlike quantities.
  static String soldThisMonth(
    Product product,
    ProductReport? report, {
    required bool failed,
  }) {
    if (report == null) return 'Sold this month: ${failed ? '—' : '…'}';
    final stale = failed ? ' · stale' : '';

    ProductReportRow? matched;
    for (final row in report.rows) {
      if (row.productId == product.id) {
        matched = row;
        break;
      }
    }
    if (matched == null) {
      return 'Sold this month: 0 ${product.unit.plural}$stale';
    }
    if (matched.quantityUnit == 'mixed') {
      final loadWord = matched.loads == 1 ? 'load' : 'loads';
      return 'Sold this month: ${matched.loads} $loadWord · mixed units$stale';
    }

    final unit = matched.quantityUnit.isEmpty
        ? product.unit
        : MeasurementUnit.fromName(matched.quantityUnit);
    return 'Sold this month: ${Fmt.qty(matched.quantity)} '
        '${unit.noun(matched.quantity)}$stale';
  }
}
