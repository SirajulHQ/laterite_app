import '../../features/trucks/model/truck_stats.dart';
import 'export_chunk.dart';

export 'export_chunk.dart';

/// Abstraction over where the app's data lives.
///
/// [QuarryRepository] talks only to this interface, so the app can switch
/// between local storage (offline-first, current default) and a remote REST
/// API without changing any repository, controller or UI code.
///
/// Collections are exchanged as JSON (`List<Map<String, dynamic>>`) — the same
/// shape the models already produce via `toJson()` / consume via `fromJson()`.
/// This keeps the seam thin and avoids leaking transport concerns upward.
///
/// Three categories of operation:
///   * Collection read/write — products, customers, trucks, loads, payments.
///   * Small scalar values — the first-run seed flag and the challan counter.
///   * Server-authoritative operations — creating a load, recording a
///     payment, soft-deleting a row. These exist because a bulk `writeX` call
///     (the whole in-memory collection, every time) cannot express "this one
///     row needs a server-assigned challan number" or "this row disappeared
///     because it was deleted, not because it never existed." A remote
///     implementation has to treat those as distinct operations; an
///     implementation with no server simply mirrors today's local behaviour.
abstract class QuarryDataSource {
  /// Called once at startup. Lets a remote source open connections or a local
  /// source warm its cache. Safe to be a no-op.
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
  //
  // Each call carries the *entire* current in-memory collection. A source
  // backed by a real database must not upsert it wholesale — see
  // `SupabaseDataSource`, which diffs against what it last saw and sends only
  // the rows that actually changed, never implying a delete from a row's
  // absence (deletes go through [softDelete] explicitly; see its doc comment
  // for why inferring one from a shorter list is unsafe for cascading
  // entities).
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

  /// True once the legacy demo/seed data has been cleared from this install.
  /// Lets the app purge stale sample records exactly once without touching any
  /// real data the user enters afterward.
  Future<bool> getDemoPurged();
  Future<void> setDemoPurged(bool value);

  Future<int> getChallanSeq();
  Future<void> setChallanSeq(int value);

  // ── Server-authoritative write operations ──────────────────────────────

  /// Creates a load. A local source mints the id and challan number itself
  /// (today's behaviour, unchanged); a remote source calls the atomic
  /// `create_load` RPC, which allocates the challan number, freezes rate and
  /// unit, and records money collected at loading — the caller must never
  /// send `challanNumber` in [input]. Returns the created row exactly as the
  /// source of truth has it (local storage or the server).
  Future<Map<String, dynamic>> createLoad(Map<String, dynamic> input);

  /// Records a payment. Returns the created row. The caller must re-read the
  /// affected load afterwards (see [fetchLoad]) rather than compute its
  /// payment status locally — a remote source has already synced that
  /// server-side inside the `record_payment` RPC.
  Future<Map<String, dynamic>> recordPayment(Map<String, dynamic> input);

  /// Re-reads a single load by id, reflecting whatever the source of truth
  /// currently holds for it (including a just-synced payment status for a
  /// remote source). Null if it no longer exists or is not visible to the
  /// caller.
  Future<Map<String, dynamic>?> fetchLoad(String id);

  /// Adds a salary-history entry directly against a labour (not mirrored from
  /// an expense). Returns the created row.
  Future<Map<String, dynamic>> recordLabourPayment(Map<String, dynamic> input);

  /// Removes one salary-history entry. Must fail loudly — never silently do
  /// nothing — if the entry is mirrored from a salary expense; the caller
  /// should be told to delete the expense instead.
  Future<void> deleteLabourPayment(String labourId, String paymentId);

  // ── Phase 3B: recently deleted, restore, audit log ──────────────────────

  /// Rows soft-deleted within the retention window, across every entity —
  /// one call, pre-formatted server-side (label/detail/who/when), backing
  /// the Recently Deleted screen. Each raw row's `entity` key names the
  /// entity to pass to [restore]. Superuser-only; a local/offline source has
  /// no soft-delete retention of its own (its [softDelete] is a real,
  /// immediate removal — see `LocalDataSource`), so it returns an empty list
  /// rather than fabricate one.
  Future<List<Map<String, dynamic>>> recentlyDeleted();

