import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/core/data/quarry_data_source.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/reports/model/daily_report.dart';
import 'package:quarry_manager/features/reports/model/product_report.dart';
import 'package:quarry_manager/features/reports/model/report_range.dart';
import 'package:quarry_manager/features/trucks/model/truck_period_stats.dart';
import 'package:quarry_manager/features/trucks/model/truck_stats.dart';

/// A [LocalDataSource] test double with controllable read failures and latencies.
class FlakyReadDataSource extends LocalDataSource {
  FlakyReadDataSource(super.store);

  bool failPagedReads = false;
  bool failSummaryReads = false;
  bool failMasterReads = false;

  String pageError = 'simulated outage';
  String summaryError = 'simulated total outage';
  String masterError = 'simulated reload outage';

  int loadsPageCalls = 0;
  int paymentsPageCalls = 0;
  int expensesPageCalls = 0;
  int ledgerPageCalls = 0;
  int summaryCalls = 0;
  int paymentsSummaryCalls = 0;
  Duration? Function(int callNumber)? paymentsSummaryLatency;

  String? lastLoadsSearch;
  Duration? Function(int callNumber)? loadsLatency;
  Duration? laterPageLatency;

  @override
  Future<List<Map<String, dynamic>>> readProducts() async {
    if (failMasterReads) throw StateError(masterError);
    return super.readProducts();
  }

