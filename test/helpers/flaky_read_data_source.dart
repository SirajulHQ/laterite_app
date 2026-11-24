import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:laterite_app/core/data/local_data_source.dart';
import 'package:laterite_app/core/data/local_store.dart';
import 'package:laterite_app/core/data/quarry_data_source.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/trucks/model/truck_stats.dart';

/// A [LocalDataSource] whose READS can be made to fail or lag on demand, and
/// which counts how many paged reads were made.
///
/// Writes behave normally, so a test can seed data and make changes through the
/// repository exactly as the app does, then switch the network "off" and pull
/// to refresh. Used by the pull-to-refresh and background-refresh tests.
class FlakyReadDataSource extends LocalDataSource {
  FlakyReadDataSource(super.store);

  /// When true every paged read throws a StateError carrying [pageError].
  bool failPagedReads = false;

  /// When true every total (summary) and balance read throws [summaryError].
  /// Kept separate so a test can tell which of the two reached the user.
  bool failSummaryReads = false;

  /// When true the repository's own full reload ([QuarryRepository.refresh])
  /// fails, as it does when the network is down.
  bool failMasterReads = false;

  String pageError = 'simulated outage';
  String summaryError = 'simulated total outage';
  String masterError = 'simulated reload outage';

  int loadsPageCalls = 0;
  int paymentsPageCalls = 0;
  int expensesPageCalls = 0;
  int ledgerPageCalls = 0;
  int summaryCalls = 0;

  /// The search text of the most recent loads page read.
  String? lastLoadsSearch;

  /// Extra latency for a loads page read, chosen per call by the test from the
  /// 1-based call number. Lets a test make an early request slower than a
  /// later one, so replies arrive out of order.
  Duration? Function(int callNumber)? loadsLatency;

  /// Extra latency for any loads page read at an offset above zero (a
  /// "load more").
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

  /// When set, balance reads (one customer, or all) wait for it before they
  /// answer, so a test can hold a screen in its "loading" state and release it
  /// when it is ready. The answer is computed AFTER the wait.
  Completer<void>? balanceGate;

  /// How many single-customer / all-customer balance reads were made.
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

  /// Called at the start of every export chunk read, with the collection, the
  /// 1-based number of the call (over all collections) and the cursor. A test
  /// uses it to throw (a failure mid-way), to wait (so it can press Cancel
  /// while a read is in flight) or to look at the files written so far.
  Future<void> Function(
    QuarryCollection collection,
    int callNumber,
    ExportCursor? cursor,
  )?
  onExportChunk;
  int exportChunkCalls = 0;

  /// Called at the start of every export row count; may throw.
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

  /// When set, by-id reads wait for it before answering, so a test can hold a
  /// detail screen in its "loading" state.
  Completer<void>? byIdGate;
  int loadByIdCalls = 0;
  int expenseByIdCalls = 0;

  /// Extra latency for a by-id load read, chosen per call from the 1-based
  /// call number. The reply is computed BEFORE the delay, so a slow early call
  /// returns what the row looked like when it STARTED.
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

  /// Extra latency for a daily-summary read, chosen per call from the 1-based
  /// call number. The reply is computed BEFORE the delay, so a slow early call
  /// returns what the data looked like when it STARTED, which is exactly what a
  /// stale reply is.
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
  //
  // The local source does not support these, so the test supplies the rows
  // and can make the reads fail.

  bool failAdminReads = false;
  String adminError = 'simulated admin outage';

  /// Rows as `recently_deleted()` returns them (snake_case).
  List<Map<String, dynamic>> deletedRows = [];

  /// Rows as the audit log read returns them (snake_case).
  List<Map<String, dynamic>> auditRows = [];

  int recentlyDeletedCalls = 0;
  int auditCalls = 0;

  /// Extra latency for an audit page read, chosen per call from the 1-based
  /// call number. The reply is computed BEFORE the delay, so a slow early call
  /// returns what the log looked like when it STARTED.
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
    String? tableName,
    String? actorId,
  }) async {
    final call = ++auditCalls;
    if (failAdminReads) throw StateError(adminError);
    final page = auditRows
        .where(
          (r) =>
              (tableName == null || r['table_name'] == tableName) &&
              (actorId == null || r['actor_id'] == actorId),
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