  /// Restores a single row previously returned by [recentlyDeleted].
  /// [entity] is that row's `entity` value (singular: `product`, `customer`,
  /// `truck`, `labour`, `load`, `payment`, `expense`, `salary_payment`), not
  /// the plural table name. The server decides success or refusal (outside
  /// the 30-day window, a load still deleted under a payment, a salary
  /// payment mirrored from an expense, ...) and that refusal's own message is
  /// what the caller should show — see `SupabaseDataSource._throwRpcError`.
  /// Cascades (a restored load's payments, a restored labour's salary
  /// history) are the server's responsibility, not this method's — the
  /// caller is expected to refetch collections afterwards rather than infer
  /// what changed. A local/offline source never has anything to restore (see
  /// [recentlyDeleted]) and throws [UnsupportedError] if called anyway.
  Future<void> restore(String entity, String id);

  /// A page of the quarry's audit log, newest first. [tableName]/[actorId]
  /// filter server-side when given (cheap — both are indexed/narrow
  /// equality filters), never client-side on a full scan. Superuser-only. A
  /// local/offline source keeps no audit trail and returns an empty list.
  Future<List<Map<String, dynamic>>> readAuditLog({
    required int limit,
    required int offset,
    String? tableName,
    String? actorId,
  });

  /// Soft-deletes a single row from [collection].
  ///
  /// This is a dedicated operation rather than something inferred from a
  /// shrinking `writeX` list on purpose. Several entities cascade on delete
  /// (a load's linked payments, a labour's salary history, a salary expense's
  /// mirrored payment) — a remote source handles every cascade in one atomic
  /// RPC call, server-side. If deletion were instead inferred by comparing
  /// list lengths, the repository's own in-memory cascade cleanup (it already
  /// removes a deleted load's payments from `_payments`) would make those
  /// rows "disappear" from the next bulk write too, and the data source would
  /// try to soft-delete them a second time — which the server correctly
  /// refuses (an already-deleted row), surfacing as a confusing error for what
  /// should have been one successful delete.
  ///
  /// Must never be a silent no-op: an implementation with no soft-delete
  /// concept of its own (there is none today) must either perform the
  /// equivalent real removal or throw a clear, caught exception — never
  /// pretend to succeed while leaving the row untouched.
  Future<void> softDelete(QuarryCollection collection, String id);

  // ── Phase 5F: server-side aggregate reads ────────────────────────────────
  //
  // These return totals computed by the server (views/RPCs for a remote source,
  // or the same computation from local data for a local source) so that the UI
  // never depends on the full in-memory lists for derived values. Called by
  // QuarryRepository wrappers; the UI uses those wrappers via FutureBuilder.

  /// One row from `v_daily_summary` for [isoDay] (e.g. '2026-11-14'), or null
  /// if there was no activity that day (read as zeros).
  Future<Map<String, dynamic>?> readDailySummary(String isoDay);

  /// Rows from `v_product_daily_breakdown` for [isoDay].
  Future<List<Map<String, dynamic>>> readProductBreakdown(String isoDay);

  /// Rows from the `sales_trend(p_days)` RPC: `[{day, total}, ...]` oldest
  /// first, zero-filled.
  Future<List<Map<String, dynamic>>> readSalesTrend(int days);

  /// Single-row result from the `quarry_dashboard()` RPC:
  /// `{total_outstanding, total_expenses, total_labour_pay, total_loads,
  /// total_sales, overdue_customers}`. The first five keys are unchanged since
  /// migration 0019; `overdue_customers` (customers owing more than 0.5) was
  /// added last by migration 0026.
  Future<Map<String, dynamic>> readDashboardTotals();

  /// All rows from `v_customer_balances` for the caller's quarry:
  /// `[{customer_id, name, outstanding, total_billed, total_collected, ...}, ...]`.
  Future<List<Map<String, dynamic>>> readCustomerBalances();

  // ── Phase 5F: server-side paged reads ────────────────────────────────────

