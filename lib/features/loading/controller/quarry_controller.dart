import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/data/quarry_data_source.dart';
import '../../../core/utils/startup_probe.dart';
import '../../activity_log/model/audit_log_entry.dart';
import '../../customers/model/customer.dart';
import '../../customers/model/ledger_entry.dart';
import '../../../core/enums/enums.dart';
import '../model/load_entry.dart';
import '../../auth/model/permissions.dart';
import '../../expenses/model/expense.dart';
import '../../labour/model/labour.dart';
import '../../payments/model/payment.dart';
import '../../products/model/product.dart';
import '../../recently_deleted/model/deleted_entry.dart';
import '../../trucks/model/truck.dart';
import '../../trucks/model/truck_stats.dart';

/// Central state repository for quarry operations and data source calls.
class QuarryRepository extends ChangeNotifier {
  QuarryRepository(this._dataSource, {this.canWrite = false});

  final QuarryDataSource _dataSource;
  final _uuid = const Uuid();
  final bool canWrite;

  void _requireWrite() {
    if (!canWrite) throw const PermissionDenied();
  }

  bool _disposed = false;

  // ── In-memory collections ─────────────────────────────────────────────
  final List<Product> _products = [];
  final List<Customer> _customers = [];
  final List<Truck> _trucks = [];
  final List<LoadEntry> _loads = [];
  final List<Payment> _payments = [];
  final List<Expense> _expenses = [];
  final List<Labour> _labour = [];

  List<Product> get products => List.unmodifiable(_products);
  List<Product> get activeProducts => _products.where((p) => p.active).toList();
  List<Customer> get customers => List.unmodifiable(_customers);
  List<Truck> get trucks => List.unmodifiable(_trucks);
  List<LoadEntry> get loads => List.unmodifiable(_loads);
  List<Payment> get payments => List.unmodifiable(_payments);
  List<Expense> get expenses => List.unmodifiable(_expenses);
  List<Labour> get labour => List.unmodifiable(_labour);

  String newId() => _uuid.v4();

  /// Guards every mutation's `notifyListeners()` call. See [_disposed].
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> init() async {
    StartupProbe.begin();
    await _dataSource.initialize();
    if (!await _dataSource.getDemoPurged()) {
      if (await _dataSource.getSeeded()) {
        await _purgeDemoData();
      }
      await _dataSource.setSeeded(true);
      await _dataSource.setDemoPurged(true);
    }
    await _load('init');
  }

  Future<void> refresh() => _load();

  Future<void> _load([String probeTitle = 'reload']) async {
    final probe = StartupProbe.startLoad(probeTitle);
    int count(List<Map<String, dynamic>> r) => r.length;
    final products = await probe.measure(
      'products',
      _dataSource.readProducts,
      rows: count,
    );
    final customers = await probe.measure(
      'customers',
      _dataSource.readCustomers,
      rows: count,
    );
    final trucks = await probe.measure(
      'trucks',
      _dataSource.readTrucks,
      rows: count,
    );
    final loads = await probe.measure(
      'loads',
      _dataSource.readLoads,
      rows: count,
    );
    final payments = await probe.measure(
      'payments',
      _dataSource.readPayments,
      rows: count,
    );
    final expenses = await probe.measure(
      'expenses',
      _dataSource.readExpenses,
      rows: count,
    );
    final labour = await probe.measure(
      'labour+salary_payments',
      _dataSource.readLabour,
      // Labour rows plus the salary payments embedded in them.
      rows: (r) =>
          r.length +
          r.fold<int>(
            0,
            (sum, l) => sum + ((l['payments'] as List?)?.length ?? 0),
          ),
      requests: 2,
    );
    probe.finish();

    _products
      ..clear()
      ..addAll(products.map(Product.fromJson));
    _customers
      ..clear()
      ..addAll(customers.map(Customer.fromJson));
    _trucks
      ..clear()
      ..addAll(trucks.map(Truck.fromJson));
    _loads
      ..clear()
      ..addAll(loads.map(LoadEntry.fromJson));
    _loads.sort((a, b) => b.loadedAt.compareTo(a.loadedAt));
    _payments
      ..clear()
      ..addAll(payments.map(Payment.fromJson));
    _expenses
      ..clear()
      ..addAll(expenses.map(Expense.fromJson));
    _expenses.sort((a, b) => b.spentAt.compareTo(a.spentAt));
    _labour
      ..clear()
      ..addAll(labour.map(Labour.fromJson));
    _labour.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    _notify();
  }

