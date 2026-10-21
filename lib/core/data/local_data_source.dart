import 'local_store.dart';
import 'quarry_data_source.dart';

/// Offline-first [QuarryDataSource] backed by [LocalStore]
/// (`shared_preferences`). This is the app's current default and preserves the
/// exact storage keys the repository used before the seam was introduced, so
/// existing on-device data keeps working unchanged.
class LocalDataSource implements QuarryDataSource {
  LocalDataSource(this._store);

  final LocalStore _store;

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
}
