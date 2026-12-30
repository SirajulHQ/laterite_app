import '../../features/reports/model/daily_report.dart';
import '../../features/reports/model/product_report.dart';
import '../../features/reports/model/report_range.dart';
import '../../features/trucks/model/truck_period_stats.dart';
import '../../features/trucks/model/truck_stats.dart';
import 'export_chunk.dart';

export 'export_chunk.dart';

/// Abstraction over where the app's data lives (local storage or Supabase).
abstract class QuarryDataSource {
  Future<void> initialize() async {}

  // ── Collection reads ────────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> readProducts();
  Future<List<Map<String, dynamic>>> readCustomers();
  Future<List<Map<String, dynamic>>> readTrucks();
  Future<List<Map<String, dynamic>>> readLoads();
  Future<List<Map<String, dynamic>>> readPayments();
  Future<List<Map<String, dynamic>>> readExpenses();
  Future<List<Map<String, dynamic>>> readLabour();

  // ── Collection writes ───────────────────────────────────────────────────
  Future<void> writeProducts(List<Map<String, dynamic>> value);
  Future<void> writeCustomers(List<Map<String, dynamic>> value);
  Future<void> writeTrucks(List<Map<String, dynamic>> value);
  Future<void> writeLoads(List<Map<String, dynamic>> value);
  Future<void> writePayments(List<Map<String, dynamic>> value);
  Future<void> writeExpenses(List<Map<String, dynamic>> value);
  Future<void> writeLabour(List<Map<String, dynamic>> value);

  // ── Scalar key/value ─────────────────────────────────────────────────────
  Future<bool> getSeeded();
  Future<void> setSeeded(bool value);

  Future<bool> getDemoPurged();
  Future<void> setDemoPurged(bool value);

  Future<int> getChallanSeq();
  Future<void> setChallanSeq(int value);

  // ── Server-authoritative write operations ──────────────────────────────

  Future<Map<String, dynamic>> createLoad(Map<String, dynamic> input);

  Future<Map<String, dynamic>> recordPayment(Map<String, dynamic> input);

  /// Soft-deletes one payment and returns the deleted payment row (app shape),
  /// whose `loadId` tells the caller which load the server just re-synced.
  /// Throws `StateError` with the server's message when the payment is missing
  /// or already deleted.
  Future<Map<String, dynamic>> softDeletePayment(String id);

  Future<Map<String, dynamic>?> fetchLoad(String id);

  /// Updates one load by `row['id']` and returns the updated row (app
  /// camelCase shape). Only the eight editable columns are sent. Identity,
  /// labour assignment, dispatcher snapshot and payment fields stay fixed.
  /// The server does not re-derive paid amount or payment status on a direct
  /// edit, so the returned row is the truth. Throws `StateError('This load no
  /// longer exists')` when no row comes back (missing or soft-deleted).
  Future<Map<String, dynamic>> updateLoad(Map<String, dynamic> row);

  Future<Map<String, dynamic>> recordLabourPayment(Map<String, dynamic> input);

  Future<void> deleteLabourPayment(String labourId, String paymentId);

  // ── Labour payroll (migration 0050) ────────────────────────────────────

  /// Saves one reviewed worker through `save_labour_worker` and returns the
  /// authoritative worker in app/camelCase shape.
  Future<Map<String, dynamic>> saveLabourWorker(Map<String, dynamic> input);

  Future<List<Map<String, dynamic>>> readLabourPayrollSummary(String asOf);

  Future<List<Map<String, dynamic>>> readLabourAttendanceMonth({
    required String labourId,
    required String month,
  });

  /// Returns at most [limit] + 1 rows for caller-side page detection.
  Future<List<Map<String, dynamic>>> readLabourWageLedgerPage({
    required String labourId,
    required String asOf,
    required int offset,
    required int limit,
  });

  Future<Map<String, dynamic>> countLabourHistory(String labourId);

  /// A null [status] clears the live attendance row. The server answers null
  /// for a clear whether or not a row existed.
  Future<Map<String, dynamic>?> setLabourAttendance({
    required String labourId,
    required String date,
    required String? status,
  });

  Future<Map<String, dynamic>> logLabourOvertime(Map<String, dynamic> input);

  Future<Map<String, dynamic>> deleteLabourOvertime(String id);

  Future<Map<String, dynamic>> restoreLabourOvertime(String id);

  Future<Map<String, dynamic>> recordLabourAdvance(Map<String, dynamic> input);

  Future<Map<String, dynamic>> deleteLabourAdvance(String id);

  Future<Map<String, dynamic>> restoreLabourAdvance(String id);

  Future<Map<String, dynamic>> payLabourWages(Map<String, dynamic> input);

  /// Live salary payments for one worker, newest first, with [limit] + 1 rows.
  Future<List<Map<String, dynamic>>> readSalaryPaymentsPage({
    required String labourId,
    required int offset,
    required int limit,
  });

  // ── Recently deleted, restore, audit log ───────────────────────────────

  Future<List<Map<String, dynamic>>> recentlyDeleted();

  Future<void> restore(String entity, String id);

