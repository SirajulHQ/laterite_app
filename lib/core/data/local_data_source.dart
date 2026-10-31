import 'package:uuid/uuid.dart';

import 'local_store.dart';
import 'quarry_data_source.dart';

/// Offline-first [QuarryDataSource] backed by [LocalStore]
/// (`shared_preferences`). This is the app's dev/demo data source — selected
/// only via `--dart-define=DATA_SOURCE=local` — and preserves the exact
/// storage keys and behaviour the repository used before the seam was
/// introduced, so existing on-device data keeps working unchanged.
///
/// There is no server here, so the server-authoritative operations
/// ([createLoad], [recordPayment], [softDelete], ...) simply perform the
/// equivalent local computation/removal directly — there is nothing to defer
/// to. In particular [fetchLoad] is where this source does the "sum the
/// linked payments, decide paid/partial/credit" computation that a remote
/// source gets for free from the database; see its doc comment.
class LocalDataSource implements QuarryDataSource {
  LocalDataSource(this._store);

  final LocalStore _store;
  static const _uuid = Uuid();

  // Keys must match the original QuarryRepository constants.
  static const _kSeeded = 'seeded_v1';
  static const _kDemoPurged = 'demo_purged_v1';
  static const _kChallanSeq = 'challan_seq';

  @override
  Future<void> initialize() async {}

  @override
  Future<List<Map<String, dynamic>>> readProducts() async =>
      _store.readList(QuarryCollection.products.key);

  @override
  Future<List<Map<String, dynamic>>> readCustomers() async =>
      _store.readList(QuarryCollection.customers.key);

  @override
  Future<List<Map<String, dynamic>>> readTrucks() async =>
      _store.readList(QuarryCollection.trucks.key);

  @override
  Future<List<Map<String, dynamic>>> readLoads() async =>
      _store.readList(QuarryCollection.loads.key);

  @override
  Future<List<Map<String, dynamic>>> readPayments() async =>
      _store.readList(QuarryCollection.payments.key);

  @override
  Future<List<Map<String, dynamic>>> readExpenses() async =>
      _store.readList(QuarryCollection.expenses.key);

  @override
  Future<List<Map<String, dynamic>>> readLabour() async =>
      _store.readList(QuarryCollection.labour.key);

  @override
  Future<void> writeProducts(List<Map<String, dynamic>> value) =>
      _store.writeList(QuarryCollection.products.key, value);

  @override
  Future<void> writeCustomers(List<Map<String, dynamic>> value) =>
      _store.writeList(QuarryCollection.customers.key, value);

  @override
  Future<void> writeTrucks(List<Map<String, dynamic>> value) =>
      _store.writeList(QuarryCollection.trucks.key, value);

  @override
  Future<void> writeLoads(List<Map<String, dynamic>> value) =>
      _store.writeList(QuarryCollection.loads.key, value);

  @override
  Future<void> writePayments(List<Map<String, dynamic>> value) =>
      _store.writeList(QuarryCollection.payments.key, value);

  @override
  Future<void> writeExpenses(List<Map<String, dynamic>> value) =>
      _store.writeList(QuarryCollection.expenses.key, value);

  @override
  Future<void> writeLabour(List<Map<String, dynamic>> value) =>
      _store.writeList(QuarryCollection.labour.key, value);

  @override
  Future<bool> getSeeded() async => _store.getBool(_kSeeded);

  @override
  Future<void> setSeeded(bool value) => _store.setBool(_kSeeded, value);

  @override
  Future<bool> getDemoPurged() async => _store.getBool(_kDemoPurged);

  @override
  Future<void> setDemoPurged(bool value) => _store.setBool(_kDemoPurged, value);

  @override
  Future<int> getChallanSeq() async => _store.getInt(_kChallanSeq);

  @override
  Future<void> setChallanSeq(int value) => _store.setInt(_kChallanSeq, value);

  // ── Server-authoritative operations, done locally ──────────────────────

  @override
  Future<Map<String, dynamic>> createLoad(Map<String, dynamic> input) async {
    final seq = await getChallanSeq() + 1;
    await setChallanSeq(seq);
    final year = DateTime.now().year;
    final created = {
      ...input,
      'challanNumber': 'LQ-$year-${seq.toString().padLeft(4, '0')}',
    };
    final loads = await readLoads();
    loads.insert(0, created);
    await writeLoads(loads);

    // Mirrors what the server's `create_load` RPC does in the same
    // transaction: money collected at loading becomes a real payment row, so
    // both data sources behave identically from the repository's point of
    // view (it refetches payments afterwards rather than fabricate one).
    final paidAmount = (created['paidAmount'] as num?)?.toDouble() ?? 0;
    final method = created['paymentMethod'] as String? ?? 'cash';
    if (paidAmount > 0 && method != 'credit') {
      final payments = await readPayments();
      payments.add({
        'id': _uuid.v4(),
        'customerId': created['customerId'],
        'loadId': created['id'],
        'amount': paidAmount,
        'method': method,
        'reference': '',
        'notes': 'Collected at loading',
        'paidAt': created['loadedAt'],
      });
      await writePayments(payments);
    }

    return created;
  }

  @override
  Future<Map<String, dynamic>> recordPayment(Map<String, dynamic> input) async {
    final payments = await readPayments();
    payments.add(input);
    await writePayments(payments);
    return input;
  }

