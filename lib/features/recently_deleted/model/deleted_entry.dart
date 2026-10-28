/// One row from the `recently_deleted()` RPC (docs/backend.md §6/§15):
/// a single soft-deleted record, across any of the 8 entities, already
/// formatted server-side for display.
///
/// [entity] is the exact suffix of the matching `restore_<entity>` function
/// (`product`, `customer`, `truck`, `labour`, `load`, `payment`, `expense`,
/// `salary_payment`) — singular, not the plural table name — so the UI can
/// call `restore(entity, recordId)` without a lookup table of its own.
class DeletedEntry {
  const DeletedEntry({
    required this.entity,
    required this.tbl,
    required this.recordId,
    required this.label,
    required this.detail,
    required this.deletedAt,
    required this.deletedBy,
    required this.deletedByName,
  });

  final String entity;
  final String tbl;
  final String recordId;

  /// Short primary display line — product name, truck number, challan
  /// number for a load, labour/customer name for a salary payment, etc.
  /// Already resolved server-side.
  final String label;

  /// Short secondary display line (unit/rate, driver, customer · amount,
  /// category · amount, ...). Already resolved server-side.
  final String detail;

  final DateTime deletedAt;
  final String? deletedBy;

  /// Resolved server-side (profiles RLS only exposes the caller's own row,
  /// so the client could never do this join itself). Null if the row that
  /// did the deleting no longer exists.
  final String? deletedByName;

  /// A human label for [entity], for grouping/filtering — "Load", "Payment",
  /// "Customer", "Truck", "Product", "Expense", "Labour", "Salary payment".
  String get entityLabel => switch (entity) {
    'product' => 'Product',
    'customer' => 'Customer',
    'truck' => 'Truck',
    'labour' => 'Labour',
    'load' => 'Load',
    'payment' => 'Payment',
    'expense' => 'Expense',
    'salary_payment' => 'Salary payment',
    _ => entity,
  };

  /// Parses one row exactly as `recently_deleted()` returns it — raw
  /// Postgres column names (`record_id`, `deleted_at`, `deleted_by`,
  /// `deleted_by_name`), never round-tripped through local storage, so this
  /// reads snake_case directly rather than going through the app's usual
  /// camelCase model convention.
  factory DeletedEntry.fromRow(Map<String, dynamic> row) {
    return DeletedEntry(
      entity: row['entity'] as String? ?? '',
      tbl: row['tbl'] as String? ?? '',
      recordId: row['record_id'] as String? ?? '',
      label: row['label'] as String? ?? '',
      detail: row['detail'] as String? ?? '',
      deletedAt:
          DateTime.tryParse(row['deleted_at'] as String? ?? '') ??
          DateTime.now(),
      deletedBy: row['deleted_by'] as String?,
      deletedByName: row['deleted_by_name'] as String?,
    );
  }
}
