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

/// Single source of operational truth for the whole app.
///
/// Holds all entities in memory, persists them to [QuarryDataSource] as JSON,
/// and exposes derived values (customer balances, dashboard KPIs, report
/// data) computed from loads + payments. UI listens via [ChangeNotifier].
///
/// Built fresh for every signed-in session (see `AuthenticatedShell`) and
/// discarded on logout — nothing here is a singleton, so logging out and
/// signing back in as someone else never carries a stale row across.
class QuarryRepository extends ChangeNotifier {
  QuarryRepository(this._dataSource, {this.canWrite = false});

  /// Where data is read from and persisted to. Swappable between local
  /// storage and Supabase — the repository is agnostic to which one is in
  /// use, except for the few operations (creating a load, recording a
  /// payment, deleting anything) that a real backend has to treat
  /// differently from a bulk collection rewrite; see
  /// `lib/core/data/quarry_data_source.dart`.
  final QuarryDataSource _dataSource;
  final _uuid = const Uuid();

  /// Captured once at construction from the session that built this
  /// repository (see `RepositoryGate`) — a read-only user's role cannot
  /// change without a new session, and a new session gets a new repository.
  /// Defaults to false (fail closed) so a repository built without this
  /// param explicitly set never accidentally allows writes.
  final bool canWrite;

  /// Second line of defence behind UI gating (see
  /// `lib/features/auth/model/permissions.dart`) and server-side RLS/RPCs
  /// (docs/backend.md §5–§6). Every mutation calls this first, so a UI
  /// gating mistake throws a caught, user-facing [PermissionDenied] instead
  /// of the request ever reaching the data source.
  void _requireWrite() {
    if (!canWrite) throw const PermissionDenied();
  }