  /// Local storage has no trigger to keep a load's payment snapshot in sync,
  /// so this is where that computation now lives — the exact arithmetic
  /// `QuarryRepository._syncLoadPaymentState` used to do, relocated here so a
  /// remote source can instead just re-read the already-synced server row.
  /// Matches [LoadEntry]/[Payment]'s `toJson()` field names (camelCase).
  @override
  Future<Map<String, dynamic>?> fetchLoad(String id) async {
    final loads = await readLoads();
    final index = loads.indexWhere((l) => l['id'] == id);
    if (index < 0) return null;

    final payments = await readPayments();
    final linked = payments.where((p) => p['loadId'] == id).toList();
    final paid = linked.fold<double>(
      0,
      (sum, p) => sum + (p['amount'] as num).toDouble(),
    );
    final total = (loads[index]['totalAmount'] as num).toDouble();

    final String status;
    if (paid >= total - 0.5) {
      status = 'paid';
    } else if (paid > 0.5) {
      status = 'partial';
    } else {
      status = 'credit';
    }

    var method = loads[index]['paymentMethod'] as String? ?? 'cash';
    if (status == 'paid' && method == 'credit' && linked.isNotEmpty) {
      linked.sort(
        (a, b) => (a['paidAt'] as String).compareTo(b['paidAt'] as String),
      );
      method = linked.last['method'] as String? ?? method;
    }

    loads[index] = {
      ...loads[index],
      'paidAmount': paid,
      'paymentStatus': status,
      'paymentMethod': method,
    };
    await writeLoads(loads);
    return loads[index];
  }

  @override
  Future<Map<String, dynamic>> recordLabourPayment(
    Map<String, dynamic> input,
  ) async {
    final labourList = await readLabour();
    final index = labourList.indexWhere((l) => l['id'] == input['labourId']);
    if (index < 0) {
      throw StateError('Labour ${input['labourId']} was not found');
    }

    final payments = List<Map<String, dynamic>>.from(
      (labourList[index]['payments'] as List<dynamic>? ?? const []).map(
        (e) => Map<String, dynamic>.from(e as Map),
      ),
    );
    final entry = {
      'id': input['id'],
      'amount': input['amount'],
      'paidAt': input['paidAt'],
      'note': input['note'] ?? '',
    };
    payments.insert(0, entry);
    labourList[index] = {...labourList[index], 'payments': payments};
    await writeLabour(labourList);
    return entry;
  }

  @override
  Future<void> deleteLabourPayment(String labourId, String paymentId) async {
    final labourList = await readLabour();
    final index = labourList.indexWhere((l) => l['id'] == labourId);
    if (index < 0) return;

    final payments = List<Map<String, dynamic>>.from(
      (labourList[index]['payments'] as List<dynamic>? ?? const []).map(
        (e) => Map<String, dynamic>.from(e as Map),
      ),
    );
    payments.removeWhere((p) => p['id'] == paymentId);
    labourList[index] = {...labourList[index], 'payments': payments};
    await writeLabour(labourList);
  }

  // ── Phase 3B: recently deleted, restore, audit log ──────────────────────
  //
  // Local storage's own [softDelete] (below) is a real, immediate removal —
  // there is no `deleted_at`/retention concept to read back, and nothing was
  // ever audit-logged. These three mirror that: nothing to show, nothing to
  // restore.

  @override
  Future<List<Map<String, dynamic>>> recentlyDeleted() async => const [];

  @override
  Future<void> restore(String entity, String id) async {
    throw UnsupportedError(
      'Recently deleted / restore is not available for local storage — '
      'local deletes are immediate and keep no retained copy.',
    );
  }

  @override
  Future<List<Map<String, dynamic>>> readAuditLog({
    required int limit,
    required int offset,
    String? tableName,
    String? actorId,
  }) async => const [];

  /// Local storage has no audit trail and no cascading foreign keys, so this
  /// performs the real removal directly — including, for a load, dropping its
  /// linked payments, which is what `QuarryRepository.deleteLoad` relied on
  /// before this moved here.
  @override
  Future<void> softDelete(QuarryCollection collection, String id) async {
    switch (collection) {
      case QuarryCollection.products:
        final rows = await readProducts();
        rows.removeWhere((e) => e['id'] == id);
        await writeProducts(rows);
      case QuarryCollection.customers:
        final rows = await readCustomers();
        rows.removeWhere((e) => e['id'] == id);
        await writeCustomers(rows);
      case QuarryCollection.trucks:
        final rows = await readTrucks();
        rows.removeWhere((e) => e['id'] == id);
        await writeTrucks(rows);
      case QuarryCollection.labour:
        final rows = await readLabour();
        rows.removeWhere((e) => e['id'] == id);
        await writeLabour(rows);
      case QuarryCollection.expenses:
        final rows = await readExpenses();
        rows.removeWhere((e) => e['id'] == id);
        await writeExpenses(rows);
      case QuarryCollection.loads:
        final loads = await readLoads();
        loads.removeWhere((e) => e['id'] == id);
        await writeLoads(loads);
        final payments = await readPayments();
        payments.removeWhere((p) => p['loadId'] == id);
        await writePayments(payments);
      case QuarryCollection.payments:
        final rows = await readPayments();
        rows.removeWhere((e) => e['id'] == id);
        await writePayments(rows);
    }
  }
}