  /// One page of the audit trail, newest first. [tableNames] limits it to
  /// those tables, [action] to one `audit_action` value, and [from] (inclusive)
  /// / [to] (exclusive) to a window of UTC instants. All filters run on the
  /// server, so paging stays exact.
  Future<List<Map<String, dynamic>>> readAuditLog({
    required int limit,
    required int offset,
    List<String>? tableNames,
    String? actorId,
    String? action,
    DateTime? from,
    DateTime? to,
  });

  Future<void> softDelete(QuarryCollection collection, String id);

  // ── Aggregate reads ────────────────────────────────────────────────────

  Future<Map<String, dynamic>?> readDailySummary(String isoDay);

  Future<List<Map<String, dynamic>>> readProductBreakdown(String isoDay);

  Future<List<Map<String, dynamic>>> readSalesTrend(int days);

  Future<Map<String, dynamic>> readDashboardTotals();

  Future<List<Map<String, dynamic>>> readCustomerBalances();

  /// Per-day report with a total row over [range] (see migration 0033).
  /// Refuses an invalid range with the server's `22023` message.
  Future<DailyReport> readDailyReportRange(ReportRange range);

  /// Per-product report over [range] (see migration 0033). Same range rules.
  Future<ProductReport> readProductReportRange(ReportRange range);

  // ── Paged reads ────────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> readLoadsPage({
    required int offset,
    required int limit,
    String? customerId,
    String? productId,
    String? truckId,
    String? paymentStatus,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  });

  Future<Map<String, dynamic>> readLoadsSummary({
    String? customerId,
    String? productId,
    String? truckId,
    String? paymentStatus,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  });

  /// Live credit/partial loads for one customer, newest first. Returns at most
  /// [limit] + 1 rows so a picker can detect another page.
  Future<List<Map<String, dynamic>>> readUnpaidLoadsPage({
    required String customerId,
    required int offset,
    required int limit,
  });

  Future<List<Map<String, dynamic>>> readLoadPaymentsPage({
    required String loadId,
    required int offset,
    required int limit,
  });

  Future<List<Map<String, dynamic>>> readPaymentsPage({
    required int offset,
    required int limit,
    String? customerId,
    String? method,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
    List<String>? searchCustomerIds,
  });

  Future<Map<String, dynamic>> readPaymentsSummary({
    String? customerId,
    String? method,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
    List<String>? searchCustomerIds,
  });

  /// [truckId] narrows to expenses linked to that truck (migration 0047).
  Future<List<Map<String, dynamic>>> readExpensesPage({
    required int offset,
    required int limit,
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
    String? truckId,
  });

  Future<Map<String, dynamic>> readExpensesSummary({
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  });

  Future<List<Map<String, dynamic>>> readCustomerLedgerPage({
    required String customerId,
    required int offset,
    required int limit,
    String? type,
    DateTime? dateFrom,
    DateTime? dateTo,
  });

  Future<Map<String, dynamic>?> readCustomerBalance(String customerId);

  Future<List<TruckStats>> readTruckStats();

  /// Per-truck trips, earnings and linked expenses over [range] (IST days, at
  /// most 31), from `truck_stats_range` (migration 0048). A truck with nothing
  /// in the range has no row.
  Future<List<TruckPeriodStats>> readTruckStatsRange(ReportRange range);

  Future<Map<String, dynamic>?> readExpense(String id);

  // ── Per-row expense writes ─────────────────────────────────────────────

  /// Inserts one expense and returns the inserted row (app camelCase shape).
  /// The data source adds `quarry_id` itself, like the bulk writes do.
  Future<Map<String, dynamic>> insertExpense(Map<String, dynamic> row);

  /// Updates one expense by `row['id']` and returns the updated row.
  /// Throws `StateError('This expense no longer exists')` when no row comes
  /// back (the expense is missing or soft-deleted).
  Future<Map<String, dynamic>> updateExpense(Map<String, dynamic> row);

  // ── Expense bill photos ────────────────────────────────────────────────

  /// Uploads the photo at [devicePath] for [expenseId] and returns the stored
  /// path to save in `billImagePath`. Returns null when the file is no longer
  /// on this phone (an old row whose photo lives on another device).
  Future<String?> uploadBillImage({
    required String expenseId,
    required String devicePath,
  });

  /// A URL to show the stored photo at [storedPath]. Short-lived for Supabase
  /// (a signed URL); the stored path itself for the local data source.
  Future<String> billImageUrl(String storedPath);

  /// Removes a stored photo. Callers treat failures as best effort.
  Future<void> removeBillImage(String storedPath);

  Future<CustomerHistoryCounts> countCustomerHistory(String customerId);

  Future<ExportChunk> readExportChunk(
    QuarryCollection collection, {
    ExportCursor? cursor,
    required int limit,
  });

  Future<int> countCollection(QuarryCollection collection);
}

class CustomerHistoryCounts {
  const CustomerHistoryCounts({required this.loads, required this.payments});

  final int loads;
  final int payments;

  bool get hasHistory => loads > 0 || payments > 0;
}

/// Tie-breaker rank for ledger entries sharing an exact timestamp (payment before load).
const Map<String, int> kLedgerTypeRank = {'payment': 0, 'load': 1};

enum QuarryCollection {
  products('products'),
  customers('customers'),
  trucks('trucks'),
  loads('loads'),
  payments('payments'),
  expenses('expenses'),
  labour('labour');

  const QuarryCollection(this.key);

  final String key;
}
