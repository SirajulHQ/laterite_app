import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/data/quarry_data_source.dart';
import '../../../core/utils/quarry_time.dart';
import '../../../core/utils/startup_probe.dart';
import '../../activity_log/model/audit_log_entry.dart';
import '../../customers/model/customer.dart';
import '../../customers/model/ledger_entry.dart';
import '../../../core/enums/enums.dart';
import '../model/load_entry.dart';
import '../../auth/model/permissions.dart';
import '../../expenses/model/bill_image_paths.dart';
import '../../expenses/model/expense.dart';
import '../../labour/model/attendance_day.dart';
import '../../labour/model/attendance_entry.dart';
import '../../labour/model/attendance_status.dart';
import '../../labour/model/labour.dart';
import '../../labour/model/labour_advance.dart';
import '../../labour/model/labour_history_counts.dart';
import '../../labour/model/overtime_entry.dart';
import '../../labour/model/payroll_parsing.dart';
import '../../labour/model/payroll_summary.dart';
import '../../labour/model/wage_ledger_entry.dart';
import '../../payments/model/payment.dart';
import '../../products/model/product.dart';
import '../../recently_deleted/model/deleted_entry.dart';
import '../../reports/model/daily_report.dart';
import '../../reports/model/product_report.dart';
import '../../reports/model/report_range.dart';
import '../../trucks/model/truck.dart';
import '../../trucks/model/truck_period_stats.dart';
import '../../trucks/model/truck_stats.dart';

/// Central state repository for quarry operations and data source calls.
class QuarryRepository extends ChangeNotifier {
  QuarryRepository(
    this._dataSource, {
    this.canWrite = false,
    this.dispatcherName = '',
  });

  final QuarryDataSource _dataSource;
  final _uuid = const Uuid();
  final bool canWrite;
  final String dispatcherName;

  void _requireWrite() {
    if (!canWrite) throw const PermissionDenied();
  }

  bool _disposed = false;

  // ── In-memory master data ─────────────────────────────────────────────
  final List<Product> _products = [];
  final List<Customer> _customers = [];
  final List<Truck> _trucks = [];
  // Master data only. Loads, payments and expenses are never held in memory;
  // screens read them from the server.
  final List<Labour> _labour = [];

  List<Product> get products => List.unmodifiable(_products);
  List<Product> get activeProducts => _products.where((p) => p.active).toList();
  List<Customer> get customers => List.unmodifiable(_customers);
  List<Truck> get trucks => List.unmodifiable(_trucks);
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
    // Only the master data is read: products, customers, trucks and labour
    // (with its salary payments), in parallel, 5 requests in all. Loads,
    // payments and expenses are never read here; screens page them from the
    // server. Nothing is applied until all four reads have answered, so a
    // failed read leaves the previous state untouched and its error reaches
    // the caller unchanged.
    final results = await Future.wait<List<Map<String, dynamic>>>([
      probe.measure('products', _dataSource.readProducts, rows: count),
      probe.measure('customers', _dataSource.readCustomers, rows: count),
      probe.measure('trucks', _dataSource.readTrucks, rows: count),
      probe.measure(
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
      ),
    ]);
    probe.finish();
    final products = results[0];
    final customers = results[1];
    final trucks = results[2];
    final labour = results[3];