  // ── Lookups ─────────────────────────────────────────────────────────────
  Product? productById(String id) =>
      _products.where((p) => p.id == id).firstOrNull;
  Customer? customerById(String id) =>
      _customers.where((c) => c.id == id).firstOrNull;
  Truck? truckById(String id) => _trucks.where((t) => t.id == id).firstOrNull;
  LoadEntry? loadById(String id) => _loads.where((l) => l.id == id).firstOrNull;

  // ── Products ─────────────────────────────────────────────────────────────
  Future<void> saveProduct(Product product) async {
    _requireWrite();
    final i = _products.indexWhere((p) => p.id == product.id);
    final previous = i >= 0 ? _products[i] : null;
    if (i >= 0) {
      _products[i] = product;
    } else {
      _products.add(product);
    }
    try {
      await _persistProducts();
    } catch (e) {
      if (i >= 0) {
        _products[i] = previous!;
      } else {
        _products.removeWhere((p) => p.id == product.id);
      }
      rethrow;
    }
    _notify();
  }

  Future<void> deleteProduct(String id) async {
    _requireWrite();
    await _dataSource.softDelete(QuarryCollection.products, id);
    _products.removeWhere((p) => p.id == id);
    _notify();
  }

  Future<void> _persistProducts() =>
      _dataSource.writeProducts(_products.map((e) => e.toJson()).toList());

  // ── Customers ────────────────────────────────────────────────────────────
  Future<void> saveCustomer(Customer customer) async {
    _requireWrite();
    final i = _customers.indexWhere((c) => c.id == customer.id);
    final previous = i >= 0 ? _customers[i] : null;
    if (i >= 0) {
      _customers[i] = customer;
    } else {
      _customers.add(customer);
    }
    try {
      await _persistCustomers();
    } catch (e) {
      if (i >= 0) {
        _customers[i] = previous!;
      } else {
        _customers.removeWhere((c) => c.id == customer.id);
      }
      rethrow;
    }
    _notify();
  }

  Future<void> deleteCustomer(String id) async {
    _requireWrite();
    await _dataSource.softDelete(QuarryCollection.customers, id);
    _customers.removeWhere((c) => c.id == id);
    _notify();
  }

  Future<void> _persistCustomers() =>
      _dataSource.writeCustomers(_customers.map((e) => e.toJson()).toList());

  // ── Trucks ───────────────────────────────────────────────────────────────
  Future<void> saveTruck(Truck truck) async {
    _requireWrite();
    final i = _trucks.indexWhere((t) => t.id == truck.id);
    final previous = i >= 0 ? _trucks[i] : null;
    if (i >= 0) {
      _trucks[i] = truck;
    } else {
      _trucks.add(truck);
    }
    try {
      await _persistTrucks();
    } catch (e) {
      if (i >= 0) {
        _trucks[i] = previous!;
      } else {
        _trucks.removeWhere((t) => t.id == truck.id);
      }
      rethrow;
    }
    _notify();
  }

  Future<void> deleteTruck(String id) async {
    _requireWrite();
    await _dataSource.softDelete(QuarryCollection.trucks, id);
    _trucks.removeWhere((t) => t.id == id);
    _notify();
  }

  Future<void> _persistTrucks() =>
      _dataSource.writeTrucks(_trucks.map((e) => e.toJson()).toList());

