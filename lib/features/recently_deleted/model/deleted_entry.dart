/// A soft-deleted record returned by `recently_deleted()`.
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
  final String label;
  final String detail;
  final DateTime deletedAt;
  final String? deletedBy;
  final String? deletedByName;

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
