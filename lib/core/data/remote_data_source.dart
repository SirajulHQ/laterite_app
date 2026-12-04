import '../../features/trucks/model/truck_stats.dart';
import '../network/api_client.dart';
import 'quarry_data_source.dart';

/// Inactive REST-backed [QuarryDataSource] stub.
class RemoteDataSource implements QuarryDataSource {
  RemoteDataSource(this._api);

  final ApiClient _api;

  static const _products = '/products';
  static const _customers = '/customers';
  static const _trucks = '/trucks';
  static const _loads = '/loads';
  static const _payments = '/payments';
  static const _expenses = '/expenses';
  static const _labour = '/labour';

  @override
  Future<void> initialize() async {}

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

  @override
  Future<bool> getSeeded() async => true;

  @override
  Future<void> setSeeded(bool value) async {}

  @override
  Future<bool> getDemoPurged() async => true;

  @override
  Future<void> setDemoPurged(bool value) async {}

  @override
  Future<int> getChallanSeq() async {
    return 0;
  }

  @override
  Future<void> setChallanSeq(int value) async {}

  // ── Server-authoritative operations ─────────────────────────────────────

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
  Future<Map<String, dynamic>> softDeletePayment(String id) {
    throw UnimplementedError(
      'RemoteDataSource.softDeletePayment is not implemented.',
    );
  }

  @override
  Future<Map<String, dynamic>?> fetchLoad(String id) {
    throw UnimplementedError('RemoteDataSource.fetchLoad is not implemented.');
  }

  @override
  Future<Map<String, dynamic>> updateLoad(Map<String, dynamic> row) {
    throw UnimplementedError('RemoteDataSource.updateLoad is not implemented.');
  }

  @override
  Future<List<Map<String, dynamic>>> readPaymentsForLoad(String loadId) {
    throw UnimplementedError(
      'RemoteDataSource.readPaymentsForLoad is not implemented.',
    );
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

  // ── Aggregate and paged reads (stubbed) ─────────────────────────────────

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
  Future<Map<String, dynamic>> insertExpense(Map<String, dynamic> row) {
    throw UnimplementedError(
      'RemoteDataSource.insertExpense is not implemented.',
    );
  }

  @override
  Future<Map<String, dynamic>> updateExpense(Map<String, dynamic> row) {
    throw UnimplementedError(
      'RemoteDataSource.updateExpense is not implemented.',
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

  // ── Recently deleted, restore, audit log ───────────────────────────────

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
