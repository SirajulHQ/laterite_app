import '../../features/trucks/model/truck_stats.dart';
import '../network/api_client.dart';
import 'quarry_data_source.dart';

/// REST-backed [QuarryDataSource]. Wired but INACTIVE until the backend is
/// ready and `ApiConfig.useRemoteApi` is flipped to `true`.
///
/// ── How to activate when the API exists ──────────────────────────────────
///   1. Confirm the endpoint paths below match the real backend routes.
///   2. Adjust [_extractList] if the server wraps lists (e.g. `{ "data": [] }`).
///   3. Set `ApiConfig.useRemoteApi = true` and point `ApiConfig.baseUrl` at
///      the server.
///
/// The repository serializes/deserializes with the models' `toJson` /
/// `fromJson`, so this layer only moves JSON in and out — it does not need to
/// know the model classes.
class RemoteDataSource implements QuarryDataSource {
  RemoteDataSource(this._api);

  final ApiClient _api;

  // Endpoint paths — adjust to match the real backend when available.
  static const _products = '/products';
  static const _customers = '/customers';
  static const _trucks = '/trucks';
  static const _loads = '/loads';
  static const _payments = '/payments';
  static const _expenses = '/expenses';
  static const _labour = '/labour';

  @override
  Future<void> initialize() async {}

  /// Normalizes a list response. Supports both a bare JSON array and the common
  /// `{ "status": "success", "data": [ ... ] }` envelope. Adjust the wrapper
  /// key here if the backend uses a different one.
  List<Map<String, dynamic>> _extractList(dynamic decoded) {
    final raw = decoded is Map<String, dynamic>
        ? (decoded['data'] ?? decoded['items'] ?? const [])
        : decoded;
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<List<Map<String, dynamic>>> _readCollection(String path) async {
    final decoded = await _api.get(path);
    return _extractList(decoded);
  }

  /// Replaces the whole collection on the server.
  ///
  /// NOTE: A real REST API usually mutates single resources (POST/PUT/DELETE by
  /// id) rather than accepting a full-collection overwrite. When the endpoints
  /// are finalized, prefer per-item calls and remove these bulk writes.
  Future<void> _writeCollection(String path, List<Map<String, dynamic>> value) {
    return _api.put(path, body: value);
  }

  @override
  Future<List<Map<String, dynamic>>> readProducts() =>
      _readCollection(_products);

  @override
  Future<List<Map<String, dynamic>>> readCustomers() =>
      _readCollection(_customers);

  @override
  Future<List<Map<String, dynamic>>> readTrucks() => _readCollection(_trucks);

  @override
  Future<List<Map<String, dynamic>>> readLoads() => _readCollection(_loads);

  @override
  Future<List<Map<String, dynamic>>> readPayments() =>
      _readCollection(_payments);

  @override
  Future<List<Map<String, dynamic>>> readExpenses() =>
      _readCollection(_expenses);

  @override
  Future<List<Map<String, dynamic>>> readLabour() => _readCollection(_labour);

  @override
  Future<void> writeProducts(List<Map<String, dynamic>> value) =>
      _writeCollection(_products, value);

  @override
  Future<void> writeCustomers(List<Map<String, dynamic>> value) =>
      _writeCollection(_customers, value);

  @override
  Future<void> writeTrucks(List<Map<String, dynamic>> value) =>
      _writeCollection(_trucks, value);

  @override
  Future<void> writeLoads(List<Map<String, dynamic>> value) =>
      _writeCollection(_loads, value);

  @override
  Future<void> writePayments(List<Map<String, dynamic>> value) =>
      _writeCollection(_payments, value);

  @override
  Future<void> writeExpenses(List<Map<String, dynamic>> value) =>
      _writeCollection(_expenses, value);

  @override
  Future<void> writeLabour(List<Map<String, dynamic>> value) =>
      _writeCollection(_labour, value);

  // ── Scalar values ────────────────────────────────────────────────────────
  // With a real backend, first-run seeding and challan numbering are server
  // concerns. Report "already seeded" so the client never re-seeds demo data
  // over live records, and let the server own the challan sequence.

  @override
  Future<bool> getSeeded() async => true;

  @override
  Future<void> setSeeded(bool value) async {
    // No-op: seeding is owned by the backend when running against the API.
  }

  @override
  Future<bool> getDemoPurged() async => true; // nothing to purge on a backend

  @override
  Future<void> setDemoPurged(bool value) async {
    // No-op: the backend never holds local demo data to purge.
  }

  @override
  Future<int> getChallanSeq() async {
    // TODO: fetch the current sequence from the server if it exposes one.
    return 0;
  }

  @override
  Future<void> setChallanSeq(int value) async {
    // No-op: the server assigns challan numbers when running against the API.
  }

  // ── Server-authoritative operations ─────────────────────────────────────
  // This REST stub predates phase 1's Supabase backend and has never been
  // activated (`ApiConfig.useRemoteApi` stays false — see the class doc
  // comment). `SupabaseDataSource` is the real implementation of these.
  // Stubbed here only so this file keeps satisfying `QuarryDataSource`;
  // reaching any of them would mean `useRemoteApi` was switched on without
  // actually finishing this class, which should fail loudly rather than
  // silently do nothing.

  @override
  Future<Map<String, dynamic>> createLoad(Map<String, dynamic> input) {
    throw UnimplementedError('RemoteDataSource.createLoad is not implemented.');
  }

  @override
  Future<Map<String, dynamic>> recordPayment(Map<String, dynamic> input) {
    throw UnimplementedError(
      'RemoteDataSource.recordPayment is not implemented.',
    );
  }

  @override
  Future<Map<String, dynamic>?> fetchLoad(String id) {
    throw UnimplementedError('RemoteDataSource.fetchLoad is not implemented.');
  }

  @override
  Future<Map<String, dynamic>> recordLabourPayment(Map<String, dynamic> input) {
    throw UnimplementedError(
      'RemoteDataSource.recordLabourPayment is not implemented.',
    );
  }

  @override
  Future<void> deleteLabourPayment(String labourId, String paymentId) {
    throw UnimplementedError(
      'RemoteDataSource.deleteLabourPayment is not implemented.',
    );
  }

  @override
  Future<void> softDelete(QuarryCollection collection, String id) {
    throw UnimplementedError('RemoteDataSource.softDelete is not implemented.');
  }

  // ── Phase 5F: server-side aggregate reads (stubbed, never activated) ────

  @override
  Future<Map<String, dynamic>?> readDailySummary(String isoDay) {
    throw UnimplementedError(
      'RemoteDataSource.readDailySummary is not implemented.',
    );
  }

  @override
  Future<List<Map<String, dynamic>>> readProductBreakdown(String isoDay) {
    throw UnimplementedError(
      'RemoteDataSource.readProductBreakdown is not implemented.',
    );
  }

  @override
  Future<List<Map<String, dynamic>>> readSalesTrend(int days) {
    throw UnimplementedError(
      'RemoteDataSource.readSalesTrend is not implemented.',
    );
  }

  @override
  Future<Map<String, dynamic>> readDashboardTotals() {
    throw UnimplementedError(
      'RemoteDataSource.readDashboardTotals is not implemented.',
    );
  }

  @override
  Future<List<Map<String, dynamic>>> readCustomerBalances() {
    throw UnimplementedError(
      'RemoteDataSource.readCustomerBalances is not implemented.',
    );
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
  }) {
    throw UnimplementedError(
      'RemoteDataSource.readLoadsPage is not implemented.',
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
  }) {
    throw UnimplementedError(
      'RemoteDataSource.readPaymentsPage is not implemented.',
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
  }) {
    throw UnimplementedError(
      'RemoteDataSource.readPaymentsSummary is not implemented.',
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
  }) {
    throw UnimplementedError(
      'RemoteDataSource.readExpensesPage is not implemented.',
    );
  }