    _products
      ..clear()
      ..addAll(products.map(Product.fromJson));
    _customers
      ..clear()
      ..addAll(customers.map(Customer.fromJson));
    _trucks
      ..clear()
      ..addAll(trucks.map(Truck.fromJson));
    _labour
      ..clear()
      ..addAll(labour.map(Labour.fromJson));
    _labour.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    _notify();
  }

  Future<void> _reloadLabour({bool notify = true}) async {
    final rows = await _dataSource.readLabour();
    final replacement = rows.map(Labour.fromJson).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _labour
      ..clear()
      ..addAll(replacement);
    if (notify) _notify();
  }

  // ── Lookups ─────────────────────────────────────────────────────────────
  Product? productById(String id) =>
      _products.where((p) => p.id == id).firstOrNull;
  Customer? customerById(String id) =>
      _customers.where((c) => c.id == id).firstOrNull;
  Truck? truckById(String id) => _trucks.where((t) => t.id == id).firstOrNull;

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
    // Opening balances were retired in 0049. Normalize old callers and local
    // stored models before the optimistic write reaches either data source.
    customer = customer.copyWith(openingBalance: 0);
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
    List<String> labourIds = const [],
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
      'labourIds': List<String>.of(labourIds),
      'dispatcherName': dispatcherName,
      'notes': notes,
      'loadedAt': (loadedAt ?? DateTime.now()).toIso8601String(),
    };

    // The server creates the load, allocates the challan number, records any
    // money collected at loading and reconciles the payment status, all in one
    // transaction. The row it returns is the truth. Loads and payments are not
    // held in memory: screens read them from the server when this notifies.
    final createdRow = await _dataSource.createLoad(input);
    final load = LoadEntry.fromJson(createdRow);
    _notify();
    return load;
  }

  /// Edits a load and returns it as the server now holds it.
  ///
  /// Throws `StateError('This load no longer exists')` when the server has no
  /// live row with this id. A failed update notifies nothing.
  ///
  /// The row the update itself answers with is NOT used. When an edit changes
  /// the quantity or total, a database trigger then re-derives the load's
  /// payment status from its payments, and that happens after the statement
  /// has built its answer, so the answer can still show the old status. The
  /// load is therefore read again by id, and that row is what is returned.
  /// Listeners are told once, after the re-read. If the re-read itself fails
  /// the edit has been saved, so listeners are still told (screens refresh
  /// from the server) and the error is passed on.
  Future<LoadEntry> updateLoad(LoadEntry load) async {
    _requireWrite();
    await _dataSource.updateLoad(load.toJson());
    try {
      final row = await _dataSource.fetchLoad(load.id);
      if (row == null) throw StateError('This load no longer exists');
      return LoadEntry.fromJson(row);
    } finally {
      _notify();
    }
  }

  /// Soft-deletes on the server (which also retires the load's payments), then
  /// notifies. A failed delete notifies nothing.
  Future<void> deleteLoad(String id) async {
    _requireWrite();
    await _dataSource.softDelete(QuarryCollection.loads, id);
    _notify();
  }

  // ── Payments ─────────────────────────────────────────────────────────────
  /// Records money against one unpaid load. Migration 0049 and the repository
  /// both require a load id; the server atomically refuses overpayment and
  /// re-syncs that load's status and paid amount. A failure notifies nothing.
  Future<void> recordPayment(Payment payment) async {
    _requireWrite();
    if (payment.loadId.trim().isEmpty) {
      throw StateError('Choose an unpaid challan');
    }
    await _dataSource.recordPayment(payment.toJson());
    _notify();
  }

  /// Soft-deletes a payment on the server (the RPC re-syncs the load in the
  /// same transaction). The server is the judge: a payment that is missing or
  /// already deleted comes back as the server's own error, which reaches the
  /// caller untouched, with nothing notified.
  Future<void> deletePayment(String id) async {
    _requireWrite();
    await _dataSource.softDeletePayment(id);
    _notify();
  }

  // ── Expenses ─────────────────────────────────────────────────────────────
  /// Adds a new expense. The server writes first; the labour salary history
  /// (kept in memory) and listeners change only after it confirms, so a failed
  /// write leaves everything untouched and the error propagates unchanged.
  Future<void> createExpense(Expense expense) async {
    _requireWrite();
    final upload = await _uploadNewBillImage(expense);
    final Map<String, dynamic> row;
    try {
      row = await _dataSource.insertExpense(upload.expense.toJson());
    } catch (_) {
      await _discardBillImage(upload.uploaded);
      rethrow;
    }
    final created = Expense.fromJson(row);
    if (created.category != ExpenseCategory.salary) {
      _notify();
      return;
    }
    try {
      await _reloadLabour(notify: false);
    } finally {
      // The expense is committed even if the authoritative refresh fails.
      _notify();
    }
  }

  /// Edits an existing expense. Throws `StateError('This expense no longer
  /// exists')` (shown through `friendlyErrorMessage`) when the server has no
  /// live row with this id. Same confirm-then-apply rule as [createExpense].
  Future<void> updateExpense(Expense expense) async {
    _requireWrite();
    final previous = await fetchExpense(expense.id);
    final upload = await _uploadNewBillImage(expense);
    final Map<String, dynamic> row;
    try {
      row = await _dataSource.updateExpense(upload.expense.toJson());
    } catch (_) {
      await _discardBillImage(upload.uploaded);
      rethrow;
    }
    final updated = Expense.fromJson(row);
    // The photo was replaced or removed: drop the old stored copy.
    final oldPhoto = previous?.billImagePath ?? '';
    if (BillImagePaths.isStored(oldPhoto) &&
        oldPhoto != updated.billImagePath) {
      await _discardBillImage(oldPhoto);
    }
    final affectsSalary =
        previous?.category == ExpenseCategory.salary ||
        updated.category == ExpenseCategory.salary;
    if (!affectsSalary) {
      _notify();
      return;
    }
    try {
      await _reloadLabour(notify: false);
    } finally {
      _notify();
    }
  }

  /// Uploads a photo picked on this phone so every member of the quarry can
  /// see it, and returns the expense pointing at the stored copy. A photo
  /// already stored (or none) passes through unchanged, as does an old device
  /// path whose file is not on this phone.
  Future<({Expense expense, String? uploaded})> _uploadNewBillImage(
    Expense expense,
  ) async {
    final path = expense.billImagePath;
    if (!BillImagePaths.isDevicePath(path)) {
      return (expense: expense, uploaded: null);
    }
    final stored = await _dataSource.uploadBillImage(
      expenseId: expense.id,
      devicePath: path,
    );
    if (stored == null || stored == path) {
      return (expense: expense, uploaded: null);
    }
    return (expense: expense.copyWith(billImagePath: stored), uploaded: stored);
  }

  /// Best-effort removal: a leftover photo is wasted space, never a reason to
  /// fail a save the user already made.
  Future<void> _discardBillImage(String? storedPath) async {
    if (storedPath == null || !BillImagePaths.isStored(storedPath)) return;
    _billUrls.remove(storedPath);
    try {
      await _dataSource.removeBillImage(storedPath);
    } catch (_) {}
  }

  /// Signed URLs by stored path, reused until shortly before they expire so
  /// scrolling back to a photo does not sign it again.
  final Map<String, ({String url, DateTime until})> _billUrls = {};

  /// A URL to show a bill photo from. Device paths and URLs come back as is.
  Future<String> billImageUrl(String path) async {
    if (!BillImagePaths.isStored(path)) return path;
    final cached = _billUrls[path];
    if (cached != null && DateTime.now().isBefore(cached.until)) {
      return cached.url;
    }
    final url = await _dataSource.billImageUrl(path);
    _billUrls[path] = (
      url: url,
      until: DateTime.now().add(const Duration(minutes: 50)),
    );
    return url;
  }

  Future<void> deleteExpense(String id) async {
    _requireWrite();
    final previous = await fetchExpense(id);
    await _dataSource.softDelete(QuarryCollection.expenses, id);
    if (previous?.category != ExpenseCategory.salary) {
      _notify();
      return;
    }
    try {
      await _reloadLabour(notify: false);
    } finally {
      _notify();
    }
  }

  // ── Labour ───────────────────────────────────────────────────────────────
  Labour? labourById(String id) => _labour.where((l) => l.id == id).firstOrNull;

  Future<void> saveLabour(Labour labour) async {
    _requireWrite();

    final i = _labour.indexWhere((worker) => worker.id == labour.id);
    final previous = i >= 0 ? _labour[i] : null;
    if (i >= 0) {
      _labour[i] = labour;
    } else {
      _labour.add(labour);
    }
    _sortLabour();
    try {
      final row = await _dataSource.saveLabourWorker({
        'id': labour.id,
        'name': labour.name,
        'phone': labour.phone,
        'role': labour.role,
        'wageType': labour.wageType.wireName,
        'wageRate': labour.wageRate,
        'wageEffectiveFrom': labour.wageEffectiveFrom == null
            ? null
            : PayrollParsing.dateWire(labour.wageEffectiveFrom!),
        'otRate': labour.otRate,
      });
      var authoritative = Labour.fromJson(row);
      // save_labour_worker returns the worker row, not the temporary embedded
      // compatibility history still required only by CSV export. Preserve that
      // mirror until the export moves to a bounded source.
      authoritative = authoritative.copyWith(
        payments: previous?.payments ?? labour.payments,
      );
      final savedIndex = _labour.indexWhere(
        (worker) => worker.id == authoritative.id,
      );
      if (savedIndex >= 0) {
        _labour[savedIndex] = authoritative;
      } else {
        _labour.add(authoritative);
      }
      _sortLabour();
    } catch (_) {
      if (previous != null) {
        final rollbackIndex = _labour.indexWhere(
          (worker) => worker.id == labour.id,
        );
        if (rollbackIndex >= 0) _labour[rollbackIndex] = previous;
      } else {
        _labour.removeWhere((worker) => worker.id == labour.id);
      }
      _sortLabour();
      rethrow;
    }
    _notify();
  }

  void _sortLabour() => _labour.sort(
    (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
  );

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
    // A direct wage payment (Cash Advance button, manual ledger entry) goes
    // straight to salary_payments — it is NOT an operating expense and must
    // not appear on the Expenses page.
    _requireWrite();
    final row = await _dataSource.payLabourWages({
      'id': payment.id,
      'labourId': labourId,
      'amount': payment.amount,
      'paidAt': payment.paidAt.toIso8601String(),
      'note': payment.note,
    });
    SalaryPayment.fromJson(row);
    try {
      await _reloadLabour(notify: false);
    } finally {
      _notify();
    }
  }

  Future<SalaryPayment> payLabourWages(
    String labourId,
    SalaryPayment payment,
  ) async {
    _requireWrite();

    // Pay Wages routes through createExpense so the payment shows up on the
    // Expenses page (category=salary). The existing expenses→salary_payments
    // trigger handles the salary_payments mirror, settles_through
    // classification and OT reset — the same path as the salary expense form.
    final labour = labourById(labourId);
    final expense = Expense(
      id: payment.id,
      category: ExpenseCategory.salary,
      title: labour?.name ?? '',
      amount: payment.amount,
      labourId: labourId,
      notes: payment.note,
      spentAt: payment.paidAt,
      createdAt: payment.paidAt,
      // Carry OT breakdown from the payroll summary so the detail page can
      // show Base salary / OT hours / OT rate / OT pay correctly.
      otHours: payment.otHours,
      hourlyRate: payment.otRate,
    );
    await createExpense(expense);

    // createExpense already reloads labour and notifies; find the mirrored
    // salary payment by id and return it.
    final mirrored = labourById(
      labourId,
    )?.payments.where((p) => p.id == payment.id).firstOrNull;
    return mirrored ??
        SalaryPayment(
          id: payment.id,
          labourId: labourId,
          amount: payment.amount,
          paidAt: payment.paidAt,
          note: payment.note,
        );
  }

  /// Deletes a salary payment entered directly against a labour. The server
  /// refuses a payment that mirrors a salary expense and says so ("Delete the
  /// expense instead"); that message reaches the caller and nothing changes.
  Future<void> deleteLabourPayment(String labourId, String paymentId) async {
    _requireWrite();
    await _dataSource.deleteLabourPayment(labourId, paymentId);
    try {
      await _reloadLabour(notify: false);
    } finally {
      _notify();
    }
  }

  Future<List<PayrollSummary>> fetchLabourPayrollSummary(DateTime asOf) async {
    final rows = await _dataSource.readLabourPayrollSummary(
      PayrollParsing.dateWire(asOf),
    );
    return rows.map(PayrollSummary.fromJson).toList();
  }

  Future<List<AttendanceDay>> fetchLabourAttendanceMonth({
    required String labourId,
    required DateTime month,
  }) async {
    final rows = await _dataSource.readLabourAttendanceMonth(
      labourId: labourId,
      month: PayrollParsing.dateWire(month),
    );
    return rows.map(AttendanceDay.fromJson).toList();
  }

  Future<List<WageLedgerEntry>> fetchLabourWageLedgerPage({
    required String labourId,
    required DateTime asOf,
    required int offset,
    required int limit,
  }) async {
    final today = QuarryTime.today();
    final asOfDay = DateTime(asOf.year, asOf.month, asOf.day);
    if (asOfDay.isAfter(today)) {
      throw StateError('Payroll as-of date cannot be in the future');
    }
    if (limit < 1 || limit > 199 || offset < 0) {
      throw StateError('Invalid ledger page');
    }
    final rows = await _dataSource.readLabourWageLedgerPage(
      labourId: labourId,
      asOf: PayrollParsing.dateWire(asOf),
      offset: offset,
      limit: limit,
    );
    return rows.map(WageLedgerEntry.fromJson).toList();
  }

  Future<LabourHistoryCounts> countLabourHistory(String labourId) async {
    final row = await _dataSource.countLabourHistory(labourId);
    return LabourHistoryCounts.fromJson(row);
  }

  Future<List<SalaryPayment>> fetchSalaryPaymentsPage({
    required String labourId,
    required int offset,
    required int limit,
  }) async {
    if (limit < 1 || limit > 199 || offset < 0) {
      throw StateError('Invalid salary payment page');
    }
    final rows = await _dataSource.readSalaryPaymentsPage(
      labourId: labourId,
      offset: offset,
      limit: limit,
    );
    return rows.map(SalaryPayment.fromJson).toList();
  }

  Future<AttendanceEntry?> setLabourAttendance({
    required String labourId,
    required DateTime date,
    required AttendanceStatus? status,
  }) async {
    _requireWrite();
    final row = await _dataSource.setLabourAttendance(
      labourId: labourId,
      date: PayrollParsing.dateWire(date),
      status: status?.name,
    );
    _notify();
    return row == null ? null : AttendanceEntry.fromJson(row);
  }

  Future<OvertimeEntry> logLabourOvertime(OvertimeEntry entry) async {
    _requireWrite();
    final row = await _dataSource.logLabourOvertime({
      'id': entry.id,
      'labourId': entry.labourId,
      'workDate': PayrollParsing.dateWire(entry.workDate),
      'hours': entry.hours,
      'rate': entry.rate,
      'note': entry.note,
    });
    _notify();
    return OvertimeEntry.fromJson(row);
  }

  Future<OvertimeEntry> deleteLabourOvertime(String id) async {
    _requireWrite();
    final row = await _dataSource.deleteLabourOvertime(id);
    _notify();
    return OvertimeEntry.fromJson(row);
  }

  Future<OvertimeEntry> restoreLabourOvertime(String id) async {
    _requireWrite();
    final row = await _dataSource.restoreLabourOvertime(id);
    _notify();
    return OvertimeEntry.fromJson(row);
  }

  Future<LabourAdvance> recordLabourAdvance(LabourAdvance advance) async {
    _requireWrite();
    final row = await _dataSource.recordLabourAdvance({
      'id': advance.id,
      'labourId': advance.labourId,
      'advanceDate': PayrollParsing.dateWire(advance.advanceDate),
      'amount': advance.amount,
      'method': advance.method.name,
      'note': advance.note,
    });
    final created = LabourAdvance.fromJson(row);

    // Mirror the advance into Expenses so it appears on the Expenses page.
    // We use category=salary with labourId='' so the expenses→salary_payments
    // trigger's salary-mirror branch is skipped (it only fires when labourId
    // is non-null), avoiding double-counting in payroll. A distinct id is
    // generated so the advance and the expense record don't collide.
    final labour = labourById(advance.labourId);
    final methodLabel = advance.method == PaymentMethod.cash ? 'Cash' : 'UPI';
    final noteText = [
      'Cash Advance · $methodLabel',
      if (advance.note.isNotEmpty) advance.note,
    ].join(' · ');
    final advanceExpense = Expense(
      id: newId(),
      category: ExpenseCategory.salary,
      title: labour?.name ?? '',
      amount: advance.amount,
      labourId: '', // empty → trigger skips salary-payments mirror
      notes: noteText,
      spentAt: QuarryTime.noonUtc(advance.advanceDate),
      createdAt: DateTime.now(),
    );
    try {
      await _dataSource.insertExpense(advanceExpense.toJson());
    } catch (_) {
      // Expense mirroring is best-effort — the advance itself succeeded.
    }

    _notify();
    return created;
  }

  Future<LabourAdvance> deleteLabourAdvance(String id) async {
    _requireWrite();
    final row = await _dataSource.deleteLabourAdvance(id);
    _notify();
    return LabourAdvance.fromJson(row);
  }

  Future<LabourAdvance> restoreLabourAdvance(String id) async {
    _requireWrite();
    final row = await _dataSource.restoreLabourAdvance(id);
    _notify();
    return LabourAdvance.fromJson(row);
  }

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
    List<String>? tableNames,
    String? actorId,
    String? action,
    DateTime? from,
    DateTime? to,
  }) async {
    _requireWrite();
    final rows = await _dataSource.readAuditLog(
      limit: limit,
      offset: offset,
      tableNames: tableNames,
      actorId: actorId,
      action: action,
      from: from,
      to: to,
    );
    return rows.map(AuditLogEntry.fromRow).toList();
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

  // ── Date-range reports (never cached, like loads/payments/expenses) ──────
  //
  // Identical in-flight requests for the same range share one data-source call:
  // the pending future is kept in a small map keyed by range and shape, and
  // reused by any caller that arrives while it is outstanding. The range is
  // validated on the client first, throwing the server's own message without
  // touching the data source; the server stays the authority.
  final Map<String, Future<DailyReport>> _dailyReportInFlight = {};
  final Map<String, Future<ProductReport>> _productReportInFlight = {};

  Future<DailyReport> fetchDailyReport(ReportRange range) {
    final message = range.validate();
    if (message != null) return Future.error(StateError(message));
    return _coalesce(
      _dailyReportInFlight,
      range.cacheKey,
      () => _dataSource.readDailyReportRange(range),
    );
  }

  Future<ProductReport> fetchProductReport(ReportRange range) {
    final message = range.validate();
    if (message != null) return Future.error(StateError(message));
    return _coalesce(
      _productReportInFlight,
      range.cacheKey,
      () => _dataSource.readProductReportRange(range),
    );
  }

  static Future<T> _coalesce<T>(
    Map<String, Future<T>> inFlight,
    String key,
    Future<T> Function() start,
  ) {
    final existing = inFlight[key];
    if (existing != null) return existing;
    final future = start();
    inFlight[key] = future;
    // The cleanup runs on a derived future; ignore its copy of any error so a
    // failed read is reported once (through the future returned to the caller)
    // and never leaks as an unhandled rejection.
    future.whenComplete(() {
      if (identical(inFlight[key], future)) inFlight.remove(key);
    }).ignore();
    return future;
  }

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

  Future<Map<String, dynamic>> fetchLoadsSummary({
    String? customerId,
    String? productId,
    String? truckId,
    String? paymentStatus,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) => _dataSource.readLoadsSummary(
    customerId: customerId,
    productId: productId,
    truckId: truckId,
    paymentStatus: paymentStatus,
    dateFrom: dateFrom,
    dateTo: dateTo,
    searchQuery: searchQuery,
  );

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

  Future<List<LoadEntry>> fetchUnpaidLoadsPage({
    required String customerId,
    required int offset,
    required int limit,
  }) async {
    final rows = await _dataSource.readUnpaidLoadsPage(
      customerId: customerId,
      offset: offset,
      limit: limit,
    );
    return rows.map(LoadEntry.fromJson).toList();
  }

  Future<List<Payment>> fetchLoadPaymentsPage({
    required String loadId,
    required int offset,
    required int limit,
  }) async {
    final rows = await _dataSource.readLoadPaymentsPage(
      loadId: loadId,
      offset: offset,
      limit: limit,
    );
    return rows.map(Payment.fromJson).toList();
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
    String? truckId,
  }) async {
    final rows = await _dataSource.readExpensesPage(
      offset: offset,
      limit: limit,
      category: category,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
      truckId: truckId,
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

  /// Per-truck trips, earnings and linked expenses over [range]. The Trucks
  /// list and the truck detail both pass the current IST month, so the trip
  /// counts they show agree.
  Future<List<TruckPeriodStats>> fetchTruckStatsRange(ReportRange range) {
    final message = range.validate();
    if (message != null) return Future.error(StateError(message));
    return _dataSource.readTruckStatsRange(range);
  }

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
