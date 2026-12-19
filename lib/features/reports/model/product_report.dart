/// Parsed result of `public.product_report_range(p_from, p_to)` (0033, 0045): one row
/// per product over the range, largest amount first. A product with no live
/// loads in the range has no row, so an empty list is a valid, complete answer.
library;

import 'report_numbers.dart';

/// One product's totals over the range. The product's name is not carried here;
/// the screen resolves it from the repository's master data by [productId].
class ProductReportRow {
  const ProductReportRow({
    required this.productId,
    required this.loads,
    required this.quantity,
    required this.amount,
    this.quantityUnit = '',
  });

  final String productId;
  final int loads;
  final double quantity;
  final double amount;

  /// Frozen unit used by the loads in this range. `mixed` means the product
  /// was sold using more than one unit; empty keeps compatibility with rows
  /// returned before migration 0045.
  final String quantityUnit;

  factory ProductReportRow.fromRow(Map<String, dynamic> row) =>
      ProductReportRow(
        productId: (row['product_id'] as String?) ?? '',
        loads: reportInt(row['loads']),
        quantity: reportNum(row['quantity']),
        amount: reportNum(row['amount']),
        quantityUnit: (row['quantity_unit'] as String?) ?? '',
      );
}

/// The ordered product rows for a range (may be empty).
class ProductReport {
  const ProductReport({required this.rows});

  final List<ProductReportRow> rows;

  factory ProductReport.fromRows(List<Map<String, dynamic>> rows) =>
      ProductReport(
        rows: List.unmodifiable(rows.map(ProductReportRow.fromRow)),
      );
}