  /// A page of live loads, newest first (loaded_at desc, id desc), with
  /// optional server-side filters. Returns [limit]+1 rows so the caller can
  /// detect end-of-list without a separate count query: if fewer than
  /// [limit]+1 rows are returned, there are no more pages. The caller keeps
  /// only the first [limit] rows and sets `hasMore = false`.
  ///
  /// [offset] is the number of rows already loaded (used for offset paging).
  /// All filter params are optional; omitting one means "no filter on that
  /// column".
  ///
  /// [searchQuery] is matched case-insensitively against challan_number and
  /// driver_name server-side (ILIKE '%query%'). Customer/product name search
  /// is resolved to IDs by the caller (in-memory master data) and passed as
  /// [customerId]/[productId]. Truck number search is done the same way (the
  /// caller resolves truck IDs from the in-memory truck list).
  ///
  /// [truckId] narrows to one truck's loads (a plain equality on `truck_id`).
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

  /// A page of live payments, newest first (paid_at desc, id desc), with
  /// optional server-side filters. Same contract as [readLoadsPage]: returns
  /// [limit]+1 rows so the caller can detect end-of-list without a count
  /// query, and the caller keeps only the first [limit].
  ///
  /// [dateFrom] and [dateTo] are *inclusive days*, not instants: the
  /// implementation turns them into the half-open window
  /// `[start of dateFrom, start of the day after dateTo)` so a payment at
  /// 23:50 IST on [dateTo] is still inside the range.
  ///
  /// The text search is the union of two predicates, both evaluated on the
  /// server over every row:
  ///   * [searchQuery] matched case-insensitively against `notes`
  ///   * [searchCustomerIds] — ids of customers whose name matched the same
  ///     query, resolved by the caller against its full-load customer list
  ///     because the name lives on another table
  /// Passing one without the other is fine; passing neither means no text
  /// filter at all.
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

  /// `{total_amount, total_count}` over *every* live payment matching the same
  /// filters [readPaymentsPage] would apply — not just the rows loaded so far.
  ///
  /// This is what the Payments screen's "Total collected" card reads, so the
  /// card stays a true total at any scroll position. The parameters mirror
  /// [readPaymentsPage] exactly (minus paging) on purpose: list and total must
  /// never be able to disagree about which rows they are describing.
  Future<Map<String, dynamic>> readPaymentsSummary({
    String? customerId,
    String? method,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
    List<String>? searchCustomerIds,
  });

  /// A page of live expenses, newest first (spent_at desc, id desc), with
  /// optional server-side filters. Same contract as [readPaymentsPage]: returns
  /// [limit]+1 rows so the caller can detect end-of-list without a count
  /// query, and the caller keeps only the first [limit].
  ///
  /// [category] is an `ExpenseCategory` name (all eight, including `padhaar`).
  /// [dateFrom] and [dateTo] are *inclusive days*, turned into the half-open
  /// window `[start of dateFrom, start of the day after dateTo)`.
  /// [searchQuery] is matched case-insensitively against `title` and `notes`
  /// (for a salary expense `title` is the labour's name).
  Future<List<Map<String, dynamic>>> readExpensesPage({
    required int offset,
    required int limit,
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  });

  /// `{total_amount, total_count}` over *every* live expense matching the same
  /// filters [readExpensesPage] would apply. The total is the sum of
  /// `expenses.amount`, the column the dashboard and reports sum too (for
  /// Padhaar that is already quantity x rate). The parameters mirror
  /// [readExpensesPage] exactly, minus paging, so list and total cannot
  /// describe different rows.
  Future<Map<String, dynamic>> readExpensesSummary({
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  });

  /// A page of one customer's merged ledger (live loads and payments), newest
  /// first, each entry carrying the customer's running balance after it.
  /// Same contract as the other paged reads: returns [limit]+1 rows so the
  /// caller can detect end-of-list, and the caller keeps only the first
  /// [limit].
  ///
  /// The order is `entry_at desc`, then [kLedgerTypeRank], then `id desc`: a
  /// total order, so no row can be skipped or repeated across a page boundary.
  ///
  /// [type] is `'load'`, `'payment'`, or null for both. [dateFrom] and
  /// [dateTo] are *inclusive days*, turned into the half-open window
  /// `[start of dateFrom, start of the day after dateTo)`.
  ///
  /// `balanceAfter` is computed over the *whole, unfiltered* ledger, so it is
  /// the customer's real balance after that entry whichever filter or page is
  /// showing. An unknown, deleted or other-quarry customer returns no rows.
  ///
  /// Rows are camelCase maps (see `SupabaseRowMapper.ledgerEntryFromRow`).
  Future<List<Map<String, dynamic>>> readCustomerLedgerPage({
    required String customerId,
    required int offset,
    required int limit,
    String? type,
    DateTime? dateFrom,
    DateTime? dateTo,
  });