  // ── Loads ────────────────────────────────────────────────────────────────
  Future<LoadEntry> createLoad({
    required String customerId,
    required String truckId,
    required String productId,
    required String driverName,
    required String driverPhone,
    required double quantity,
    required String unit,
    required double rate,
    required double totalAmount,
    required PaymentStatus paymentStatus,
    required PaymentMethod paymentMethod,
    required double paidAmount,
    String notes = '',
    DateTime? loadedAt,
  }) async {
    _requireWrite();
    final input = {
      'id': newId(),
      'customerId': customerId,
      'truckId': truckId,
      'productId': productId,
      'driverName': driverName,
      'driverPhone': driverPhone,
      'quantity': quantity,
      'unit': unit,
      'rate': rate,
      'totalAmount': totalAmount,
      'paymentStatus': paymentStatus.name,
      'paymentMethod': paymentMethod.name,
      'paidAmount': paidAmount,
      'notes': notes,
      'loadedAt': (loadedAt ?? DateTime.now()).toIso8601String(),
    };

    // The server creates the load, allocates the challan number, records any
    // money collected at loading and reconciles the payment status, all in one
    // transaction. The row it returns is the truth; nothing in memory changes
    // until it has answered.
    final createdRow = await _dataSource.createLoad(input);
    final load = LoadEntry.fromJson(createdRow);

    // Money collected at loading became a payment row on the server, with a
    // server-made id. Read the payments of this one load (not the whole
    // table). This read comes before the memory block, and its failure must
    // not fail the call: the load is already saved, so an error here would
    // make the form report a failure for a saved load and a retry would
    // create a second one. Without the read, only the in-memory payment list
    // is stale until the next refresh.
    List<Payment>? collected;
    if (paidAmount > 0 && paymentMethod != PaymentMethod.credit) {
      try {
        final rows = await _dataSource.readPaymentsForLoad(load.id);
        collected = rows.map(Payment.fromJson).toList();
      } catch (_) {
        collected = null;
      }
    }

    // One synchronous block: no await between the changes and the notify.
    _applyConfirmedLoad(load);
    if (collected != null) {
      _payments
        ..removeWhere((p) => p.loadId == load.id)
        ..addAll(collected);
    }
    _notify();
    return load;
  }

  /// Edits a load. Throws `StateError('This load no longer exists')` when the
  /// server has no live row with this id. Same confirm-then-apply rule as
  /// [updateExpense]: memory and listeners change only after the server
  /// answers, and from the row it returned, not from [load].
  Future<void> updateLoad(LoadEntry load) async {
    _requireWrite();
    final row = await _dataSource.updateLoad(load.toJson());
    _applyConfirmedLoad(LoadEntry.fromJson(row));
    _notify();
  }

  /// Soft-deletes on the server (which also retires the load's payments) and
  /// only then drops the load and its payments from memory, in one block.
  Future<void> deleteLoad(String id) async {
    _requireWrite();
    await _dataSource.softDelete(QuarryCollection.loads, id);
    _loads.removeWhere((l) => l.id == id);
    _payments.removeWhere((p) => p.loadId == id);
    _notify();
  }

  /// Puts a server-confirmed load into memory by id (replace or add).
  /// Synchronous on purpose, like [_applyConfirmedExpense].
  void _applyConfirmedLoad(LoadEntry confirmed) {
    final i = _loads.indexWhere((l) => l.id == confirmed.id);
    if (i >= 0) {
      _loads[i] = confirmed;
    } else {
      _loads.add(confirmed);
    }
    _loads.sort((a, b) => b.loadedAt.compareTo(a.loadedAt));
  }

  // ── Payments ─────────────────────────────────────────────────────────────
  /// Records money received. The `record_payment` RPC re-syncs the linked
  /// load's status and paid amount in the same transaction, so the load is not
  /// recomputed here: it is read back from the server (that one load) and
  /// replaced by id. Memory and listeners change only after the server has
  /// answered, in one synchronous block. A failure leaves everything as it was.
  Future<void> recordPayment(Payment payment) async {
    _requireWrite();
    final createdRow = await _dataSource.recordPayment(payment.toJson());
    final created = Payment.fromJson(createdRow);
    final refreshed = await _readLoadAfterPaymentChange(created.loadId);

    _applyConfirmedPayment(created);
    if (refreshed != null) _replaceLoadIfPresent(refreshed);
    _notify();
  }

