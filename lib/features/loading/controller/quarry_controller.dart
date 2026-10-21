import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/data/quarry_data_source.dart';
import '../../customers/model/customer.dart';
import '../../../core/enums/enums.dart';
import '../model/load_entry.dart';
import '../../expenses/model/expense.dart';
import '../../labour/model/labour.dart';
import '../../payments/model/payment.dart';
import '../../products/model/product.dart';
import '../../trucks/model/truck.dart';

/// Single source of operational truth for the whole app.
///
/// Holds all entities in memory, persists them to [LocalStore] as JSON, and
/// exposes derived values (customer balances, dashboard KPIs, report data)
/// computed from loads + payments. UI listens via [ChangeNotifier].
class QuarryRepository extends ChangeNotifier {
  QuarryRepository(this._dataSource);

  /// Where data is read from and persisted to. Swappable between local storage
  /// and a remote API — the repository is agnostic to which one is in use.
  final QuarryDataSource _dataSource;
  final _uuid = const Uuid();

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

  Future<void> init() async {
    await _dataSource.initialize();
    // The app no longer ships demo/seed data. Installs created by an earlier
    // version may still have sample records persisted, so clear them exactly
    // once. Mark the install as seeded too, so nothing ever tries to re-seed.
    if (!await _dataSource.getDemoPurged()) {
      if (await _dataSource.getSeeded()) {
        await _purgeDemoData();
      }
      await _dataSource.setSeeded(true);
      await _dataSource.setDemoPurged(true);
    }
    await _load();
  }

  Future<void> _load() async {
    final products = await _dataSource.readProducts();
    final customers = await _dataSource.readCustomers();
    final trucks = await _dataSource.readTrucks();
    final loads = await _dataSource.readLoads();
    final payments = await _dataSource.readPayments();
    final expenses = await _dataSource.readExpenses();
    final labour = await _dataSource.readLabour();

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
    notifyListeners();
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
    final i = _products.indexWhere((p) => p.id == product.id);
    if (i >= 0) {
      _products[i] = product;
    } else {
      _products.add(product);
    }
    await _persistProducts();
    notifyListeners();
  }

  Future<void> deleteProduct(String id) async {
    _products.removeWhere((p) => p.id == id);
    await _persistProducts();
    notifyListeners();
  }

  Future<void> _persistProducts() =>
      _dataSource.writeProducts(_products.map((e) => e.toJson()).toList());

  // ── Customers ────────────────────────────────────────────────────────────
  Future<void> saveCustomer(Customer customer) async {
    final i = _customers.indexWhere((c) => c.id == customer.id);
    if (i >= 0) {
      _customers[i] = customer;
    } else {
      _customers.add(customer);
    }
    await _persistCustomers();
    notifyListeners();
  }

  Future<void> deleteCustomer(String id) async {
    _customers.removeWhere((c) => c.id == id);
    await _persistCustomers();
    notifyListeners();
  }

  Future<void> _persistCustomers() =>
      _dataSource.writeCustomers(_customers.map((e) => e.toJson()).toList());

  // ── Trucks ───────────────────────────────────────────────────────────────
  Future<void> saveTruck(Truck truck) async {
    final i = _trucks.indexWhere((t) => t.id == truck.id);
    if (i >= 0) {
      _trucks[i] = truck;
    } else {
      _trucks.add(truck);
    }
    await _persistTrucks();
    notifyListeners();
  }

  Future<void> deleteTruck(String id) async {
    _trucks.removeWhere((t) => t.id == id);
    await _persistTrucks();
    notifyListeners();
  }

  Future<void> _persistTrucks() =>
      _dataSource.writeTrucks(_trucks.map((e) => e.toJson()).toList());

  // ── Loads ────────────────────────────────────────────────────────────────
  /// Generates the next challan number, e.g. LQ-2026-0042.
  Future<String> _nextChallanNumber() async {
    final seq = await _dataSource.getChallanSeq() + 1;
    await _dataSource.setChallanSeq(seq);
    final year = DateTime.now().year;
    return 'LQ-$year-${seq.toString().padLeft(4, '0')}';
  }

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
    final challan = await _nextChallanNumber();
    final load = LoadEntry(
      id: newId(),
      customerId: customerId,
      truckId: truckId,
      productId: productId,
      driverName: driverName,
      driverPhone: driverPhone,
      quantity: quantity,
      unit: unit,
      rate: rate,
      totalAmount: totalAmount,
      paymentStatus: paymentStatus,
      paymentMethod: paymentMethod,
      paidAmount: paidAmount,
      notes: notes,
      loadedAt: loadedAt ?? DateTime.now(),
      challanNumber: challan,
    );
    _loads.insert(0, load);