  /// The `v_customer_balances` row for [customerId]
  /// (`customer_id, outstanding, total_billed, total_collected,
  /// opening_balance, ...`), or null if the customer is not visible. Read
  /// straight from the server view rather than by fetching every customer, so
  /// the header balance on the customer screen always matches the customers
  /// list.
  Future<Map<String, dynamic>?> readCustomerBalance(String customerId);

  // ── Batch F step 7: reads that replace the full in-memory lists ──────────
  //
  // Added alongside the existing reads; nothing in the UI calls them yet.

  /// Every row of `v_truck_stats`: live-load count and total sales per truck.
  /// A truck with no loads has no row, which means 0 loads and 0 sales; see
  /// [TruckStats.forTruck].
  Future<List<TruckStats>> readTruckStats();

  /// One expense by id, in the same camelCase shape as [readExpensesPage]
  /// rows, or null when there is no live expense with that id (never
  /// existed, soft-deleted, or another quarry's). Null is an answer, not an
  /// error. A load by id is [fetchLoad].
  Future<Map<String, dynamic>?> readExpense(String id);

  /// Exact numbers of live loads and live payments for one customer. A
  /// remote source counts on the server and transfers no rows. A failure
  /// throws; it is never reported as zero.
  Future<CustomerHistoryCounts> countCustomerHistory(String customerId);

  /// One chunk of [collection] (loads, payments or expenses only) for the CSV
  /// export, using KEYSET paging: newest first by the collection's date column
  /// then id, starting after [cursor] (null for the first chunk). Unlike
  /// offset paging, a row saved or deleted while the export runs cannot shift
  /// later chunks, so no row is skipped or repeated. Returns up to [limit]
  /// rows and the cursor of the next chunk, null on the last one. Throws
  /// [ArgumentError] for any other collection.
  Future<ExportChunk> readExportChunk(
    QuarryCollection collection, {
    ExportCursor? cursor,
    required int limit,
  });

  /// The exact number of live rows in [collection] (loads, payments or
  /// expenses only), for the export's progress bar. A remote source counts on
  /// the server with a head-only request and transfers no rows. Throws
  /// [ArgumentError] for any other collection; a failure throws, it is never
  /// reported as zero.
  Future<int> countCollection(QuarryCollection collection);
}

/// Result of [QuarryDataSource.countCustomerHistory].
class CustomerHistoryCounts {
  const CustomerHistoryCounts({required this.loads, required this.payments});

  /// Live loads billed to the customer.
  final int loads;

  /// Live payments received from the customer.
  final int payments;

  /// True when the customer has any live load or payment.
  bool get hasHistory => loads > 0 || payments > 0;
}

/// How two ledger entries that share the exact same instant are ordered
/// against each other: a lower rank is listed ABOVE a higher one (the ledger is
/// newest-first).
///
/// A load and a payment can share an instant: `create_load` stamps the payment
/// it records at the weighbridge with the load's own `loaded_at`. For such a
/// pair to read in the order things really happened (billed, then paid) the
/// PAYMENT must be listed above the LOAD, hence payment = 0, load = 1.
/// Ordering by the type's name would be alphabetical and put the load above its
/// own payment, which reads as money arriving before the bill.
///
/// This must stay identical to the `type_rank` literals in
/// `customer_ledger()` (migration 0024); LocalDataSource and the test doubles
/// sort with it, and the security suite checks the server against it.
const Map<String, int> kLedgerTypeRank = {'payment': 0, 'load': 1};

/// Identifies each collection for sources that key on a name (e.g. local
/// storage or REST paths). Kept here so local and remote implementations agree.
enum QuarryCollection {
  products('products'),
  customers('customers'),
  trucks('trucks'),
  loads('loads'),
  payments('payments'),
  expenses('expenses'),
  labour('labour');

  const QuarryCollection(this.key);

  /// Storage key (local) / table name (remote).
  final String key;
}