  /// Soft-deletes a payment on the server even when it is not in memory: the
  /// server is the judge, and an already-deleted payment comes back as the
  /// server's own error, which reaches the caller untouched. The RPC returns
  /// the deleted payment, so the load it was against is known either way.
  Future<void> deletePayment(String id) async {
    _requireWrite();
    final deletedRow = await _dataSource.softDeletePayment(id);
    final deleted = Payment.fromJson(deletedRow);
    final refreshed = await _readLoadAfterPaymentChange(deleted.loadId);

    _payments.removeWhere((p) => p.id == id);
    if (refreshed != null) _replaceLoadIfPresent(refreshed);
    _notify();
  }

  /// Reads the one load a payment change re-synced on the server. Never throws:
  /// the payment change is already confirmed, so failing here would report an
  /// error for a change that happened (and a retry would record the money
  /// twice). If the read fails the load in memory is stale until the next
  /// refresh. Returns null for a payment that is not against a load.
  Future<LoadEntry?> _readLoadAfterPaymentChange(String loadId) async {
    if (loadId.isEmpty) return null;
    try {
      final row = await _dataSource.fetchLoad(loadId);
      return row == null ? null : LoadEntry.fromJson(row);
    } catch (_) {
      return null;
    }
  }

  void _applyConfirmedPayment(Payment confirmed) {
    final i = _payments.indexWhere((p) => p.id == confirmed.id);
    if (i >= 0) {
      _payments[i] = confirmed;
    } else {
      _payments.add(confirmed);
    }
  }

  /// Replaces a load by id; does nothing when it is not in memory.
  void _replaceLoadIfPresent(LoadEntry load) {
    final i = _loads.indexWhere((l) => l.id == load.id);
    if (i >= 0) _loads[i] = load;
  }

  List<Payment> paymentsForCustomer(String customerId) =>
      _payments.where((p) => p.customerId == customerId).toList()
        ..sort((a, b) => b.paidAt.compareTo(a.paidAt));

  // ── Expenses ─────────────────────────────────────────────────────────────
  Expense? expenseById(String id) =>
      _expenses.where((e) => e.id == id).firstOrNull;

  /// Adds a new expense. The server writes first; memory and listeners change
  /// only after it confirms, so a failed write leaves everything untouched and
  /// the error propagates unchanged.
  Future<void> createExpense(Expense expense) async {
    _requireWrite();
    final row = await _dataSource.insertExpense(expense.toJson());
    _applyConfirmedExpense(Expense.fromJson(row));
    _notify();
  }

  /// Edits an existing expense. Throws `StateError('This expense no longer
  /// exists')` (shown through `friendlyErrorMessage`) when the server has no
  /// live row with this id. Same confirm-then-apply rule as [createExpense].
  Future<void> updateExpense(Expense expense) async {
    _requireWrite();
    final row = await _dataSource.updateExpense(expense.toJson());
    _applyConfirmedExpense(Expense.fromJson(row));
    _notify();
  }

  Future<void> deleteExpense(String id) async {
    _requireWrite();
    await _dataSource.softDelete(QuarryCollection.expenses, id);
    // Server confirmed; the same synchronous step updates memory and notifies.
    _expenses.removeWhere((e) => e.id == id);
    _removeSalaryPaymentById(id);
    _notify();
  }

  /// Mirrors a server-confirmed expense into memory. Synchronous on purpose:
  /// it runs only after the data source's future has completed, with no await
  /// before the caller's `_notify()`, so memory can never run ahead of the
  /// server and no listener sees a half-applied state. Uses the row the server
  /// returned, not the form's input, so the in-memory copy equals the stored one.
  void _applyConfirmedExpense(Expense confirmed) {
    final i = _expenses.indexWhere((e) => e.id == confirmed.id);
    if (i >= 0) {
      _expenses[i] = confirmed;
    } else {
      _expenses.add(confirmed);
    }
    _expenses.sort((a, b) => b.spentAt.compareTo(a.spentAt));
    _mirrorSalaryPayment(confirmed);
  }