  @override
  Future<Map<String, dynamic>> readExpensesSummary({
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) {
    throw UnimplementedError(
      'RemoteDataSource.readExpensesSummary is not implemented.',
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
  }) {
    throw UnimplementedError(
      'RemoteDataSource.readCustomerLedgerPage is not implemented.',
    );
  }

  @override
  Future<Map<String, dynamic>?> readCustomerBalance(String customerId) {
    throw UnimplementedError(
      'RemoteDataSource.readCustomerBalance is not implemented.',
    );
  }

  // ── Batch F step 7 reads (stubbed, never activated) ─────────────────────

  @override
  Future<List<TruckStats>> readTruckStats() {
    throw UnimplementedError(
      'RemoteDataSource.readTruckStats is not implemented.',
    );
  }

  @override
  Future<Map<String, dynamic>?> readExpense(String id) {
    throw UnimplementedError(
      'RemoteDataSource.readExpense is not implemented.',
    );
  }

  @override
  Future<CustomerHistoryCounts> countCustomerHistory(String customerId) {
    throw UnimplementedError(
      'RemoteDataSource.countCustomerHistory is not implemented.',
    );
  }

  @override
  Future<ExportChunk> readExportChunk(
    QuarryCollection collection, {
    ExportCursor? cursor,
    required int limit,
  }) {
    throw UnimplementedError(
      'RemoteDataSource.readExportChunk is not implemented.',
    );
  }

  @override
  Future<int> countCollection(QuarryCollection collection) {
    throw UnimplementedError(
      'RemoteDataSource.countCollection is not implemented.',
    );
  }

  // ── Phase 3B: recently deleted, restore, audit log ──────────────────────
  // Same situation as the server-authoritative operations above: stubbed
  // only to satisfy the interface, never activated.

  @override
  Future<List<Map<String, dynamic>>> recentlyDeleted() {
    throw UnimplementedError(
      'RemoteDataSource.recentlyDeleted is not implemented.',
    );
  }

  @override
  Future<void> restore(String entity, String id) {
    throw UnimplementedError('RemoteDataSource.restore is not implemented.');
  }

  @override
  Future<List<Map<String, dynamic>>> readAuditLog({
    required int limit,
    required int offset,
    String? tableName,
    String? actorId,
  }) {
    throw UnimplementedError(
      'RemoteDataSource.readAuditLog is not implemented.',
    );
  }
}
