import '../../../core/data/quarry_data_source.dart';
import '../../expenses/model/expense.dart';
import '../../loading/model/load_entry.dart';
import '../../payments/model/payment.dart';

/// The columns of the three CSV files that are streamed from the server (loads,
/// payments, expenses) and how one row becomes cells.
///
/// Headers and cells are exactly what the export has always written: the
/// models' own fields, formatted with `toString()` (dates as
/// `toIso8601String()`, enums by `name`). A CSV that an accountant opened
/// before this change must open the same way after it, so a test pins the
/// output byte for byte against what `toCsv` made of the same rows.

const List<String> kLoadsCsvHeaders = [
  'id',
  'challan_number',
  'customer_id',
  'truck_id',
  'product_id',
  'quantity',
  'unit',
  'rate',
  'total_amount',
  'payment_status',
  'payment_method',
  'paid_amount',
  'loaded_at',
];

List<Object?> loadCsvCells(LoadEntry l) => [
  l.id,
  l.challanNumber,
  l.customerId,
  l.truckId,
  l.productId,
  l.quantity,
  l.unit,
  l.rate,
  l.totalAmount,
  l.paymentStatus.name,
  l.paymentMethod.name,
  l.paidAmount,
  l.loadedAt.toIso8601String(),
];

const List<String> kPaymentsCsvHeaders = [
  'id',
  'customer_id',
  'load_id',
  'amount',
  'method',
  'reference',
  'notes',
  'paid_at',
];

List<Object?> paymentCsvCells(Payment p) => [
  p.id,
  p.customerId,
  p.loadId,
  p.amount,
  p.method.name,
  p.reference,
  p.notes,
  p.paidAt.toIso8601String(),
];

const List<String> kExpensesCsvHeaders = [
  'id',
  'category',
  'title',
  'amount',
  'hours',
  'hourly_rate',
  'notes',
  'spent_at',
  'labour_id',
  'ot_hours',
  'quantity',
  'rate',
];

List<Object?> expenseCsvCells(Expense e) => [
  e.id,
  e.category.name,
  e.title,
  e.amount,
  e.hours,
  e.hourlyRate,
  e.notes,
  e.spentAt.toIso8601String(),
  e.labourId,
  e.otHours,
  e.quantity ?? '',
  e.rate ?? '',
];

/// One CSV file the export writes.
sealed class ExportStep {
  const ExportStep({required this.fileName, required this.label});

  /// File name without the timestamp suffix and extension (`loads`).
  final String fileName;

  /// How the step is named to the user ("loads", "payments").
  final String label;
}

/// A small collection that is already in memory, written as one string.
class TextExportStep extends ExportStep {
  const TextExportStep({
    required super.fileName,
    required super.label,
    required this.build,
  });

  final String Function() build;
}

/// A collection that grows with the business, read from the server a chunk at
/// a time and written to the file as it arrives.
class StreamExportStep extends ExportStep {
  const StreamExportStep({
    required super.fileName,
    required super.label,
    required this.collection,
    required this.headers,
    required this.cells,
  });

  final QuarryCollection collection;
  final List<String> headers;

  /// One row, as the camelCase map every paged reader returns, to its cells.
  final List<Object?> Function(Map<String, dynamic> row) cells;
}

/// The three streamed files, in the order they appear in the export.
final StreamExportStep kLoadsExportStep = StreamExportStep(
  fileName: 'loads',
  label: 'loads',
  collection: QuarryCollection.loads,
  headers: kLoadsCsvHeaders,
  cells: (row) => loadCsvCells(LoadEntry.fromJson(row)),
);

final StreamExportStep kPaymentsExportStep = StreamExportStep(
  fileName: 'payments',
  label: 'payments',
  collection: QuarryCollection.payments,
  headers: kPaymentsCsvHeaders,
  cells: (row) => paymentCsvCells(Payment.fromJson(row)),
);

final StreamExportStep kExpensesExportStep = StreamExportStep(
  fileName: 'expenses',
  label: 'expenses',
  collection: QuarryCollection.expenses,
  headers: kExpensesCsvHeaders,
  cells: (row) => expenseCsvCells(Expense.fromJson(row)),
);
