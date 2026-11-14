import 'package:laterite_app/core/data/quarry_data_source.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';

/// A [QuarryDataSource] that delegates reads to a [LocalDataSource]-backed
/// [QuarryRepository] for initial seeding, then optionally throws on every
/// write operation when [shouldFail] is true.
///
/// Usage:
/// ```dart
/// final failing = FailingDataSource();
/// final repo = QuarryRepository(failing, canWrite: true);
/// await repo.init();
/// failing.shouldFail = true;   // writes now throw
/// await expectLater(repo.saveExpense(e), throwsA(isA<StateError>()));
/// expect(repo.expenses, isEmpty); // unchanged
/// failing.shouldFail = false;  // writes succeed again
/// ```
class FailingDataSource implements QuarryDataSource {
  /// When true, every write / delete / create call throws [StateError].
  /// Reads always succeed so the repository can be seeded normally.
  bool shouldFail = false;

  // Seed lists — written on success so the repository can be pre-loaded
  // before writes start failing.
  final List<Map<String, dynamic>> _products = [];
  final List<Map<String, dynamic>> _customers = [];
  final List<Map<String, dynamic>> _trucks = [];
  final List<Map<String, dynamic>> _loads = [];
  final List<Map<String, dynamic>> _payments = [];
  final List<Map<String, dynamic>> _expenses = [];
  final List<Map<String, dynamic>> _labour = [];

  void _checkFail() {
    if (shouldFail) {
      throw StateError('simulated server failure');
    }
  }

  @override
  Future<void> initialize() async {}

  // ── reads always succeed ─────────────────────────────────────────────────

  @override
  Future<List<Map<String, dynamic>>> readProducts() async => List.of(_products);

  @override
  Future<List<Map<String, dynamic>>> readCustomers() async =>
      List.of(_customers);

  @override
  Future<List<Map<String, dynamic>>> readTrucks() async => List.of(_trucks);

  @override
  Future<List<Map<String, dynamic>>> readLoads() async => List.of(_loads);

  @override
  Future<List<Map<String, dynamic>>> readPayments() async => List.of(_payments);

  @override
  Future<List<Map<String, dynamic>>> readExpenses() async => List.of(_expenses);

  @override
  Future<List<Map<String, dynamic>>> readLabour() async => List.of(_labour);

  // ── writes respect shouldFail ────────────────────────────────────────────

  @override
  Future<void> writeProducts(List<Map<String, dynamic>> value) async {
    _checkFail();
    _products
      ..clear()
      ..addAll(value);
  }

  @override
  Future<void> writeCustomers(List<Map<String, dynamic>> value) async {
    _checkFail();
    _customers
      ..clear()
      ..addAll(value);
  }

  @override
  Future<void> writeTrucks(List<Map<String, dynamic>> value) async {
    _checkFail();
    _trucks
      ..clear()
      ..addAll(value);
  }

  @override
  Future<void> writeLoads(List<Map<String, dynamic>> value) async {
    _checkFail();
    _loads
      ..clear()
      ..addAll(value);
  }

  @override
  Future<void> writePayments(List<Map<String, dynamic>> value) async {
    _checkFail();
    _payments
      ..clear()
      ..addAll(value);
  }

  @override
  Future<void> writeExpenses(List<Map<String, dynamic>> value) async {
    _checkFail();
    _expenses
      ..clear()
      ..addAll(value);
  }

  @override
  Future<void> writeLabour(List<Map<String, dynamic>> value) async {
    _checkFail();
    _labour
      ..clear()
      ..addAll(value);
  }

  // ── scalars ──────────────────────────────────────────────────────────────

  @override
  Future<bool> getSeeded() async => true;

  @override
  Future<void> setSeeded(bool value) async {}

  @override
  Future<bool> getDemoPurged() async => true;

  @override
  Future<void> setDemoPurged(bool value) async {}

  @override
  Future<int> getChallanSeq() async => 0;

  @override
  Future<void> setChallanSeq(int value) async {}

  // ── server-authoritative operations ─────────────────────────────────────

  @override
  Future<Map<String, dynamic>> createLoad(Map<String, dynamic> input) async {
    _checkFail();
    final row = {...input, 'challanNumber': 'LQ-2026-0001'};
    _loads.add(row);
    return row;
  }

  @override
  Future<Map<String, dynamic>> recordPayment(Map<String, dynamic> input) async {
    _checkFail();
    _payments.add(input);
    return input;
  }

  @override
  Future<Map<String, dynamic>?> fetchLoad(String id) async =>
      _loads.where((l) => l['id'] == id).firstOrNull;

  @override
  Future<Map<String, dynamic>> recordLabourPayment(
    Map<String, dynamic> input,
  ) async {
    _checkFail();
    return input;
  }

  @override
  Future<void> deleteLabourPayment(String labourId, String paymentId) async {
    _checkFail();
  }

  @override
  Future<List<Map<String, dynamic>>> recentlyDeleted() async => const [];

  @override
  Future<void> restore(String entity, String id) async {
    _checkFail();
  }

  @override
  Future<List<Map<String, dynamic>>> readAuditLog({
    required int limit,
    required int offset,
    String? tableName,
    String? actorId,
  }) async => const [];

  @override
  Future<void> softDelete(QuarryCollection collection, String id) async {
    _checkFail();
    switch (collection) {
      case QuarryCollection.products:
        _products.removeWhere((e) => e['id'] == id);
      case QuarryCollection.customers:
        _customers.removeWhere((e) => e['id'] == id);
      case QuarryCollection.trucks:
        _trucks.removeWhere((e) => e['id'] == id);
      case QuarryCollection.labour:
        _labour.removeWhere((e) => e['id'] == id);
      case QuarryCollection.expenses:
        _expenses.removeWhere((e) => e['id'] == id);
      case QuarryCollection.loads:
        _loads.removeWhere((e) => e['id'] == id);
      case QuarryCollection.payments:
        _payments.removeWhere((e) => e['id'] == id);
    }
  }
}

/// Builds a [QuarryRepository] backed by a [FailingDataSource].
/// Returns both so tests can flip [FailingDataSource.shouldFail].
Future<(QuarryRepository, FailingDataSource)> buildFailingRepository({
  bool canWrite = true,
}) async {
  final ds = FailingDataSource();
  final repo = QuarryRepository(ds, canWrite: canWrite);
  await repo.init();
  return (repo, ds);
}
