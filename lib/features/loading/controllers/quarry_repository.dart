import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../../dummy_data/seed_data.dart';
import 'local_store.dart';
import '../../customers/models/customer.dart';
import '../../../core/enums/enums.dart';
import '../models/load_entry.dart';
import '../../payments/models/payment.dart';
import '../../products/models/product.dart';
import '../../trucks/models/truck.dart';

/// Single source of operational truth for the whole app.
///
/// Holds all entities in memory, persists them to [LocalStore] as JSON, and
/// exposes derived values (customer balances, dashboard KPIs, report data)
/// computed from loads + payments. UI listens via [ChangeNotifier].
class QuarryRepository extends ChangeNotifier {
  QuarryRepository(this._store);

  final LocalStore _store;
  final _uuid = const Uuid();

  // ── Storage keys ──────────────────────────────────────────────────────
  static const _kProducts = 'products';
  static const _kCustomers = 'customers';
  static const _kTrucks = 'trucks';
  static const _kLoads = 'loads';
  static const _kPayments = 'payments';
  static const _kSeeded = 'seeded_v1';
  static const _kChallanSeq = 'challan_seq';

  // ── In-memory collections ─────────────────────────────────────────────
  final List<Product> _products = [];
  final List<Customer> _customers = [];
  final List<Truck> _trucks = [];
  final List<LoadEntry> _loads = [];
  final List<Payment> _payments = [];

  List<Product> get products => List.unmodifiable(_products);
  List<Product> get activeProducts => _products.where((p) => p.active).toList();
  List<Customer> get customers => List.unmodifiable(_customers);
  List<Truck> get trucks => List.unmodifiable(_trucks);
  List<LoadEntry> get loads => List.unmodifiable(_loads);
  List<Payment> get payments => List.unmodifiable(_payments);

  String newId() => _uuid.v4();

  Future<void> init() async {
    if (!_store.getBool(_kSeeded)) {
      await _seed();
      await _store.setBool(_kSeeded, true);
    }
    _load();
  }

  void _load() {
    _products
      ..clear()
      ..addAll(_store.readList(_kProducts).map(Product.fromJson));
    _customers
      ..clear()
      ..addAll(_store.readList(_kCustomers).map(Customer.fromJson));
    _trucks
      ..clear()
      ..addAll(_store.readList(_kTrucks).map(Truck.fromJson));
    _loads
      ..clear()
      ..addAll(_store.readList(_kLoads).map(LoadEntry.fromJson));
    _loads.sort((a, b) => b.loadedAt.compareTo(a.loadedAt));
    _payments
      ..clear()
      ..addAll(_store.readList(_kPayments).map(Payment.fromJson));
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
      _store.writeList(_kProducts, _products.map((e) => e.toJson()).toList());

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
      _store.writeList(_kCustomers, _customers.map((e) => e.toJson()).toList());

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
      _store.writeList(_kTrucks, _trucks.map((e) => e.toJson()).toList());

  // ── Loads ────────────────────────────────────────────────────────────────
  /// Generates the next challan number, e.g. LQ-2026-0042.
  Future<String> _nextChallanNumber() async {
    final seq = _store.getInt(_kChallanSeq) + 1;
    await _store.setInt(_kChallanSeq, seq);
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
      _store.writeList(_kLoads, _loads.map((e) => e.toJson()).toList());

  // ── Payments ─────────────────────────────────────────────────────────────
  Future<void> recordPayment(Payment payment) async {
    _payments.add(payment);
    await _persistPayments();
    notifyListeners();
  }

  Future<void> deletePayment(String id) async {
    _payments.removeWhere((p) => p.id == id);
    await _persistPayments();
    notifyListeners();
  }

  Future<void> _persistPayments() =>
      _store.writeList(_kPayments, _payments.map((e) => e.toJson()).toList());

  List<Payment> paymentsForCustomer(String customerId) =>
      _payments.where((p) => p.customerId == customerId).toList()
        ..sort((a, b) => b.paidAt.compareTo(a.paidAt));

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

  // ── Seed data ────────────────────────────────────────────────────────────
  /// Populates first-run demo data from [SeedData] (see lib/dummy_data).
  Future<void> _seed() async {
    final now = DateTime.now();

    final products = SeedData.products(newId, now);
    final customers = SeedData.customers(newId, now);
    final trucks = SeedData.trucks(newId, now);

    _products.addAll(products);
    _customers.addAll(customers);
    _trucks.addAll(trucks);

    await _persistProducts();
    await _persistCustomers();
    await _persistTrucks();

    for (final seed in SeedData.loads) {
      final product = products[seed.productIndex];
      final customer = customers[seed.customerIndex];
      final truck = trucks[seed.truckIndex];
      final total = seed.quantity * product.defaultRate;
      await createLoad(
        customerId: customer.id,
        truckId: truck.id,
        productId: product.id,
        driverName: truck.driverName,
        driverPhone: truck.driverPhone,
        quantity: seed.quantity,
        unit: product.unit.name,
        rate: product.defaultRate,
        totalAmount: total,
        paymentStatus: seed.paymentStatus,
        paymentMethod: seed.paymentMethod,
        paidAmount: seed.paidFull ? total : 0,
        loadedAt: now,
      );
    }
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
  final Map<String, ProductBreakdown> byProduct;
  final double cashCollected;
  final double upiCollected;
  final double bankCollected;
  final double chequeCollected;
  final double creditOutstanding;

  double get totalCollected =>
      cashCollected + upiCollected + bankCollected + chequeCollected;
}