  /// In-memory twin of the server trigger `sync_salary_payment` (migration
  /// 0011), which is the source of truth. The mirror shares the expense's id.
  /// A salary expense with a labour upserts that labour's entry (moving it if
  /// the labour changed); any other state retires the entry.
  void _mirrorSalaryPayment(Expense expense) {
    _removeSalaryPaymentById(expense.id);

    final targetIndex =
        expense.category == ExpenseCategory.salary &&
            expense.labourId.isNotEmpty
        ? _labour.indexWhere((l) => l.id == expense.labourId)
        : -1;
    if (targetIndex < 0) return;

    final payment = SalaryPayment(
      id: expense.id,
      amount: expense.amount,
      paidAt: expense.spentAt,
      note: expense.otHours > 0
          ? 'Salary expense (incl. OT)'
          : 'Salary expense',
    );
    final updated = [payment, ..._labour[targetIndex].payments]
      ..sort((a, b) => b.paidAt.compareTo(a.paidAt));
    _labour[targetIndex] = _labour[targetIndex].copyWith(payments: updated);
  }

  bool _removeSalaryPaymentById(String paymentId) {
    var removed = false;
    for (var j = 0; j < _labour.length; j++) {
      final payments = _labour[j].payments;
      if (payments.any((p) => p.id == paymentId)) {
        _labour[j] = _labour[j].copyWith(
          payments: payments.where((p) => p.id != paymentId).toList(),
        );
        removed = true;
      }
    }
    return removed;
  }

  /// Expenses recorded on a given day.
  List<Expense> expensesOn(DateTime day) => _expenses.where((e) {
    return e.spentAt.year == day.year &&
        e.spentAt.month == day.month &&
        e.spentAt.day == day.day;
  }).toList();

  /// Total expenses on a given day.
  double totalExpensesOn(DateTime day) =>
      expensesOn(day).fold(0.0, (sum, e) => sum + e.amount);

  /// Grand total of all recorded expenses.
  double get totalExpenses => _expenses.fold(0.0, (sum, e) => sum + e.amount);

  // ── Labour ───────────────────────────────────────────────────────────────
  Labour? labourById(String id) => _labour.where((l) => l.id == id).firstOrNull;

  Future<void> saveLabour(Labour labour) async {
    _requireWrite();
    final i = _labour.indexWhere((l) => l.id == labour.id);
    final previous = i >= 0 ? _labour[i] : null;
    if (i >= 0) {
      _labour[i] = labour;
    } else {
      _labour.add(labour);
    }
    _labour.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    try {
      await _persistLabour();
    } catch (e) {
      if (i >= 0) {
        final j = _labour.indexWhere((l) => l.id == labour.id);
        if (j >= 0) _labour[j] = previous!;
      } else {
        _labour.removeWhere((l) => l.id == labour.id);
      }
      _labour.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      rethrow;
    }
    _notify();
  }

  Future<void> deleteLabour(String id) async {
    _requireWrite();
    await _dataSource.softDelete(QuarryCollection.labour, id);
    _labour.removeWhere((l) => l.id == id);
    _notify();
  }

  Future<void> recordLabourPayment(
    String labourId,
    SalaryPayment payment,
  ) async {
    _requireWrite();
    // The server decides, whether or not the labour is in memory.
    final createdRow = await _dataSource.recordLabourPayment({
      'id': payment.id,
      'labourId': labourId,
      'amount': payment.amount,
      'paidAt': payment.paidAt.toIso8601String(),
      'note': payment.note,
    });
    final created = SalaryPayment.fromJson(createdRow);

    // One synchronous block after the server's answer.
    final i = _labour.indexWhere((l) => l.id == labourId);
    if (i >= 0) {
      final updated = [
        created,
        ..._labour[i].payments.where((p) => p.id != created.id),
      ]..sort((a, b) => b.paidAt.compareTo(a.paidAt));
      _labour[i] = _labour[i].copyWith(payments: updated);
    }
    _notify();
  }