  @override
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
  }) async {
    loadsPageCalls++;
    lastLoadsSearch = searchQuery;
    final delay =
        loadsLatency?.call(loadsPageCalls) ??
        (offset > 0 ? laterPageLatency : null);
    if (delay != null) await Future<void>.delayed(delay);
    if (failPagedReads) throw StateError(pageError);
    return super.readLoadsPage(
      offset: offset,
      limit: limit,
      customerId: customerId,
      productId: productId,
      truckId: truckId,
      paymentStatus: paymentStatus,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
    );
  }

  @override
  Future<List<Map<String, dynamic>>> readPaymentsPage({
    required int offset,
    required int limit,
    String? customerId,
    String? method,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
    List<String>? searchCustomerIds,
  }) async {
    paymentsPageCalls++;
    if (failPagedReads) throw StateError(pageError);
    return super.readPaymentsPage(
      offset: offset,
      limit: limit,
      customerId: customerId,
      method: method,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
      searchCustomerIds: searchCustomerIds,
    );
  }

  @override
  Future<Map<String, dynamic>> readPaymentsSummary({
    String? customerId,
    String? method,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
    List<String>? searchCustomerIds,
  }) async {
    summaryCalls++;
    final call = ++paymentsSummaryCalls;
    final delay = paymentsSummaryLatency?.call(call);
    if (delay != null) await Future<void>.delayed(delay);
    if (failSummaryReads) throw StateError(summaryError);
    return super.readPaymentsSummary(
      customerId: customerId,
      method: method,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
      searchCustomerIds: searchCustomerIds,
    );
  }

  @override
  Future<List<Map<String, dynamic>>> readExpensesPage({
    required int offset,
    required int limit,
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
    String? truckId,
  }) async {
    expensesPageCalls++;
    if (failPagedReads) throw StateError(pageError);
    return super.readExpensesPage(
      offset: offset,
      limit: limit,
      category: category,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
      truckId: truckId,
    );
  }

  @override
  Future<Map<String, dynamic>> readExpensesSummary({
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) async {
    summaryCalls++;
    if (failSummaryReads) throw StateError(summaryError);
    return super.readExpensesSummary(
      category: category,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
    );
  }

  @override
  Future<List<Map<String, dynamic>>> readCustomerLedgerPage({
    required String customerId,
    required int offset,
    required int limit,
    String? type,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async {
    ledgerPageCalls++;
    if (failPagedReads) throw StateError(pageError);
    return super.readCustomerLedgerPage(
      customerId: customerId,
      offset: offset,
      limit: limit,
      type: type,
      dateFrom: dateFrom,
      dateTo: dateTo,
    );
  }

  Completer<void>? balanceGate;
  int balanceCalls = 0;
  int balancesCalls = 0;

  @override
  Future<Map<String, dynamic>?> readCustomerBalance(String customerId) async {
    summaryCalls++;
    balanceCalls++;
    if (failSummaryReads) throw StateError(summaryError);
    final gate = balanceGate;
    if (gate != null) await gate.future;
    if (failSummaryReads) throw StateError(summaryError);
    return super.readCustomerBalance(customerId);
  }

  @override
  Future<List<Map<String, dynamic>>> readCustomerBalances() async {
    summaryCalls++;
    balancesCalls++;
    if (failSummaryReads) throw StateError(summaryError);
    final gate = balanceGate;
    if (gate != null) await gate.future;
    if (failSummaryReads) throw StateError(summaryError);
    return super.readCustomerBalances();
  }

  // ── CSV export reads ─────────────────────────────────────────────────────

  Future<void> Function(
    QuarryCollection collection,
    int callNumber,
    ExportCursor? cursor,
  )?
  onExportChunk;
  int exportChunkCalls = 0;
  Future<void> Function(QuarryCollection collection)? onExportCount;
  int exportCountCalls = 0;

  /// Rows handed out by [readExportChunk] so far, over all collections.
  int exportRowsDelivered = 0;

  @override
  Future<ExportChunk> readExportChunk(
    QuarryCollection collection, {
    ExportCursor? cursor,
    required int limit,
  }) async {
    final call = ++exportChunkCalls;
    await onExportChunk?.call(collection, call, cursor);
    final chunk = await super.readExportChunk(
      collection,
      cursor: cursor,
      limit: limit,
    );
    exportRowsDelivered += chunk.rows.length;
    return chunk;
  }

  @override
  Future<int> countCollection(QuarryCollection collection) async {
    exportCountCalls++;
    await onExportCount?.call(collection);
    return super.countCollection(collection);
  }

  // ── By-id reads (the load, challan and expense detail screens) ──────────

  /// When true the by-id load and expense reads throw [byIdError].
  bool failByIdReads = false;
  String byIdError = 'simulated by-id outage';

  Completer<void>? byIdGate;
  int loadByIdCalls = 0;
  int expenseByIdCalls = 0;
  Duration? Function(int callNumber)? loadByIdLatency;

  @override
  Future<Map<String, dynamic>?> fetchLoad(String id) async {
    final call = ++loadByIdCalls;
    if (failByIdReads) throw StateError(byIdError);
    final gate = byIdGate;
    if (gate != null) await gate.future;
    if (failByIdReads) throw StateError(byIdError);
    final row = await super.fetchLoad(id);
    final delay = loadByIdLatency?.call(call);
    if (delay != null) await Future<void>.delayed(delay);
    return row;
  }

  @override
  Future<Map<String, dynamic>?> readExpense(String id) async {
    expenseByIdCalls++;
    if (failByIdReads) throw StateError(byIdError);
    final gate = byIdGate;
    if (gate != null) await gate.future;
    if (failByIdReads) throw StateError(byIdError);
    return super.readExpense(id);
  }

  /// When true every delete is refused, as the server does for a record it
  /// will not delete.
  bool failDeletes = false;

  @override
  Future<void> softDelete(QuarryCollection collection, String id) async {
    if (failDeletes) throw StateError('simulated delete refusal');
    return super.softDelete(collection, id);
  }

  // ── Truck stats and customer history counts ────────────────────────────

  /// When true the per-truck stats read throws [statsError].
  bool failStatsReads = false;
  String statsError = 'simulated stats outage';

  /// When set, the stats read waits for it before answering, so a test can
  /// hold a screen in its "loading" state.
  Completer<void>? statsGate;
  int truckStatsCalls = 0;

  @override
  Future<List<TruckStats>> readTruckStats() async {
    truckStatsCalls++;
    if (failStatsReads) throw StateError(statsError);
    final gate = statsGate;
    if (gate != null) await gate.future;
    if (failStatsReads) throw StateError(statsError);
    return super.readTruckStats();
  }

  /// When set, truck writes wait for it, so a test can hold a form's save.
  Completer<void>? writeGate;

  /// When true, truck writes throw [truckWriteError], as the server does for
  /// a plate that is already taken.
  bool failTruckWrites = false;
  String truckWriteError = 'simulated truck save failure';

  @override
  Future<void> writeTrucks(List<Map<String, dynamic>> value) async {
    final gate = writeGate;
    if (gate != null) await gate.future;
    if (failTruckWrites) throw StateError(truckWriteError);
    return super.writeTrucks(value);
  }

  /// Month-range truck stats (0048) share the stats knobs above: they fail with
  /// [failStatsReads] and wait on [statsGate]. Counted on their own.
  int truckRangeCalls = 0;

  @override
  Future<List<TruckPeriodStats>> readTruckStatsRange(ReportRange range) async {
    truckRangeCalls++;
    if (failStatsReads) throw StateError(statsError);
    final gate = statsGate;
    if (gate != null) await gate.future;
    if (failStatsReads) throw StateError(statsError);
    return super.readTruckStatsRange(range);
  }

  /// When true the customer history count throws [countError].
  bool failCountReads = false;
  String countError = 'simulated count outage';

  /// When set, the count waits for it before answering.
  Completer<void>? countGate;
  int countCalls = 0;

  @override
  Future<CustomerHistoryCounts> countCustomerHistory(String customerId) async {
    countCalls++;
    if (failCountReads) throw StateError(countError);
    final gate = countGate;
    if (gate != null) await gate.future;
    if (failCountReads) throw StateError(countError);
    return super.countCustomerHistory(customerId);
  }

  // ── Dashboard and Daily Report reads ───────────────────────────────────

  int dailySummaryCalls = 0;
  Duration? Function(int callNumber)? dailySummaryLatency;

  @override
  Future<Map<String, dynamic>?> readDailySummary(String isoDay) async {
    final call = ++dailySummaryCalls;
    if (failSummaryReads) throw StateError(summaryError);
    final snapshot = await super.readDailySummary(isoDay);
    final delay = dailySummaryLatency?.call(call);
    if (delay != null) await Future<void>.delayed(delay);
    return snapshot;
  }

  @override
  Future<List<Map<String, dynamic>>> readProductBreakdown(String isoDay) async {
    if (failSummaryReads) throw StateError(summaryError);
    return super.readProductBreakdown(isoDay);
  }

  // ── Date-range report reads (the Reports screen) ────────────────────────

  bool failReportReads = false;
  String reportError = 'simulated report outage';
  int dailyReportCalls = 0;
  int productReportCalls = 0;
  Duration? Function(int callNumber)? dailyReportLatency;
  Duration? Function(int callNumber)? productReportLatency;

  @override
  Future<DailyReport> readDailyReportRange(ReportRange range) async {
    final call = ++dailyReportCalls;
    if (failReportReads) throw StateError(reportError);
    final delay = dailyReportLatency?.call(call);
    if (delay != null) await Future<void>.delayed(delay);
    if (failReportReads) throw StateError(reportError);
    return super.readDailyReportRange(range);
  }

  @override
  Future<ProductReport> readProductReportRange(ReportRange range) async {
    final call = ++productReportCalls;
    if (failReportReads) throw StateError(reportError);
    final delay = productReportLatency?.call(call);
    if (delay != null) await Future<void>.delayed(delay);
    if (failReportReads) throw StateError(reportError);
    return super.readProductReportRange(range);
  }

  @override
  Future<List<Map<String, dynamic>>> readSalesTrend(int days) async {
    if (failSummaryReads) throw StateError(summaryError);
    return super.readSalesTrend(days);
  }

  @override
  Future<Map<String, dynamic>> readDashboardTotals() async {
    if (failSummaryReads) throw StateError(summaryError);
    return super.readDashboardTotals();
  }

  // ── Recently Deleted and Activity Log (superuser-only reads) ───────────

  bool failAdminReads = false;
  String adminError = 'simulated admin outage';
  List<Map<String, dynamic>> deletedRows = [];
  List<Map<String, dynamic>> auditRows = [];
  int recentlyDeletedCalls = 0;
  int auditCalls = 0;
  Duration? Function(int callNumber)? auditLatency;

  @override
  Future<List<Map<String, dynamic>>> recentlyDeleted() async {
    recentlyDeletedCalls++;
    if (failAdminReads) throw StateError(adminError);
    return List.of(deletedRows);
  }

  @override
  Future<List<Map<String, dynamic>>> readAuditLog({
    required int limit,
    required int offset,
    List<String>? tableNames,
    String? actorId,
    String? action,
    DateTime? from,
    DateTime? to,
  }) async {
    final call = ++auditCalls;
    if (failAdminReads) throw StateError(adminError);
    bool inWindow(Map<String, dynamic> r) {
      final at = DateTime.tryParse(r['created_at'] as String? ?? '');
      if (at == null) return from == null && to == null;
      return (from == null || !at.isBefore(from)) &&
          (to == null || at.isBefore(to));
    }

    final page = auditRows
        .where(
          (r) =>
              (tableNames == null || tableNames.contains(r['table_name'])) &&
              (actorId == null || r['actor_id'] == actorId) &&
              (action == null || r['action'] == action) &&
              inWindow(r),
        )
        .skip(offset)
        .take(limit)
        .toList();
    final delay = auditLatency?.call(call);
    if (delay != null) await Future<void>.delayed(delay);
    return page;
  }
}

/// Builds a writable [QuarryRepository] over a [FlakyReadDataSource], with
/// `shared_preferences` mocked to an in-memory map.
Future<(QuarryRepository, FlakyReadDataSource)> buildFlakyRepository({
  bool canWrite = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  final store = await LocalStore.create();
  final ds = FlakyReadDataSource(store);
  final repo = QuarryRepository(ds, canWrite: canWrite);
  await repo.init();
  return (repo, ds);
}