  /// Set by [dispose]. An async operation that is still in flight when the
  /// session ends (logout, or the widget holding this repository torn down)
  /// must not call `notifyListeners()` on its way out — there is nothing left
  /// listening, and in a future where something *does* add a disposed-check
  /// to `ChangeNotifier`, this guard is what keeps that safe. See [_notify].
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
    // The app no longer ships demo/seed data. Installs created by an earlier
    // version may still have sample records persisted, so clear them exactly
    // once. Mark the install as seeded too, so nothing ever tries to re-seed.
    // (A server-backed data source reports both flags as already-true and
    // never reaches the purge — there is no legacy local data to clear.)
    if (!await _dataSource.getDemoPurged()) {
      if (await _dataSource.getSeeded()) {
        await _purgeDemoData();
      }
      await _dataSource.setSeeded(true);
      await _dataSource.setDemoPurged(true);
    }
    await _load('init');
  }

  /// Re-fetches every collection from the data source and notifies listeners.
  ///
  /// Called by pull-to-refresh gestures on list pages. For a Supabase-backed
  /// source this hits the database; for a local source it re-reads
  /// SharedPreferences. Any error propagates to the caller (the
  /// RefreshIndicator will show it and leave the existing lists untouched).
  Future<void> refresh() => _load();

  Future<void> _load([String probeTitle = 'reload']) async {
    // Timing only; does nothing unless the app was started with
    // --dart-define=STARTUP_PROBE=true (see StartupProbe).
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
    // Pessimistic: persist first. Memory and listeners are only updated after
    // the data source confirms the write. If the write throws the in-memory
    // list is untouched and the exception propagates to the UI.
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
      // Roll back so the list reflects what the server actually holds.
      if (i >= 0) {
        _products[i] = previous!;
      } else {
        _products.removeWhere((p) => p.id == product.id);
      }
      rethrow;
    }
    _notify();
  }

  /// Soft-deletes through the data source first, so a rejected delete (or,
  /// for a server-backed source, a network failure) leaves memory untouched
  /// instead of showing the row as gone while it is still live.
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

    // The challan number is assigned here — by the `create_load` RPC for a
    // server-backed source, or by the equivalent local counter — never by
    // this method. See `QuarryDataSource.createLoad`.
    final createdRow = await _dataSource.createLoad(input);
    final load = LoadEntry.fromJson(createdRow);
    _loads.insert(0, load);
    _loads.sort((a, b) => b.loadedAt.compareTo(a.loadedAt));

    // If money was collected at loading, the data source already recorded it
    // as a real payment (server-side inside the same RPC transaction, or
    // locally inside LocalDataSource) — refetch rather than reconstruct one
    // by hand, so the in-memory ledger matches whatever was actually
    // persisted, including its id.
    if (paidAmount > 0 && paymentMethod != PaymentMethod.credit) {
      final rows = await _dataSource.readPayments();
      _payments
        ..clear()
        ..addAll(rows.map(Payment.fromJson));
    }

    _notify();
    return load;
  }

  Future<void> updateLoad(LoadEntry load) async {
    _requireWrite();
    final i = _loads.indexWhere((l) => l.id == load.id);
    if (i < 0) return;
    final previous = _loads[i];
    _loads[i] = load;
    _loads.sort((a, b) => b.loadedAt.compareTo(a.loadedAt));
    try {
      await _persistLoads();
    } catch (e) {
      // Restore the old row; re-sort to restore the previous order.
      final j = _loads.indexWhere((l) => l.id == load.id);
      if (j >= 0) _loads[j] = previous;
      _loads.sort((a, b) => b.loadedAt.compareTo(a.loadedAt));
      rethrow;
    }
    _notify();
  }

  Future<void> deleteLoad(String id) async {
    _requireWrite();
    // Cascades to this load's payments server-side (and in LocalDataSource);
    // the removals below just bring memory in line with that.
    await _dataSource.softDelete(QuarryCollection.loads, id);
    _loads.removeWhere((l) => l.id == id);
    _payments.removeWhere((p) => p.loadId == id);
    _notify();
  }

  Future<void> _persistLoads() =>
      _dataSource.writeLoads(_loads.map((e) => e.toJson()).toList());

  // ── Payments ─────────────────────────────────────────────────────────────
  Future<void> recordPayment(Payment payment) async {
    _requireWrite();
    final createdRow = await _dataSource.recordPayment(payment.toJson());
    final created = Payment.fromJson(createdRow);
    _payments.add(created);
    // Re-read the load rather than recompute its status locally — a
    // server-backed source has already synced it inside the same RPC
    // transaction that recorded the payment.
    await _resyncLoad(created.loadId);
    _notify();
  }

  Future<void> deletePayment(String id) async {
    _requireWrite();
    final removed = _payments.where((p) => p.id == id).firstOrNull;
    if (removed == null) return;
    await _dataSource.softDelete(QuarryCollection.payments, id);
    _payments.removeWhere((p) => p.id == id);
    await _resyncLoad(removed.loadId);
    _notify();
  }

  /// Replaces one load's in-memory row with whatever the data source
  /// currently holds for it. No-op for a general balance payment (no
  /// `loadId`) or if the load isn't loaded in memory.
  Future<void> _resyncLoad(String loadId) async {
    if (loadId.isEmpty) return;
    final row = await _dataSource.fetchLoad(loadId);
    if (row == null) return;
    final i = _loads.indexWhere((l) => l.id == loadId);
    if (i < 0) return;
    _loads[i] = LoadEntry.fromJson(row);
  }

  List<Payment> paymentsForCustomer(String customerId) =>
      _payments.where((p) => p.customerId == customerId).toList()
        ..sort((a, b) => b.paidAt.compareTo(a.paidAt));

  // ── Expenses ─────────────────────────────────────────────────────────────
  Expense? expenseById(String id) =>
      _expenses.where((e) => e.id == id).firstOrNull;

  Future<void> saveExpense(Expense expense) async {
    _requireWrite();
    // Pessimistic: stage the change in memory, persist, roll back on failure.
    final i = _expenses.indexWhere((e) => e.id == expense.id);
    final previous = i >= 0 ? _expenses[i] : null;
    // Stage: apply to memory so _persistExpenses sees the full correct list.
    if (i >= 0) {
      _expenses[i] = expense;
    } else {
      _expenses.add(expense);
    }
    _expenses.sort((a, b) => b.spentAt.compareTo(a.spentAt));
    try {
      await _persistExpenses();
      // Keep the linked labour salary-history entry in sync with this expense.
      await _syncSalaryPaymentForExpense(expense);
    } catch (e) {
      // Roll back the expense list to exactly what it was before the stage.
      if (i >= 0) {
        final j = _expenses.indexWhere((ex) => ex.id == expense.id);
        if (j >= 0) _expenses[j] = previous!;
      } else {
        _expenses.removeWhere((ex) => ex.id == expense.id);
      }
      _expenses.sort((a, b) => b.spentAt.compareTo(a.spentAt));
      rethrow;
    }
    _notify();
  }

  Future<void> deleteExpense(String id) async {
    _requireWrite();
    // A salary expense's mirrored salary-history entry is soft-deleted by the
    // server's own trigger as part of this same call (docs/backend.md §6);
    // the bookkeeping below only has to catch up the in-memory copy.
    await _dataSource.softDelete(QuarryCollection.expenses, id);
    _expenses.removeWhere((e) => e.id == id);
    final removed = _removeSalaryPaymentById(id);
    if (removed) await _persistLabour();
    _notify();
  }

  /// Mirrors a salary expense into the target labour's salary history.
  ///
  /// The salary payment shares the expense's id, giving a 1:1 link: saving a
  /// salary expense upserts the matching payment, and switching an expense
  /// away from the salary category (or to a different labour) drops the stale
  /// one. Non-salary expenses simply clear any previously linked payment.
  ///
  /// This only updates the in-memory copy. For a server-backed source the
  /// mirror itself is written by a trigger on `expenses`, never by the
  /// client — `_persistLabour()` below sends only `labour`'s real columns
  /// (name/phone/salary/ot_hours/ot_rate), which have not changed here, so it
  /// resolves to nothing being sent at all.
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
    // Cascades to this labour's salary history server-side; see
    // `soft_delete_labour` (docs/backend.md §6).
    await _dataSource.softDelete(QuarryCollection.labour, id);
    _labour.removeWhere((l) => l.id == id);
    _notify();
  }

  /// Append a salary payment to a labour's history (kept newest-first),
  /// recorded directly rather than mirrored from an expense — goes through
  /// `record_labour_payment` for a server-backed source
  /// (`QuarryDataSource.recordLabourPayment`), which is the one place other
  /// than the expense-mirror trigger that is allowed to write
  /// `salary_payments`. No-op if the labour no longer exists.
  Future<void> recordLabourPayment(
    String labourId,
    SalaryPayment payment,
  ) async {
    _requireWrite();
    final i = _labour.indexWhere((l) => l.id == labourId);
    if (i < 0) return;

    final createdRow = await _dataSource.recordLabourPayment({
      'id': payment.id,
      'labourId': labourId,
      'amount': payment.amount,
      'paidAt': payment.paidAt.toIso8601String(),
      'note': payment.note,
    });
    final created = SalaryPayment.fromJson(createdRow);

    final updated = [created, ..._labour[i].payments]
      ..sort((a, b) => b.paidAt.compareTo(a.paidAt));
    _labour[i] = _labour[i].copyWith(payments: updated);
    _notify();
  }

  /// Remove a single salary payment from a labour's history. Lets the data
  /// source's exception propagate uncaught if the entry is mirrored from a
  /// salary expense — the server refuses that (delete the expense instead,
  /// docs/backend.md §6) and the caller should hear about it, not have it
  /// silently do nothing.
  Future<void> deleteLabourPayment(String labourId, String paymentId) async {
    _requireWrite();
    final i = _labour.indexWhere((l) => l.id == labourId);
    if (i < 0) return;

    await _dataSource.deleteLabourPayment(labourId, paymentId);

    final updated = _labour[i].payments
        .where((p) => p.id != paymentId)
        .toList();
    _labour[i] = _labour[i].copyWith(payments: updated);
    _notify();
  }

  Future<void> _persistLabour() =>
      _dataSource.writeLabour(_labour.map((e) => e.toJson()).toList());

  /// Combined salary + overtime payout across all labour.
  double get totalLabourPay => _labour.fold(0.0, (sum, l) => sum + l.totalPay);

  // ── Recently deleted / restore / activity log (phase 3B) ────────────────
  //
  // Superuser-only, same as every other `_requireWrite()`-guarded method
  // above — these aren't mutations, but they are gated the same way because
  // only a superuser session should ever reach the screens that call them
  // (the UI hides the entry points for everyone else; see
  // `ReadOnlyFormGuard` on both screens for the second line of defence).

  Future<List<DeletedEntry>> fetchRecentlyDeleted() async {
    _requireWrite();
    final rows = await _dataSource.recentlyDeleted();
    return rows.map(DeletedEntry.fromRow).toList();
  }

  /// Restores one row previously returned by [fetchRecentlyDeleted].
  /// [entity]/[recordId] come straight off that row ([DeletedEntry.entity],
  /// [DeletedEntry.recordId]). A restore can cascade arbitrarily — a load
  /// brings back its payments and recomputes payment status server-side, a
  /// labour brings back its salary history, an expense's mirror trigger
  /// un-deletes its linked salary payment — so rather than special-case
  /// which collections each of the 8 entities might touch, this just
  /// refetches everything afterwards via the same [_load] every session
  /// start already uses. That is the only way to guarantee the dashboard,
  /// balances and payment statuses are all correct in every cascade case,
  /// and it is cheap enough for an action a superuser takes rarely.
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

  // ── Phase 5F: server-side aggregate reads ──────────────────────────────
  //
  // Thin wrappers that delegate to the data source so the UI never depends on
  // the full in-memory lists for derived totals. Once lists are paginated
  // (later steps) these values stay correct because they come from the server.

  /// Returns the daily summary for [day] from the server view, or a zero-filled
  /// map if no activity that day.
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

  /// Returns the per-product breakdown for [day] from the server view.
  Future<List<Map<String, dynamic>>> fetchProductBreakdown(DateTime day) async {
    final iso =
        '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
    return _dataSource.readProductBreakdown(iso);
  }

  /// Returns the sales trend for the last [days] days from the server RPC.
  Future<List<Map<String, dynamic>>> fetchSalesTrend(int days) =>
      _dataSource.readSalesTrend(days);

  /// Returns aggregate dashboard totals from the server RPC:
  /// `total_outstanding, total_expenses, total_labour_pay, total_loads,
  /// total_sales` and, last, `overdue_customers`. Read the last one through
  /// [overdueCustomersOf].
  Future<Map<String, dynamic>> fetchDashboardTotals() =>
      _dataSource.readDashboardTotals();

  /// The `overdue_customers` figure (customers owing more than 0.5) from a
  /// [fetchDashboardTotals] result. Throws if the key is missing instead of
  /// quietly reading it as 0: a server that has not had migration 0026 applied
  /// must show up as an error, not as "nobody owes anything".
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

  /// Returns all customer balances from the server view.
  Future<List<Map<String, dynamic>>> fetchCustomerBalances() =>
      _dataSource.readCustomerBalances();

  /// Returns one page of loads from the server, newest first, with optional
  /// server-side filters. Returns up to [limit]+1 items so the caller can
  /// detect end-of-list (fewer than [limit]+1 means no more pages).
  ///
  /// [searchQuery] is matched server-side against challan_number and
  /// driver_name (case-insensitive). Customer/product/truck name search is
  /// resolved to IDs by the caller (the in-memory master data for those
  /// entities is already full-load; matching IDs are passed as
  /// [customerId]/[productId] to narrow server results).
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

  /// Most customer ids a single text search may expand to.
  ///
  /// The payments text search has to cover the customer's *name*, which lives
  /// on another table, so matching names are resolved here against the
  /// full-load customer list and sent as an id list. Without a cap a one-letter
  /// query in a quarry with thousands of customers would build a request URL
  /// of unbounded length. 200 ids is roughly 7 KB of URL — comfortably inside
  /// any proxy limit — and a query that matches more than 200 customer names
  /// is not a search anyone is reading the results of anyway.
  ///
  /// The cap applies identically to the page read and the summary read (both
  /// go through [_customerIdsMatchingName]), so the list and the total always
  /// describe the same rows even when it bites.
  static const int maxSearchCustomerIds = 200;

  /// Ids of customers whose name contains [searchQuery], most relevant first
  /// (names that start with the query, then the rest, each alphabetically),
  /// capped at [maxSearchCustomerIds]. Null when there is nothing to match.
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

  /// Returns one page of payments from the server, newest first (paid_at desc,
  /// id desc), with optional server-side filters. Returns up to [limit]+1
  /// items so the caller can detect end-of-list.
  ///
  /// [dateFrom]/[dateTo] are inclusive days; the data source turns them into
  /// the half-open instant window. [searchQuery] is matched server-side
  /// against the payment's note and, via [_customerIdsMatchingName], against
  /// the customer's name.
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

  /// `{total_amount, total_count}` for every payment matching the same filters
  /// [fetchPaymentsPage] would apply — computed by the server over all rows,
  /// never by adding up the loaded page.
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

  /// Returns one page of expenses from the server, newest first (spent_at
  /// desc, id desc), with optional server-side filters. Returns up to
  /// [limit]+1 items so the caller can detect end-of-list.
  ///
  /// [category] is an [ExpenseCategory] name. [dateFrom]/[dateTo] are
  /// inclusive days; the data source turns them into the half-open instant
  /// window. [searchQuery] is matched server-side against title and notes.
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

  /// `{total_amount, total_count}` for every expense matching the same filters
  /// [fetchExpensesPage] would apply — computed by the server over all rows,
  /// never by adding up the loaded page. The amount is the sum of
  /// `expenses.amount`, the column the dashboard and reports also sum.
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

  /// Returns one page of a customer's merged ledger from the server, newest
  /// first, each entry carrying the customer's running balance after it.
  /// Returns up to [limit]+1 entries so the caller can detect end-of-list.
  ///
  /// [type] filters to loads or payments (null = both); [dateFrom]/[dateTo]
  /// are inclusive days. The running balance ignores both filters: it is the
  /// customer's real balance after that entry.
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

  /// The `v_customer_balances` row for one customer (`outstanding`,
  /// `total_billed`, `total_collected`, `opening_balance`, ...), straight from
  /// the server, or null if the customer is not visible.
  Future<Map<String, dynamic>?> fetchCustomerBalance(String customerId) =>
      _dataSource.readCustomerBalance(customerId);

  // ── Batch F step 7: reads that replace the full in-memory lists ──────────
  //
  // Read-only wrappers. They never touch the in-memory collections, and
  // nothing in the UI calls them yet.

  /// Live-load count and sales total for every truck that has loads. A truck
  /// missing from the result has no loads; see [TruckStats.forTruck].
  Future<List<TruckStats>> fetchTruckStats() => _dataSource.readTruckStats();

  /// One load by id from the server, or null if there is no live load with
  /// that id (never existed, deleted, or another quarry's).
  Future<LoadEntry?> fetchLoad(String id) async {
    final row = await _dataSource.fetchLoad(id);
    return row == null ? null : LoadEntry.fromJson(row);
  }

  /// One expense by id from the server, or null if there is no live expense
  /// with that id.
  Future<Expense?> fetchExpense(String id) async {
    final row = await _dataSource.readExpense(id);
    return row == null ? null : Expense.fromJson(row);
  }

  /// Exact numbers of live loads and payments for one customer, counted on the
  /// server. Throws on failure; never reports a failed count as zero.
  Future<CustomerHistoryCounts> countCustomerHistory(String customerId) =>
      _dataSource.countCustomerHistory(customerId);

  /// One keyset-paged chunk of loads, payments or expenses for the CSV
  /// export. Pass the previous chunk's [ExportChunk.next] as [cursor] (null for
  /// the first chunk); a null `next` means that was the last chunk.
  Future<ExportChunk> fetchExportChunk(
    QuarryCollection collection, {
    ExportCursor? cursor,
    required int limit,
  }) => _dataSource.readExportChunk(collection, cursor: cursor, limit: limit);

  /// How many live rows [collection] (loads, payments or expenses) has, counted
  /// on the server, for the export's progress bar.
  Future<int> countExportRows(QuarryCollection collection) =>
      _dataSource.countCollection(collection);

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