  /// Deletes a salary payment entered directly against a labour. The server
  /// refuses a payment that mirrors a salary expense and says so ("Delete the
  /// expense instead"); that message reaches the caller and nothing changes.
  Future<void> deleteLabourPayment(String labourId, String paymentId) async {
    _requireWrite();
    await _dataSource.deleteLabourPayment(labourId, paymentId);

    final i = _labour.indexWhere((l) => l.id == labourId);
    if (i >= 0) {
      final updated = _labour[i].payments
          .where((p) => p.id != paymentId)
          .toList();
      _labour[i] = _labour[i].copyWith(payments: updated);
    }
    _notify();
  }

  Future<void> _persistLabour() =>
      _dataSource.writeLabour(_labour.map((e) => e.toJson()).toList());

  /// Combined salary + overtime payout across all labour.
  double get totalLabourPay => _labour.fold(0.0, (sum, l) => sum + l.totalPay);

  // ── Recently deleted / restore / activity log ───────────────────────────

  Future<List<DeletedEntry>> fetchRecentlyDeleted() async {
    _requireWrite();
    final rows = await _dataSource.recentlyDeleted();
    return rows.map(DeletedEntry.fromRow).toList();
  }

  Future<void> restoreEntity(String entity, String recordId) async {
    _requireWrite();
    await _dataSource.restore(entity, recordId);
    await _load();
  }

  Future<List<AuditLogEntry>> fetchAuditLog({
    required int limit,
    required int offset,
    String? tableName,
    String? actorId,
  }) async {
    _requireWrite();
    final rows = await _dataSource.readAuditLog(
      limit: limit,
      offset: offset,
      tableName: tableName,
      actorId: actorId,
    );
    return rows.map(AuditLogEntry.fromRow).toList();
  }

  // ── Derived values ───────────────────────────────────────────────────────

  /// Total billed to a customer across all loads.
  double totalBilled(String customerId) => _loads
      .where((l) => l.customerId == customerId)
      .fold(0.0, (sum, l) => sum + l.totalAmount);

  /// Total money received from a customer.
  double totalCollected(String customerId) => _payments
      .where((p) => p.customerId == customerId)
      .fold(0.0, (sum, p) => sum + p.amount);

  /// Running outstanding balance = opening + billed − collected.
  double outstandingBalance(String customerId) {
    final customer = customerById(customerId);
    final opening = customer?.openingBalance ?? 0;
    return opening + totalBilled(customerId) - totalCollected(customerId);
  }

  List<LoadEntry> loadsForCustomer(String customerId) =>
      _loads.where((l) => l.customerId == customerId).toList();

  List<LoadEntry> loadsForTruck(String truckId) =>
      _loads.where((l) => l.truckId == truckId).toList();

  List<LoadEntry> loadsOn(DateTime day) => _loads.where((l) {
    return l.loadedAt.year == day.year &&
        l.loadedAt.month == day.month &&
        l.loadedAt.day == day.day;
  }).toList();

  /// Aggregate KPIs for a single day (used by the dashboard & daily report).
  DailySummary summaryFor(DateTime day) {
    final dayLoads = loadsOn(day);
    final dayPayments = _payments.where((p) {
      return p.paidAt.year == day.year &&
          p.paidAt.month == day.month &&
          p.paidAt.day == day.day;
    }).toList();

    final totalSales = dayLoads.fold(0.0, (sum, l) => sum + l.totalAmount);

    final byProduct = <String, ProductBreakdown>{};
    for (final l in dayLoads) {
      final b = byProduct.putIfAbsent(
        l.productId,
        () => ProductBreakdown(productId: l.productId),
      );
      b.loads += 1;
      b.quantity += l.quantity;
      b.amount += l.totalAmount;
    }

    double cash = 0, upi = 0, bank = 0, cheque = 0;
    for (final p in dayPayments) {
      switch (p.method) {
        case PaymentMethod.cash:
          cash += p.amount;
        case PaymentMethod.upi:
          upi += p.amount;
        case PaymentMethod.bank:
          bank += p.amount;
        case PaymentMethod.cheque:
          cheque += p.amount;
        case PaymentMethod.credit:
          break;
      }
    }

    final creditSales = dayLoads
        .where((l) => l.paymentStatus != PaymentStatus.paid)
        .fold(0.0, (sum, l) => sum + (l.totalAmount - l.paidAmount));

    return DailySummary(
      day: day,
      totalLoads: dayLoads.length,
      totalSales: totalSales,
      totalExpenses: totalExpensesOn(day),
      byProduct: byProduct,
      cashCollected: cash,
      upiCollected: upi,
      bankCollected: bank,
      chequeCollected: cheque,
      creditOutstanding: creditSales,
    );
  }