    // If any money was collected at loading, record it as a payment so the
    // ledger and collections stay consistent.
    if (paidAmount > 0 && paymentMethod != PaymentMethod.credit) {
      _payments.add(
        Payment(
          id: newId(),
          customerId: customerId,
          loadId: load.id,
          amount: paidAmount,
          method: paymentMethod,
          notes: 'Collected at loading',
          paidAt: load.loadedAt,
        ),
      );
      await _persistPayments();
    }

    await _persistLoads();
    notifyListeners();
    return load;
  }

  Future<void> updateLoad(LoadEntry load) async {
    final i = _loads.indexWhere((l) => l.id == load.id);
    if (i >= 0) {
      _loads[i] = load;
      _loads.sort((a, b) => b.loadedAt.compareTo(a.loadedAt));
      await _persistLoads();
      notifyListeners();
    }
  }

  Future<void> deleteLoad(String id) async {
    _loads.removeWhere((l) => l.id == id);
    _payments.removeWhere((p) => p.loadId == id);
    await _persistLoads();
    await _persistPayments();
    notifyListeners();
  }

  Future<void> _persistLoads() =>
      _dataSource.writeLoads(_loads.map((e) => e.toJson()).toList());

  // ── Payments ─────────────────────────────────────────────────────────────
  Future<void> recordPayment(Payment payment) async {
    _payments.add(payment);
    await _persistPayments();
    // When a payment is collected against a specific load, keep that load's
    // paid amount and status in sync so the load reflects as Paid/Partial.
    await _syncLoadPaymentState(payment.loadId);
    notifyListeners();
  }

  Future<void> deletePayment(String id) async {
    final removed = _payments.where((p) => p.id == id).firstOrNull;
    _payments.removeWhere((p) => p.id == id);
    await _persistPayments();
    // Recompute the linked load's status after removing money against it.
    if (removed != null) await _syncLoadPaymentState(removed.loadId);
    notifyListeners();
  }

  /// Recomputes a load's [LoadEntry.paidAmount] and [LoadEntry.paymentStatus]
  /// from the payments linked to it, then persists if anything changed.
  ///
  /// This keeps the load's stored snapshot consistent with the money actually
  /// collected against it: collecting the full balance flips it to Paid, a
  /// part payment to Partial, and nothing collected back to Credit. No-op for
  /// payments that aren't tied to a specific load.
  Future<void> _syncLoadPaymentState(String loadId) async {
    if (loadId.isEmpty) return;
    final i = _loads.indexWhere((l) => l.id == loadId);
    if (i < 0) return;

    final load = _loads[i];
    final paid = _payments
        .where((p) => p.loadId == loadId)
        .fold(0.0, (sum, p) => sum + p.amount);

    final PaymentStatus status;
    if (paid >= load.totalAmount - 0.5) {
      status = PaymentStatus.paid;
    } else if (paid > 0.5) {
      status = PaymentStatus.partial;
    } else {
      status = PaymentStatus.credit;
    }

    // When fully paid, prefer the method of the payment that settled it over a
    // lingering "Credit" method so the record reads sensibly.
    final method =
        status == PaymentStatus.paid &&
            load.paymentMethod == PaymentMethod.credit
        ? (_payments
                  .where((p) => p.loadId == loadId)
                  .toList()
                  .lastOrNull
                  ?.method ??
              load.paymentMethod)
        : load.paymentMethod;

    if (load.paidAmount == paid &&
        load.paymentStatus == status &&
        load.paymentMethod == method) {
      return; // Nothing to change.
    }

    _loads[i] = load.copyWith(
      paidAmount: paid,
      paymentStatus: status,
      paymentMethod: method,
    );
    await _persistLoads();
  }

  Future<void> _persistPayments() =>
      _dataSource.writePayments(_payments.map((e) => e.toJson()).toList());

  List<Payment> paymentsForCustomer(String customerId) =>
      _payments.where((p) => p.customerId == customerId).toList()
        ..sort((a, b) => b.paidAt.compareTo(a.paidAt));

  // ── Expenses ─────────────────────────────────────────────────────────────
  Expense? expenseById(String id) =>
      _expenses.where((e) => e.id == id).firstOrNull;

  Future<void> saveExpense(Expense expense) async {
    final i = _expenses.indexWhere((e) => e.id == expense.id);
    if (i >= 0) {
      _expenses[i] = expense;
    } else {
      _expenses.add(expense);
    }
    _expenses.sort((a, b) => b.spentAt.compareTo(a.spentAt));
    await _persistExpenses();
    // Keep the linked labour salary-history entry in sync with this expense.
    await _syncSalaryPaymentForExpense(expense);
    notifyListeners();
  }

  Future<void> deleteExpense(String id) async {
    _expenses.removeWhere((e) => e.id == id);
    await _persistExpenses();
    // Remove any labour salary-history entry that mirrored this expense.
    final removed = _removeSalaryPaymentById(id);
    if (removed) await _persistLabour();
    notifyListeners();
  }

  /// Mirrors a salary expense into the target labour's salary history.
  ///
  /// The salary payment shares the expense's id, giving a 1:1 link: saving a
  /// salary expense upserts the matching payment, and switching an expense
  /// away from the salary category (or to a different labour) drops the stale
  /// one. Non-salary expenses simply clear any previously linked payment.
  Future<void> _syncSalaryPaymentForExpense(Expense expense) async {
    // Drop any existing mirror first so edits don't leave duplicates or
    // strand a payment on the wrong labour.
    final hadExisting = _removeSalaryPaymentById(expense.id);

    final isSalary = expense.category == ExpenseCategory.salary;
    final targetIndex = expense.labourId.isEmpty
        ? -1
        : _labour.indexWhere((l) => l.id == expense.labourId);

    if (isSalary && targetIndex >= 0) {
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
      await _persistLabour();
    } else if (hadExisting) {
      await _persistLabour();
    }
  }

  /// Removes a salary payment with [paymentId] from whichever labour holds it.
  /// Returns true if a payment was actually removed (in-memory only; caller
  /// persists).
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

  Future<void> _persistExpenses() =>
      _dataSource.writeExpenses(_expenses.map((e) => e.toJson()).toList());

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
    final i = _labour.indexWhere((l) => l.id == labour.id);
    if (i >= 0) {
      _labour[i] = labour;
    } else {
      _labour.add(labour);
    }
    _labour.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    await _persistLabour();
    notifyListeners();
  }

  Future<void> deleteLabour(String id) async {
    _labour.removeWhere((l) => l.id == id);
    await _persistLabour();
    notifyListeners();
  }

  /// Append a salary payment to a labour's history (kept newest-first) and
  /// persist. No-op if the labour no longer exists.
  Future<void> recordLabourPayment(
    String labourId,
    SalaryPayment payment,
  ) async {
    final i = _labour.indexWhere((l) => l.id == labourId);
    if (i < 0) return;
    final updated = [payment, ..._labour[i].payments]
      ..sort((a, b) => b.paidAt.compareTo(a.paidAt));
    _labour[i] = _labour[i].copyWith(payments: updated);
    await _persistLabour();
    notifyListeners();
  }

  /// Remove a single salary payment from a labour's history and persist.
  Future<void> deleteLabourPayment(String labourId, String paymentId) async {
    final i = _labour.indexWhere((l) => l.id == labourId);
    if (i < 0) return;
    final updated = _labour[i].payments
        .where((p) => p.id != paymentId)
        .toList();
    _labour[i] = _labour[i].copyWith(payments: updated);
    await _persistLabour();
    notifyListeners();
  }

  Future<void> _persistLabour() =>
      _dataSource.writeLabour(_labour.map((e) => e.toJson()).toList());

  /// Combined salary + overtime payout across all labour.
  double get totalLabourPay => _labour.fold(0.0, (sum, l) => sum + l.totalPay);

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

  // ── Legacy demo cleanup ────────────────────────────────────────────────
  /// Clears sample records persisted by an earlier version that shipped demo
  /// data. Runs at most once (gated by the demo-purged flag in [init]) and
  /// leaves every collection empty for a clean first-run experience.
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
