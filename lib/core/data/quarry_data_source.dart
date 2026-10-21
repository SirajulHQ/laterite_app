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
/// Two categories of operation:
///   * Collection read/write — products, customers, trucks, loads, payments.
///   * Small scalar values — the first-run seed flag and the challan counter.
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
}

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

  /// Storage key (local) / resource path segment (remote).
  final String key;
}