  /// Total outstanding across every customer.
  double get totalOutstanding =>
      _customers.fold(0.0, (sum, c) => sum + outstandingBalance(c.id));

  /// Sales totals per day over the last [days] days (oldest → newest).
  List<MapEntry<DateTime, double>> salesTrend(int days) {
    final now = DateTime.now();
    final result = <MapEntry<DateTime, double>>[];
    for (int i = days - 1; i >= 0; i--) {
      final day = DateTime(now.year, now.month, now.day - i);
      final total = loadsOn(day).fold(0.0, (sum, l) => sum + l.totalAmount);
      result.add(MapEntry(day, total));
    }
    return result;
  }

  // ── Server-side aggregate and paged reads ───────────────────────────────

  Future<Map<String, dynamic>> fetchDailySummary(DateTime day) async {
    final iso =
        '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
    final row = await _dataSource.readDailySummary(iso);
    if (row != null) return row;
    return {
      'day': iso,
      'total_loads': 0,
      'total_sales': 0,
      'total_expenses': 0,
      'cash_collected': 0,
      'upi_collected': 0,
      'bank_collected': 0,
      'cheque_collected': 0,
      'total_collected': 0,
      'credit_outstanding': 0,
      'net_profit': 0,
    };
  }

  Future<List<Map<String, dynamic>>> fetchProductBreakdown(DateTime day) async {
    final iso =
        '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
    return _dataSource.readProductBreakdown(iso);
  }

  Future<List<Map<String, dynamic>>> fetchSalesTrend(int days) =>
      _dataSource.readSalesTrend(days);

  Future<Map<String, dynamic>> fetchDashboardTotals() =>
      _dataSource.readDashboardTotals();

  static int overdueCustomersOf(Map<String, dynamic> totals) {
    final value = totals['overdue_customers'];
    if (value is! num) {
      throw StateError(
        'quarry_dashboard() did not return overdue_customers '
        '(is migration 0026 applied?).',
      );
    }
    return value.toInt();
  }

  Future<List<Map<String, dynamic>>> fetchCustomerBalances() =>
      _dataSource.readCustomerBalances();

  Future<List<LoadEntry>> fetchLoadsPage({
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
    final rows = await _dataSource.readLoadsPage(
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
    return rows.map((r) => LoadEntry.fromJson(r)).toList();
  }

  static const int maxSearchCustomerIds = 200;

  List<String>? _customerIdsMatchingName(String? searchQuery) {
    final query = searchQuery?.trim().toLowerCase() ?? '';
    if (query.isEmpty) return null;

    final matches =
        _customers.where((c) => c.name.toLowerCase().contains(query)).toList()
          ..sort((a, b) {
            final an = a.name.toLowerCase();
            final bn = b.name.toLowerCase();
            final ap = an.startsWith(query) ? 0 : 1;
            final bp = bn.startsWith(query) ? 0 : 1;
            if (ap != bp) return ap - bp;
            return an.compareTo(bn);
          });
    if (matches.isEmpty) return null;

    return matches
        .take(maxSearchCustomerIds)
        .map((c) => c.id)
        .toList(growable: false);
  }

  Future<List<Payment>> fetchPaymentsPage({
    required int offset,
    required int limit,
    String? customerId,
    String? method,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) async {
    final rows = await _dataSource.readPaymentsPage(
      offset: offset,
      limit: limit,
      customerId: customerId,
      method: method,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
      searchCustomerIds: _customerIdsMatchingName(searchQuery),
    );
    return rows.map((r) => Payment.fromJson(r)).toList();
  }

  Future<Map<String, dynamic>> fetchPaymentsSummary({
    String? customerId,
    String? method,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) => _dataSource.readPaymentsSummary(
    customerId: customerId,
    method: method,
    dateFrom: dateFrom,
    dateTo: dateTo,
    searchQuery: searchQuery,
    searchCustomerIds: _customerIdsMatchingName(searchQuery),
  );

  Future<List<Expense>> fetchExpensesPage({
    required int offset,
    required int limit,
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) async {
    final rows = await _dataSource.readExpensesPage(
      offset: offset,
      limit: limit,
      category: category,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
    );
    return rows.map((r) => Expense.fromJson(r)).toList();
  }

  Future<Map<String, dynamic>> fetchExpensesSummary({
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) => _dataSource.readExpensesSummary(
    category: category,
    dateFrom: dateFrom,
    dateTo: dateTo,
    searchQuery: searchQuery,
  );

  Future<List<LedgerEntry>> fetchCustomerLedgerPage({
    required String customerId,
    required int offset,
    required int limit,
    LedgerEntryType? type,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async {
    final rows = await _dataSource.readCustomerLedgerPage(
      customerId: customerId,
      offset: offset,
      limit: limit,
      type: type?.name,
      dateFrom: dateFrom,
      dateTo: dateTo,
    );
    return rows.map(LedgerEntry.fromJson).toList();
  }

  Future<Map<String, dynamic>?> fetchCustomerBalance(String customerId) =>
      _dataSource.readCustomerBalance(customerId);

  Future<List<TruckStats>> fetchTruckStats() => _dataSource.readTruckStats();

  Future<LoadEntry?> fetchLoad(String id) async {
    final row = await _dataSource.fetchLoad(id);
    return row == null ? null : LoadEntry.fromJson(row);
  }

  Future<Expense?> fetchExpense(String id) async {
    final row = await _dataSource.readExpense(id);
    return row == null ? null : Expense.fromJson(row);
  }

  Future<CustomerHistoryCounts> countCustomerHistory(String customerId) =>
      _dataSource.countCustomerHistory(customerId);

  Future<ExportChunk> fetchExportChunk(
    QuarryCollection collection, {
    ExportCursor? cursor,
    required int limit,
  }) => _dataSource.readExportChunk(collection, cursor: cursor, limit: limit);

  Future<int> countExportRows(QuarryCollection collection) =>
      _dataSource.countCollection(collection);

  // ── Legacy demo cleanup ────────────────────────────────────────────────

  Future<void> _purgeDemoData() async {
    await _dataSource.writeProducts(const []);
    await _dataSource.writeCustomers(const []);
    await _dataSource.writeTrucks(const []);
    await _dataSource.writeLoads(const []);
    await _dataSource.writePayments(const []);
    await _dataSource.writeExpenses(const []);
    await _dataSource.writeLabour(const []);
  }
}

/// Per-product aggregate for a day.
class ProductBreakdown {
  ProductBreakdown({required this.productId});
  final String productId;
  int loads = 0;
  double quantity = 0;
  double amount = 0;
}

/// Aggregated KPIs for a single day.
class DailySummary {
  DailySummary({
    required this.day,
    required this.totalLoads,
    required this.totalSales,
    required this.totalExpenses,
    required this.byProduct,
    required this.cashCollected,
    required this.upiCollected,
    required this.bankCollected,
    required this.chequeCollected,
    required this.creditOutstanding,
  });

  final DateTime day;
  final int totalLoads;
  final double totalSales;
  final double totalExpenses;
  final Map<String, ProductBreakdown> byProduct;
  final double cashCollected;
  final double upiCollected;
  final double bankCollected;
  final double chequeCollected;
  final double creditOutstanding;

  double get totalCollected =>
      cashCollected + upiCollected + bankCollected + chequeCollected;

  /// Sales minus expenses for the day. Can be negative on a loss day.
  double get netProfit => totalSales - totalExpenses;
}
