import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../features/expenses/model/bill_image_paths.dart';
import '../../features/reports/model/daily_report.dart';
import '../../features/reports/model/product_report.dart';
import '../../features/reports/model/report_range.dart';
import '../../features/trucks/model/truck_period_stats.dart';
import '../../features/trucks/model/truck_stats.dart';
import '../utils/quarry_time.dart';
import 'local_store.dart';
import 'quarry_data_source.dart';

/// Local [QuarryDataSource] backed by [LocalStore] (`DATA_SOURCE=local`).
class LocalDataSource implements QuarryDataSource {
  LocalDataSource(this._store);

  final LocalStore _store;
  static const _uuid = Uuid();

  // Keys must match the original QuarryRepository constants.
  static const _kSeeded = 'seeded_v1';
  static const _kDemoPurged = 'demo_purged_v1';
  static const _kChallanSeq = 'challan_seq';
  static const _kReceiptSeqPrefix = 'receipt_seq_';
  static const _kPayrollMigrated = 'labour_payroll_v1_migrated';
  static const _kLabourAttendance = 'labour_attendance_v1';
  static const _kLabourOvertime = 'labour_overtime_v1';
  static const _kLabourAdvances = 'labour_advances_v1';
  static const _kSalaryPayments = 'salary_payments_v1';

  @override
  Future<void> initialize() async {
    if (!_store.getBool(_kPayrollMigrated)) {
      await _migrateLegacyPayroll();
    }
    // Expense and payment writes are separate local-store operations. Repair
    // their canonical mirror on every startup, even after the one-time legacy
    // migration has completed.
    await _reconcileSalaryExpenseMirrors();
  }

  Future<void> _migrateLegacyPayroll() async {
    final labour = _store.readList(QuarryCollection.labour.key);
    final paymentsById = <String, Map<String, dynamic>>{
      for (final row in _store.readList(_kSalaryPayments))
        if ((row['id'] ?? '').toString().isNotEmpty)
          row['id'].toString(): Map<String, dynamic>.from(row),
    };

    for (final worker in labour) {
      final labourId = (worker['id'] ?? '').toString();
      worker['role'] = (worker['role'] ?? 'Other').toString().trim().isEmpty
          ? 'Other'
          : worker['role'];
      worker['wageType'] = worker['wageType'] ?? 'daily';
      worker['wageRate'] = _num(worker['wageRate']);
      worker['legacyOtOpeningHours'] =
          worker['legacyOtOpeningHours'] ?? _num(worker['otHours']);
      worker['legacyOtOpeningRate'] =
          worker['legacyOtOpeningRate'] ?? _num(worker['otRate']);

      for (final raw in (worker['payments'] as List<dynamic>? ?? const [])) {
        if (raw is! Map) continue;
        final payment = Map<String, dynamic>.from(raw);
        final id = (payment['id'] ?? '').toString();
        if (id.isEmpty || paymentsById.containsKey(id)) continue;
        paymentsById[id] = {
          ...payment,
          'labourId': labourId,
          'createdAt': payment['createdAt'] ?? payment['paidAt'],
        };
      }
    }

    // Match migration 0050 before writing either collection. PostgreSQL orders
    // timestamptz values by instant, not by their original offset text.
    final today = _dayKey(QuarryTime.today());
    for (final payment in paymentsById.values) {
      final instant = _storedInstant(payment['paidAt']);
      if (instant == null) {
        throw StateError('Salary payment date is invalid');
      }
      if (_dayKey(QuarryTime.dayOfInstant(instant)).compareTo(today) > 0) {
        throw StateError(
          'Live future-dated salary payments must be corrected before payroll migration',
        );
      }
    }

    for (final worker in labour) {
      final labourId = (worker['id'] ?? '').toString();
      final rows =
          paymentsById.values
              .where((row) => row['labourId'] == labourId)
              .toList()
            ..sort(_salaryPaymentNewestFirst);
      if (rows.isNotEmpty &&
          !rows.any((row) => row['settlesThrough'] != null)) {
        rows.first['settlesThrough'] = _paymentDayKey(rows.first);
        worker['otHours'] = 0;
      }
    }

    final normalizedPayments = paymentsById.values.toList();
    _embedSalaryPayments(labour, normalizedPayments);
    await _store.writeList(_kSalaryPayments, normalizedPayments);
    await _store.writeList(QuarryCollection.labour.key, labour);
    await _store.setBool(_kPayrollMigrated, true);
  }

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

  /// Allocates the next payment receipt number locally, mirroring the server's
  /// per-quarry, per-year sequence (0041). The dev data source has one quarry,
  /// so the year-specific key is the only partition it needs.
  Future<String> _nextReceiptNumber() async {
    final year = QuarryTime.today().year;
    final key = '$_kReceiptSeqPrefix$year';
    final seq = _store.getInt(key) + 1;
    await _store.setInt(key, seq);
    return 'LQ-$year-R${seq.toString().padLeft(4, '0')}';
  }

  // ── Server-authoritative operations, done locally ──────────────────────

  @override
  Future<Map<String, dynamic>> createLoad(Map<String, dynamic> input) async {
    final seq = await getChallanSeq() + 1;
    await setChallanSeq(seq);
    final year = QuarryTime.today().year;
    final created = {
      ...input,
      'challanNumber': 'LQ-$year-${seq.toString().padLeft(4, '0')}',
    };
    // Freeze the product's name on the load, as the server does (0027).
    final products = await readProducts();
    final product = products
        .where((p) => p['id'] == created['productId'])
        .firstOrNull;
    created['productName'] = product?['name'] as String? ?? '';
    final labourIds =
        (created.remove('labourIds') as List<dynamic>? ?? const [])
            .map((value) => value.toString())
            .toList();
    if (labourIds.toSet().length != labourIds.length) {
      throw StateError('A labourer can only be assigned once');
    }
    final labour = await readLabour();
    created['labourAssignments'] = [
      for (final id in labourIds)
        if (labour.where((item) => item['id'] == id).firstOrNull
            case final item?)
          {'id': id, 'name': item['name'] as String? ?? ''}
        else
          throw StateError('Labour is not available in this quarry'),
    ];
    created['dispatcherName'] = created['dispatcherName'] ?? '';
    await _guardPerLoadPayrollDate(labourIds, created['loadedAt']);
    final loads = await readLoads();
    loads.insert(0, created);
    await writeLoads(loads);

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
        'receiptNumber': await _nextReceiptNumber(),
        'paidAt': created['loadedAt'],
      });
      await writePayments(payments);
    }

    return created;
  }

  @override
  Future<Map<String, dynamic>> recordPayment(Map<String, dynamic> input) async {
    final loadId = input['loadId'] as String? ?? '';
    if (loadId.isEmpty) throw StateError('Choose an unpaid challan');

    final loads = await readLoads();
    final load = loads.where((l) => l['id'] == loadId).firstOrNull;
    if (load == null || load['customerId'] != input['customerId']) {
      throw StateError('That load does not belong to this customer');
    }
    final amount = _num(input['amount']);
    final payments = await readPayments();
    final alreadyPaid = payments
        .where((p) => p['loadId'] == loadId)
        .fold(0.0, (sum, p) => sum + _num(p['amount']));
    final remaining = (_num(load['totalAmount']) - alreadyPaid)
        .clamp(0, double.infinity)
        .toDouble();
    if (amount > remaining + 0.005) {
      throw StateError('Payment exceeds the challan due');
    }

    // The receipt number is server-assigned (0041); mint it here for dev.
    final created = {...input, 'receiptNumber': await _nextReceiptNumber()};
    payments.add(created);
    await writePayments(payments);
    await fetchLoad(loadId); // same snapshot synchronization as the server
    return created;
  }

  @override
  Future<Map<String, dynamic>> softDeletePayment(String id) async {
    final payments = await readPayments();
    final index = payments.indexWhere((p) => p['id'] == id);
    if (index < 0) {
      throw StateError('Payment not found in this quarry, or already deleted');
    }
    final removed = payments.removeAt(index);
    await writePayments(payments);
    return Map<String, dynamic>.from(removed);
  }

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
  Future<Map<String, dynamic>> updateLoad(Map<String, dynamic> row) async {
    final loads = await readLoads();
    final index = loads.indexWhere((l) => l['id'] == row['id']);
    if (index < 0) {
      throw StateError('This load no longer exists');
    }
    final previous = loads[index];
    // These values are frozen at creation, including the ordered labour names.
    final updated = <String, dynamic>{
      ...previous,
      ...row,
      'challanNumber': previous['challanNumber'],
      'productName': previous['productName'],
      'dispatcherName': previous['dispatcherName'] ?? '',
      'labourAssignments': previous['labourAssignments'] ?? const [],
    };
    if (updated['loadedAt'] != previous['loadedAt']) {
      final labourIds = _loadLabourIds(previous);
      await _guardPerLoadPayrollDate(labourIds, previous['loadedAt']);
      await _guardPerLoadPayrollDate(labourIds, updated['loadedAt']);
    }
    loads[index] = updated;
    await writeLoads(loads);
    return Map<String, dynamic>.from(updated);
  }

  // ── Labour payroll (migration 0050) ────────────────────────────────────

  Future<void> _guardPerLoadPayrollDate(
    Iterable<String> labourIds,
    dynamic loadedAt,
  ) async {
    final loadDay = _istDayKey(loadedAt);
    if (loadDay == null) return;
    final workers = await readLabour();
    final today = _dayKey(QuarryTime.today());
    for (final labourId in labourIds.toSet()) {
      final worker = workers.where((row) => row['id'] == labourId).firstOrNull;
      if (worker == null ||
          worker['wageType'] != 'per_load' ||
          worker['wageEffectiveFrom'] == null ||
          _num(worker['wageRate']) <= 0) {
        continue;
      }
      final periodStart = (await _calculateLabourPayroll(
        labourId,
        today,
      ))['periodStart'].toString();
      if (loadDay.compareTo(periodStart) < 0) {
        throw StateError(
          'Load date is before the current payroll period for assigned labour $labourId',
        );
      }
    }
  }

  List<Map<String, dynamic>> _attendanceRows() =>
      _store.readList(_kLabourAttendance);
  List<Map<String, dynamic>> _overtimeRows() =>
      _store.readList(_kLabourOvertime);
  List<Map<String, dynamic>> _advanceRows() =>
      _store.readList(_kLabourAdvances);
  List<Map<String, dynamic>> _salaryPaymentRows() =>
      _store.readList(_kSalaryPayments);

  static int _salaryPaymentNewestFirst(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  ) {
    final aInstant = _storedInstant(a['paidAt']);
    final bInstant = _storedInstant(b['paidAt']);
    final byInstant = (bInstant ?? DateTime.fromMillisecondsSinceEpoch(0))
        .compareTo(aInstant ?? DateTime.fromMillisecondsSinceEpoch(0));
    if (byInstant != 0) return byInstant;
    return (b['id'] ?? '').toString().compareTo((a['id'] ?? '').toString());
  }

  Set<String> _loadLabourIds(Map<String, dynamic> load) => {
    ...((load['labourAssignments'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((entry) => (entry['id'] ?? '').toString())
        .where((id) => id.isNotEmpty)),
    ...((load['labourIds'] as List<dynamic>? ?? const [])
        .map((id) => id.toString())
        .where((id) => id.isNotEmpty)),
  };

  String _paymentDayKey(Map<String, dynamic> row) =>
      _istDayKey(row['paidAt']) ??
      (row['paidAt'] ?? '').toString().split('T').first;

  bool _keyBetween(String key, String from, String through) =>
      key.compareTo(from) >= 0 && key.compareTo(through) <= 0;

  String _plusDays(String key, int days) =>
      _dayKey(_parseDay(key).add(Duration(days: days)));

  double _roundMoney(double value) => (value * 100).round() / 100;

  void _embedSalaryPayments(
    List<Map<String, dynamic>> labour,
    List<Map<String, dynamic>> payments,
  ) {
    for (final worker in labour) {
      final labourId = (worker['id'] ?? '').toString();
      worker['payments'] =
          payments
              .where((payment) => payment['labourId'] == labourId)
              .map(Map<String, dynamic>.from)
              .toList()
            ..sort(_salaryPaymentNewestFirst);
    }
  }

  Future<void> _syncEmbeddedSalaryPayments() async {
    final labour = await readLabour();
    _embedSalaryPayments(labour, _salaryPaymentRows());
    await writeLabour(labour);
  }

  Future<Map<String, dynamic>> _calculateLabourPayroll(
    String labourId,
    String asOf, {
    String? excludePaymentId,
    List<Map<String, dynamic>>? paymentRows,
  }) async {
    final worker = (await readLabour())
        .where((row) => row['id'] == labourId)
        .firstOrNull;
    if (worker == null) {
      throw StateError('Labour is not available in this quarry');
    }

    final payments = (paymentRows ?? _salaryPaymentRows())
        .where(
          (row) => row['labourId'] == labourId && row['id'] != excludePaymentId,
        )
        .toList();
    final settlements =
        payments
            .map((row) => row['settlesThrough']?.toString())
            .whereType<String>()
            .where((date) => date.compareTo(asOf) <= 0)
            .toList()
          ..sort();
    final effective = worker['wageEffectiveFrom']?.toString();
    final created =
        _istDayKey(worker['createdAt']) ??
        (worker['createdAt'] ?? asOf).toString().split('T').first;
    var periodStart = settlements.isNotEmpty
        ? _plusDays(settlements.last, 1)
        : (effective ?? created);
    if (effective != null && effective.compareTo(periodStart) > 0) {
      periodStart = effective;
    }

    final wageRate = _num(worker['wageRate']);
    final needsReview = effective == null || wageRate <= 0;
    Map<String, dynamic> result({
      required double earnedUnits,
      required double baseEarned,
      required double overtimeHours,
      required double overtimePay,
      required double advances,
      required double partialPayments,
      required double pending,
    }) => {
      'labourId': labourId,
      'labourName': worker['name'] ?? '',
      'labourRole': worker['role'] ?? 'Other',
      'wageType': worker['wageType'] ?? 'daily',
      'wageRate': wageRate,
      'periodStart': periodStart,
      'periodEnd': asOf,
      'needsWageReview': needsReview,
      'earnedUnits': earnedUnits,
      'baseEarned': baseEarned,
      'overtimeHours': overtimeHours,
      'overtimePay': overtimePay,
      'advancesTotal': advances,
      'partialPaymentsTotal': partialPayments,
      'pending': pending,
    };

    if (needsReview || periodStart.compareTo(asOf) > 0) {
      return result(
        earnedUnits: 0,
        baseEarned: 0,
        overtimeHours: 0,
        overtimePay: 0,
        advances: 0,
        partialPayments: 0,
        pending: 0,
      );
    }

    double units;
    if ((worker['wageType'] ?? 'daily') == 'per_load') {
      units = (await readLoads())
          .where((load) {
            final day = _istDayKey(load['loadedAt']);
            final ids = _loadLabourIds(load);
            return day != null &&
                _keyBetween(day, periodStart, asOf) &&
                ids.contains(labourId);
          })
          .length
          .toDouble();
    } else {
      units = _attendanceRows()
          .where(
            (row) =>
                row['labourId'] == labourId &&
                row['status'] == 'present' &&
                _keyBetween(row['date'].toString(), periodStart, asOf),
          )
          .length
          .toDouble();
    }

    final overtime = _overtimeRows().where(
      (row) =>
          row['labourId'] == labourId &&
          _keyBetween(row['workDate'].toString(), periodStart, asOf),
    );
    final datedHours = overtime.fold(
      0.0,
      (sum, row) => sum + _num(row['hours']),
    );
    final datedPay = overtime.fold(
      0.0,
      (sum, row) => sum + _num(row['hours']) * _num(row['rate']),
    );
    final includeOpening = settlements.isEmpty;
    final legacyHours = includeOpening
        ? _num(worker['legacyOtOpeningHours'] ?? worker['otHours'])
        : 0.0;
    final legacyPay = includeOpening
        ? legacyHours * _num(worker['legacyOtOpeningRate'] ?? worker['otRate'])
        : 0.0;
    final advances = _advanceRows()
        .where(
          (row) =>
              row['labourId'] == labourId &&
              _keyBetween(row['advanceDate'].toString(), periodStart, asOf),
        )
        .fold(0.0, (sum, row) => sum + _num(row['amount']));
    final partial = payments
        .where(
          (row) =>
              row['settlesThrough'] == null &&
              _keyBetween(_paymentDayKey(row), periodStart, asOf),
        )
        .fold(0.0, (sum, row) => sum + _num(row['amount']));
    final base = _roundMoney(units * wageRate);
    final overtimePay = _roundMoney(legacyPay + datedPay);
    final pending = _roundMoney(
      (base + overtimePay - advances - partial).clamp(0, double.infinity),
    );
    return result(
      earnedUnits: units,
      baseEarned: base,
      overtimeHours: legacyHours + datedHours,
      overtimePay: overtimePay,
      advances: _roundMoney(advances),
      partialPayments: _roundMoney(partial),
      pending: pending,
    );
  }

  @override
  Future<Map<String, dynamic>> saveLabourWorker(
    Map<String, dynamic> input,
  ) async {
    final name = (input['name'] ?? '').toString().trim();
    final phone = (input['phone'] ?? '').toString().trim();
    final role = (input['role'] ?? '').toString().trim();
    final wageType = (input['wageType'] ?? '').toString();
    final wageRate = _num(input['wageRate']);
    final otRate = _num(input['otRate']);
    final effective = input['wageEffectiveFrom']?.toString();
    final today = _dayKey(QuarryTime.today());
    if (name.isEmpty || name.length > 120) {
      throw StateError('Labour name must be 1 to 120 characters');
    }
    if (phone.length > 120) {
      throw StateError('Labour phone must be at most 120 characters');
    }
    if (role.isEmpty || role.length > 120) {
      throw StateError('Labour role must be 1 to 120 characters');
    }
    if (!otRate.isFinite || otRate < 0 || otRate > 9999999999.99) {
      throw StateError(
        'Labour overtime rate must be non-negative and fit numeric(12,2)',
      );
    }

    final rows = await readLabour();
    final id = (input['id'] ?? '').toString().isEmpty
        ? _uuid.v4()
        : input['id'].toString();
    final index = rows.indexWhere((row) => row['id'] == id);
    final incomingUnreviewed = effective == null || wageRate <= 0;
    if (index >= 0) {
      final existing = rows[index];
      final existingUnreviewed =
          existing['wageEffectiveFrom'] == null ||
          _num(existing['wageRate']) <= 0;
      if (existingUnreviewed && incomingUnreviewed) {
        final updated = {
          ...existing,
          // Match the direct PostgREST compatibility update: these are the
          // only granted identity/default columns. Legacy salary is untouched.
          'name': name,
          'phone': phone,
          'role': role,
          'otRate': otRate,
        };
        rows[index] = updated;
        await writeLabour(rows);
        return Map<String, dynamic>.from(updated);
      }
    } else if (incomingUnreviewed) {
      throw StateError(
        'A new worker needs a canonical wage review before saving. '
        'Legacy salary is not used as a wage rate.',
      );
    }

    if (!const {'daily', 'per_load'}.contains(wageType)) {
      throw StateError('Labour wage type is required');
    }
    if (!wageRate.isFinite || wageRate <= 0 || wageRate > 9999999999.99) {
      throw StateError(
        'Labour wage rate must be greater than zero and fit numeric(12,2)',
      );
    }
    if (effective == null) {
      throw StateError('Labour wage effective date is required');
    }

    if (index < 0) {
      if (effective != today) {
        throw StateError(
          'A new worker wage effective date must be the current IST date',
        );
      }
      final created = {
        'id': id,
        'name': name,
        'phone': phone,
        'role': role,
        'wageType': wageType,
        'wageRate': wageRate,
        'wageEffectiveFrom': effective,
        // Canonical worker creation never accepts legacy payroll state.
        'salary': 0,
        'otHours': 0,
        'otRate': otRate,
        'legacyOtOpeningHours': 0,
        'legacyOtOpeningRate': otRate,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'payments': <Map<String, dynamic>>[],
      };
      rows.add(created);
      await writeLabour(rows);
      return Map<String, dynamic>.from(created);
    }

    final existing = rows[index];
    final unreviewed =
        existing['wageEffectiveFrom'] == null ||
        _num(existing['wageRate']) <= 0;
    if (unreviewed && effective != today) {
      throw StateError(
        'A worker first wage review must use the current IST date',
      );
    }
    final wageChanged =
        existing['wageType'] != wageType ||
        _num(existing['wageRate']) != wageRate ||
        existing['wageEffectiveFrom'] != effective;
    if (!unreviewed && wageChanged) {
      final calculation = await _calculateLabourPayroll(id, today);
      final start = calculation['periodStart'].toString();
      if (effective.compareTo(start) < 0 || effective.compareTo(today) > 0) {
        throw StateError(
          'Wage effective date must be within the current open payroll period',
        );
      }
      final hasActivity =
          _attendanceRows().any(
            (row) =>
                row['labourId'] == id &&
                _keyBetween(row['date'].toString(), start, today),
          ) ||
          _overtimeRows().any(
            (row) =>
                row['labourId'] == id &&
                _keyBetween(row['workDate'].toString(), start, today),
          ) ||
          _advanceRows().any(
            (row) =>
                row['labourId'] == id &&
                _keyBetween(row['advanceDate'].toString(), start, today),
          ) ||
          _salaryPaymentRows().any(
            (row) =>
                row['labourId'] == id &&
                row['settlesThrough'] == null &&
                _keyBetween(_paymentDayKey(row), start, today),
          ) ||
          (await readLoads()).any((load) {
            final day = _istDayKey(load['loadedAt']);
            final assigned = _loadLabourIds(load).contains(id);
            return assigned && day != null && _keyBetween(day, start, today);
          });
      if (hasActivity) {
        throw StateError(
          'Wage configuration cannot change after the current open period has payroll activity',
        );
      }
    }

    final updated = {
      ...existing,
      'name': name,
      'phone': phone,
      'role': role,
      'wageType': wageType,
      'wageRate': wageRate,
      'otRate': otRate,
      'wageEffectiveFrom': effective,
    };
    rows[index] = updated;
    await writeLabour(rows);
    return Map<String, dynamic>.from(updated);
  }

  @override
  Future<List<Map<String, dynamic>>> readLabourPayrollSummary(
    String asOf,
  ) async {
    final today = _dayKey(QuarryTime.today());
    if (asOf.compareTo(today) > 0) {
      throw StateError('Payroll as-of date cannot be in the future');
    }
    final rows = <Map<String, dynamic>>[];
    for (final worker in await readLabour()) {
      rows.add(await _calculateLabourPayroll(worker['id'].toString(), asOf));
    }
    rows.sort((a, b) {
      final byName = a['labourName'].toString().toLowerCase().compareTo(
        b['labourName'].toString().toLowerCase(),
      );
      return byName != 0
          ? byName
          : a['labourId'].toString().compareTo(b['labourId'].toString());
    });
    return rows;
  }

  @override
  Future<List<Map<String, dynamic>>> readLabourAttendanceMonth({
    required String labourId,
    required String month,
  }) async {
    if (!(await readLabour()).any((row) => row['id'] == labourId)) {
      throw StateError('Labour is not available in this quarry');
    }
    final start = _parseDay(month);
    final monthStart = DateTime(start.year, start.month);
    final today = QuarryTime.today();
    if (monthStart.isAfter(today)) return [];
    final end = DateTime(start.year, start.month + 1, 0);
    final through = end.isAfter(today) ? today : end;
    final byDate = <String, Map<String, dynamic>>{};
    for (final row in _attendanceRows().where(
      (row) => row['labourId'] == labourId,
    )) {
      final date = row['date'].toString();
      if (!_keyBetween(date, _dayKey(monthStart), _dayKey(through))) continue;
      byDate[date] = {
        'date': date,
        'attendanceId': row['id'],
        'status': row['status'],
        'overtimeId': null,
        'overtimeHours': 0,
        'overtimeRate': 0,
        'overtimeNote': '',
      };
    }
    for (final row in _overtimeRows().where(
      (row) => row['labourId'] == labourId,
    )) {
      final date = row['workDate'].toString();
      if (!_keyBetween(date, _dayKey(monthStart), _dayKey(through))) continue;
      byDate.update(
        date,
        (day) => {
          ...day,
          'overtimeId': row['id'],
          'overtimeHours': row['hours'],
          'overtimeRate': row['rate'],
          'overtimeNote': row['note'] ?? '',
        },
        ifAbsent: () => {
          'date': date,
          'attendanceId': null,
          'status': null,
          'overtimeId': row['id'],
          'overtimeHours': row['hours'],
          'overtimeRate': row['rate'],
          'overtimeNote': row['note'] ?? '',
        },
      );
    }
    final result = byDate.values.toList()
      ..sort((a, b) => a['date'].toString().compareTo(b['date'].toString()));
    return result;
  }

  @override
  Future<List<Map<String, dynamic>>> readLabourWageLedgerPage({
    required String labourId,
    required String asOf,
    required int offset,
    required int limit,
  }) async {
    final today = _dayKey(QuarryTime.today());
    if (asOf.compareTo(today) > 0) {
      throw StateError('Payroll as-of date cannot be in the future');
    }
    if (limit < 1 || limit > 199 || offset < 0) {
      throw StateError('Invalid ledger page');
    }
    final calculation = await _calculateLabourPayroll(labourId, asOf);
    final start = calculation['periodStart'].toString();
    final rows = <Map<String, dynamic>>[
      {
        'entryType': 'earned',
        'entryId': null,
        'date': asOf,
        'title': 'Base wages',
        'subtitle': '${calculation['earnedUnits']} earned units',
        'amount': calculation['baseEarned'],
        'sortDate': asOf,
        'sortAt': QuarryTime.dayStartUtc(_parseDay(asOf)).toIso8601String(),
        'sortPriority': 30,
      },
      {
        'entryType': 'overtime',
        'entryId': null,
        'date': asOf,
        'title': 'Overtime',
        'subtitle': '${calculation['overtimeHours']} hours',
        'amount': calculation['overtimePay'],
        'sortDate': asOf,
        'sortAt': QuarryTime.dayStartUtc(_parseDay(asOf)).toIso8601String(),
        'sortPriority': 20,
      },
      for (final row in _advanceRows().where(
        (row) =>
            row['labourId'] == labourId &&
            _keyBetween(row['advanceDate'].toString(), start, asOf),
      ))
        {
          'entryType': 'advance',
          'entryId': row['id'],
          'date': row['advanceDate'],
          'title': 'Advance',
          'subtitle':
              '${row['method'].toString().toUpperCase()}${(row['note'] ?? '').toString().isEmpty ? '' : ' · ${row['note']}'}',
          'amount': -_num(row['amount']),
          'sortDate': row['advanceDate'],
          'sortAt': row['createdAt'],
          'sortPriority': 10,
        },
      for (final row in _salaryPaymentRows().where(
        (row) =>
            row['labourId'] == labourId &&
            row['settlesThrough'] == null &&
            _keyBetween(_paymentDayKey(row), start, asOf),
      ))
        {
          'entryType': 'payment',
          'entryId': row['id'],
          'date': _paymentDayKey(row),
          'title': 'Partial wage payment',
          'subtitle': row['note'] ?? '',
          'amount': -_num(row['amount']),
          'sortDate': _paymentDayKey(row),
          'sortAt': row['paidAt'],
          'sortPriority': 0,
        },
    ];
    rows.sort((a, b) {
      var compared = b['sortDate'].toString().compareTo(
        a['sortDate'].toString(),
      );
      if (compared != 0) return compared;
      compared = b['sortAt'].toString().compareTo(a['sortAt'].toString());
      if (compared != 0) return compared;
      compared = (_num(b['sortPriority']) - _num(a['sortPriority'])).sign
          .toInt();
      if (compared != 0) return compared;
      return b['entryId'].toString().compareTo(a['entryId'].toString());
    });
    return rows.skip(offset).take(limit + 1).toList();
  }

  @override
  Future<Map<String, dynamic>> countLabourHistory(String labourId) async {
    if (!(await readLabour()).any((row) => row['id'] == labourId)) {
      throw StateError('Labour is not available in this quarry');
    }
    return {
      'attendanceCount': _attendanceRows()
          .where((row) => row['labourId'] == labourId)
          .length,
      'overtimeCount': _overtimeRows()
          .where((row) => row['labourId'] == labourId)
          .length,
      'advancesCount': _advanceRows()
          .where((row) => row['labourId'] == labourId)
          .length,
      'salaryPaymentsCount': _salaryPaymentRows()
          .where((row) => row['labourId'] == labourId)
          .length,
    };
  }

  Future<String> _openPeriodStart(String labourId) async =>
      (await _calculateLabourPayroll(
        labourId,
        _dayKey(QuarryTime.today()),
      ))['periodStart'].toString();

  void _guardPayrollDate(String date, String start, String label) {
    final today = _dayKey(QuarryTime.today());
    if (date.compareTo(today) > 0) {
      throw StateError('$label cannot be recorded for a future date');
    }
    if (date.compareTo(start) < 0) {
      throw StateError('$label date is before the current payroll period');
    }
  }

  @override
  Future<Map<String, dynamic>?> setLabourAttendance({
    required String labourId,
    required String date,
    required String? status,
  }) async {
    final start = await _openPeriodStart(labourId);
    _guardPayrollDate(date, start, 'Attendance');
    final rows = _attendanceRows();
    final index = rows.indexWhere(
      (row) => row['labourId'] == labourId && row['date'] == date,
    );
    if (status == null) {
      if (index >= 0) rows.removeAt(index);
      await _store.writeList(_kLabourAttendance, rows);
      return null;
    }
    if (!const {'present', 'absent', 'off'}.contains(status)) {
      throw StateError('Attendance status is invalid');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final row = {
      'id': index >= 0 ? rows[index]['id'] : _uuid.v4(),
      'labourId': labourId,
      'date': date,
      'status': status,
      'createdAt': index >= 0 ? rows[index]['createdAt'] : now,
      'updatedAt': now,
    };
    if (index >= 0) {
      rows[index] = row;
    } else {
      rows.add(row);
    }
    await _store.writeList(_kLabourAttendance, rows);
    return row;
  }

  @override
  Future<Map<String, dynamic>> logLabourOvertime(
    Map<String, dynamic> input,
  ) async {
    final labourId = input['labourId'].toString();
    final date = input['workDate'].toString();
    final hours = _num(input['hours']);
    final rate = _roundMoney(_num(input['rate']));
    final start = await _openPeriodStart(labourId);
    _guardPayrollDate(date, start, 'Overtime');
    if (!hours.isFinite ||
        hours < 0.5 ||
        hours > 16 ||
        (hours * 2).roundToDouble() != hours * 2) {
      throw StateError(
        'Overtime hours must be finite and 0.5 to 16 in 0.5 hour increments',
      );
    }
    if (!rate.isFinite || rate < 0 || rate > 9999999999.99) {
      throw StateError('Overtime rate must be between zero and 9999999999.99');
    }
    final rows = _overtimeRows();
    final requestedId = (input['id'] ?? '').toString();
    var index = requestedId.isEmpty
        ? rows.indexWhere(
            (row) => row['labourId'] == labourId && row['workDate'] == date,
          )
        : rows.indexWhere((row) => row['id'] == requestedId);
    if (index >= 0 &&
        (rows[index]['labourId'] != labourId ||
            rows[index]['workDate'] != date)) {
      throw StateError('That id already belongs to another overtime entry');
    }
    if (requestedId.isNotEmpty &&
        index < 0 &&
        rows.any(
          (row) => row['labourId'] == labourId && row['workDate'] == date,
        )) {
      throw StateError('A live overtime entry already exists for that date');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final row = {
      'id': index >= 0
          ? rows[index]['id']
          : (requestedId.isEmpty ? _uuid.v4() : requestedId),
      'labourId': labourId,
      'workDate': date,
      'hours': hours,
      'rate': rate,
      'note': input['note'] ?? '',
      'createdAt': index >= 0 ? rows[index]['createdAt'] : now,
      'updatedAt': now,
    };
    if (index >= 0) {
      rows[index] = row;
    } else {
      rows.add(row);
    }
    await _store.writeList(_kLabourOvertime, rows);
    return row;
  }

  @override
  Future<Map<String, dynamic>> deleteLabourOvertime(String id) async {
    final rows = _overtimeRows();
    final index = rows.indexWhere((row) => row['id'] == id);
    if (index < 0) throw StateError('Overtime entry not found');
    final row = rows[index];
    _guardPayrollDate(
      row['workDate'].toString(),
      await _openPeriodStart(row['labourId'].toString()),
      'Overtime',
    );
    rows.removeAt(index);
    await _store.writeList(_kLabourOvertime, rows);
    return row;
  }

  @override
  Future<Map<String, dynamic>> restoreLabourOvertime(String id) =>
      throw UnsupportedError(
        'Local payroll deletes are immediate and cannot be restored.',
      );

  @override
  Future<Map<String, dynamic>> recordLabourAdvance(
    Map<String, dynamic> input,
  ) async {
    final labourId = input['labourId'].toString();
    final date = input['advanceDate'].toString();
    final amount = _roundMoney(_num(input['amount']));
    final method = input['method']?.toString();
    final calculation = await _calculateLabourPayroll(
      labourId,
      _dayKey(QuarryTime.today()),
    );
    _guardPayrollDate(date, calculation['periodStart'].toString(), 'Advance');
    if (!amount.isFinite || amount <= 0 || amount > 999999999999.99) {
      throw StateError(
        'Advance amount must be between 0.01 and 999999999999.99',
      );
    }
    if (method != 'cash' && method != 'upi') {
      throw StateError('Advance method must be cash or UPI');
    }
    if (amount > _num(calculation['pending'])) {
      throw StateError('Advance exceeds pending wages');
    }
    final rows = _advanceRows();
    final id = (input['id'] ?? '').toString().isEmpty
        ? _uuid.v4()
        : input['id'].toString();
    final existing = rows.where((row) => row['id'] == id).firstOrNull;
    if (existing != null) {
      final same =
          existing['labourId'] == labourId &&
          existing['advanceDate'] == date &&
          _num(existing['amount']) == amount &&
          existing['method'] == method &&
          existing['note'] == (input['note'] ?? '');
      if (same) return existing;
      throw StateError('That id already belongs to another advance');
    }
    final row = {
      'id': id,
      'labourId': labourId,
      'advanceDate': date,
      'amount': amount,
      'method': method,
      'note': input['note'] ?? '',
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    };
    rows.add(row);
    await _store.writeList(_kLabourAdvances, rows);
    return row;
  }

  @override
  Future<Map<String, dynamic>> deleteLabourAdvance(String id) async {
    final rows = _advanceRows();
    final index = rows.indexWhere((row) => row['id'] == id);
    if (index < 0) throw StateError('Advance not found');
    final row = rows[index];
    _guardPayrollDate(
      row['advanceDate'].toString(),
      await _openPeriodStart(row['labourId'].toString()),
      'Advance',
    );
    rows.removeAt(index);
    await _store.writeList(_kLabourAdvances, rows);
    return row;
  }

  @override
  Future<Map<String, dynamic>> restoreLabourAdvance(String id) =>
      throw UnsupportedError(
        'Local payroll deletes are immediate and cannot be restored.',
      );

  @override
  Future<Map<String, dynamic>> payLabourWages(
    Map<String, dynamic> input,
  ) async {
    final labourId = input['labourId'].toString();
    final amount = _roundMoney(_num(input['amount']));
    final paidAt = _storedInstant(input['paidAt']) ?? DateTime.now().toUtc();
    final paidDay = _dayKey(QuarryTime.dayOfInstant(paidAt));
    final today = _dayKey(QuarryTime.today());
    final id = (input['id'] ?? '').toString().isEmpty
        ? _uuid.v4()
        : input['id'].toString();
    if (!amount.isFinite || amount <= 0 || amount > 999999999999.99) {
      throw StateError(
        'Wage payment amount must be between 0.01 and 999999999999.99',
      );
    }
    final rows = _salaryPaymentRows();
    if ((await readExpenses()).any((expense) => expense['id'] == id)) {
      throw StateError('That id already belongs to an expense');
    }
    final existing = rows.where((row) => row['id'] == id).firstOrNull;
    if (existing != null) {
      final same =
          existing['labourId'] == labourId &&
          _num(existing['amount']) == amount &&
          existing['note'] == (input['note'] ?? '');
      if (same) return existing;
      throw StateError('That id already belongs to another wage payment');
    }
    final current = await _calculateLabourPayroll(labourId, today);
    _guardPayrollDate(paidDay, current['periodStart'].toString(), 'Payment');
    final onDate = await _calculateLabourPayroll(labourId, paidDay);
    if (amount > _num(current['pending']) || amount > _num(onDate['pending'])) {
      throw StateError('Wage payment exceeds pending wages');
    }
    final full =
        _num(onDate['pending']) > 0 && amount == _num(onDate['pending']);
    final row = {
      'id': id,
      'labourId': labourId,
      'amount': amount,
      'paidAt': paidAt.toUtc().toIso8601String(),
      'settlesThrough': full ? paidDay : null,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'note': input['note'] ?? '',
    };
    rows.add(row);
    await _store.writeList(_kSalaryPayments, rows);
    if (full) {
      final labour = await readLabour();
      final index = labour.indexWhere((worker) => worker['id'] == labourId);
      if (index >= 0) labour[index]['otHours'] = 0;
      await writeLabour(labour);
    }
    await _syncEmbeddedSalaryPayments();
    return row;
  }

  @override
  Future<Map<String, dynamic>> recordLabourPayment(
    Map<String, dynamic> input,
  ) => payLabourWages(input);

  @override
  Future<void> deleteLabourPayment(String labourId, String paymentId) async {
    if ((await readExpenses()).any((expense) => expense['id'] == paymentId)) {
      throw StateError('Delete the expense instead');
    }
    final rows = _salaryPaymentRows();
    final index = rows.indexWhere(
      (row) => row['id'] == paymentId && row['labourId'] == labourId,
    );
    if (index < 0) return;
    rows.removeAt(index);
    await _store.writeList(_kSalaryPayments, rows);
    await _syncEmbeddedSalaryPayments();
  }

  @override
  Future<List<Map<String, dynamic>>> readSalaryPaymentsPage({
    required String labourId,
    required int offset,
    required int limit,
  }) async {
    if (limit < 1 || limit > 199 || offset < 0) {
      throw StateError('Invalid salary payment page');
    }
    final rows =
        _salaryPaymentRows()
            .where((row) => row['labourId'] == labourId)
            .map(Map<String, dynamic>.from)
            .toList()
          ..sort(_salaryPaymentNewestFirst);
    return rows.skip(offset).take(limit + 1).toList();
  }

  // ── Recently deleted, restore, audit log ───────────────────────────────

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
    List<String>? tableNames,
    String? actorId,
    String? action,
    DateTime? from,
    DateTime? to,
  }) async => const [];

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
        final attendance = _attendanceRows()
          ..removeWhere((row) => row['labourId'] == id);
        final overtime = _overtimeRows()
          ..removeWhere((row) => row['labourId'] == id);
        final advances = _advanceRows()
          ..removeWhere((row) => row['labourId'] == id);
        final salaryPayments = _salaryPaymentRows()
          ..removeWhere((row) => row['labourId'] == id);
        await _store.writeList(_kLabourAttendance, attendance);
        await _store.writeList(_kLabourOvertime, overtime);
        await _store.writeList(_kLabourAdvances, advances);
        await _store.writeList(_kSalaryPayments, salaryPayments);
      case QuarryCollection.expenses:
        final rows = await readExpenses();
        final payments = _salaryPaymentRows()
          ..removeWhere((payment) => payment['id'] == id);
        rows.removeWhere((e) => e['id'] == id);
        await writeExpenses(rows);
        await _persistSalaryMirrorState(payments, null);
      case QuarryCollection.loads:
        final loads = await readLoads();
        final load = loads.where((row) => row['id'] == id).firstOrNull;
        if (load != null) {
          final labourIds = _loadLabourIds(load);
          await _guardPerLoadPayrollDate(labourIds, load['loadedAt']);
        }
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

  // ── Local aggregate reads ──────────────────────────────────────────────

  /// True if a stored timestamp's date (in local time) matches [isoDay].
  bool _dayMatches(dynamic ts, DateTime day) {
    if (ts is! String) return false;
    final dt = DateTime.tryParse(ts);
    if (dt == null) return false;
    return dt.year == day.year && dt.month == day.month && dt.day == day.day;
  }

  DateTime _parseDay(String isoDay) {
    final parts = isoDay.split('-');
    return DateTime(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
  }

  double _num(dynamic v) => (v as num?)?.toDouble() ?? 0;

  @override
  Future<Map<String, dynamic>?> readDailySummary(String isoDay) async {
    final day = _parseDay(isoDay);
    final loads = await readLoads();
    final payments = await readPayments();
    final expenses = await readExpenses();

    final dayLoads = loads
        .where((l) => _dayMatches(l['loadedAt'], day))
        .toList();
    final dayPayments = payments
        .where((p) => _dayMatches(p['paidAt'], day))
        .toList();
    final dayExpenses = expenses
        .where((e) => _dayMatches(e['spentAt'], day))
        .toList();

    final totalLoads = dayLoads.length;
    final totalSales = dayLoads.fold(0.0, (s, l) => s + _num(l['totalAmount']));
    final totalExpensesVal = dayExpenses.fold(
      0.0,
      (s, e) => s + _num(e['amount']),
    );

    double cash = 0, upi = 0, bank = 0, cheque = 0;
    for (final p in dayPayments) {
      switch (p['method'] as String? ?? 'cash') {
        case 'cash':
          cash += _num(p['amount']);
        case 'upi':
          upi += _num(p['amount']);
        case 'bank':
          bank += _num(p['amount']);
        case 'cheque':
          cheque += _num(p['amount']);
      }
    }

    final credit = dayLoads
        .where((l) => (l['paymentStatus'] as String? ?? 'credit') != 'paid')
        .fold(
          0.0,
          (s, l) => s + _num(l['totalAmount']) - _num(l['paidAmount']),
        );

    return {
      'day': isoDay,
      'total_loads': totalLoads,
      'total_sales': totalSales,
      'total_expenses': totalExpensesVal,
      'cash_collected': cash,
      'upi_collected': upi,
      'bank_collected': bank,
      'cheque_collected': cheque,
      'total_collected': cash + upi + bank + cheque,
      'credit_outstanding': credit,
      'net_profit': totalSales - totalExpensesVal,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> readProductBreakdown(String isoDay) async {
    final day = _parseDay(isoDay);
    final loads = await readLoads();
    final dayLoads = loads.where((l) => _dayMatches(l['loadedAt'], day));

    final byProduct = <String, Map<String, dynamic>>{};
    for (final l in dayLoads) {
      final pid = l['productId'] as String? ?? '';
      final b = byProduct.putIfAbsent(
        pid,
        () => {
          'day': isoDay,
          'product_id': pid,
          'loads': 0,
          'quantity': 0.0,
          'amount': 0.0,
        },
      );
      b['loads'] = (b['loads'] as int) + 1;
      b['quantity'] = _num(b['quantity']) + _num(l['quantity']);
      b['amount'] = _num(b['amount']) + _num(l['totalAmount']);
    }
    return byProduct.values.toList();
  }

  @override
  Future<List<Map<String, dynamic>>> readSalesTrend(int days) async {
    final now = DateTime.now();
    final loads = await readLoads();
    final result = <Map<String, dynamic>>[];
    for (int i = days - 1; i >= 0; i--) {
      final day = DateTime(now.year, now.month, now.day - i);
      final dayLoads = loads.where((l) => _dayMatches(l['loadedAt'], day));
      final total = dayLoads.fold(0.0, (s, l) => s + _num(l['totalAmount']));
      result.add({
        'day':
            '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}',
        'total': total,
      });
    }
    return result;
  }

  @override
  Future<Map<String, dynamic>> readDashboardTotals() async {
    final customers = await readCustomers();
    final loads = await readLoads();
    final payments = await readPayments();
    final expenses = await readExpenses();
    final labour = await readLabour();

    double totalOutstanding = 0;
    for (final c in customers) {
      final billed = loads
          .where((l) => l['customerId'] == c['id'])
          .fold(0.0, (s, l) => s + _num(l['totalAmount']));
      final collected = _linkedPaymentsForCustomer(
        loads,
        payments,
        c['id'] as String,
      ).fold(0.0, (s, p) => s + _num(p['amount']));
      totalOutstanding += billed - collected;
    }

    final totalExpensesVal = expenses.fold(
      0.0,
      (s, e) => s + _num(e['amount']),
    );

    double totalLabourPay = 0;
    for (final l in labour) {
      totalLabourPay +=
          _num(l['salary']) + _num(l['otHours']) * _num(l['otRate']);
    }

    final totalLoads = loads.length;
    final totalSales = loads.fold(0.0, (s, l) => s + _num(l['totalAmount']));

    var overdueCustomers = 0;
    for (final c in customers) {
      final billed = loads
          .where((l) => l['customerId'] == c['id'])
          .fold(0.0, (s, l) => s + _num(l['totalAmount']));
      final collected = _linkedPaymentsForCustomer(
        loads,
        payments,
        c['id'] as String,
      ).fold(0.0, (s, p) => s + _num(p['amount']));
      if (billed - collected > 0.5) {
        overdueCustomers++;
      }
    }

    return {
      'total_outstanding': totalOutstanding,
      'total_expenses': totalExpensesVal,
      'total_labour_pay': totalLabourPay,
      'total_loads': totalLoads,
      'total_sales': totalSales,
      'overdue_customers': overdueCustomers,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> readCustomerBalances() async {
    final customers = await readCustomers();
    final loads = await readLoads();
    final payments = await readPayments();

    return customers.map((c) {
      final billed = loads
          .where((l) => l['customerId'] == c['id'])
          .fold(0.0, (s, l) => s + _num(l['totalAmount']));
      final collected = _linkedPaymentsForCustomer(
        loads,
        payments,
        c['id'] as String,
      ).fold(0.0, (s, p) => s + _num(p['amount']));
      return {
        'customer_id': c['id'],
        'name': c['name'],
        'outstanding': billed - collected,
        'total_billed': billed,
        'total_collected': collected,
      };
    }).toList();
  }

  // ── Date-range reports (migration 0033 parity) ──────────────────────────
  // Local deletes are physical, so the stored rows are already the live rows;
  // no deleted_at filter is needed. Days are bucketed in IST (fixed UTC+05:30),
  // never device-local time, matching the server and [ReportRange].

  /// The IST calendar date of a stored timestamp as a `'yyyy-MM-dd'` key.
  String? _istDayKey(dynamic ts) {
    if (ts is! String) return null;
    final dt = DateTime.tryParse(ts);
    if (dt == null) return null;
    final ist = dt.toUtc().add(kIstOffset);
    return '${ist.year.toString().padLeft(4, '0')}-'
        '${ist.month.toString().padLeft(2, '0')}-'
        '${ist.day.toString().padLeft(2, '0')}';
  }

  String _dayKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  @override
  Future<DailyReport> readDailyReportRange(ReportRange range) async {
    final message = range.validate();
    if (message != null) throw StateError(message);

    final loads = await readLoads();
    final payments = await readPayments();
    final expenses = await readExpenses();

    // One empty bucket per IST day in the range, zero-filled.
    final buckets = <String, _DayAccumulator>{};
    final order = <String>[];
    for (
      var d = range.from;
      !d.isAfter(range.to);
      d = d.add(const Duration(days: 1))
    ) {
      final key = _dayKey(d);
      buckets[key] = _DayAccumulator(DateTime.utc(d.year, d.month, d.day));
      order.add(key);
    }

    for (final l in loads) {
      final b = buckets[_istDayKey(l['loadedAt'])];
      if (b == null) continue;
      b.loads += 1;
      final amount = _num(l['totalAmount']);
      b.sales += amount;
      if ((l['paymentStatus'] as String? ?? 'credit') != 'paid') {
        b.credit += amount - _num(l['paidAmount']);
      }
    }
    for (final p in payments) {
      final b = buckets[_istDayKey(p['paidAt'])];
      if (b == null) continue;
      final amount = _num(p['amount']);
      switch (p['method'] as String? ?? 'cash') {
        case 'cash':
          b.cash += amount;
        case 'upi':
          b.upi += amount;
        case 'bank':
          b.bank += amount;
        case 'cheque':
          b.cheque += amount;
      }
    }
    for (final e in expenses) {
      final b = buckets[_istDayKey(e['spentAt'])];
      if (b == null) continue;
      b.expenses += _num(e['amount']);
    }

    final days = [for (final key in order) buckets[key]!.toDay()];
    final totals = DailyReportTotals(
      totalLoads: days.fold(0, (s, d) => s + d.totalLoads),
      totalSales: days.fold(0.0, (s, d) => s + d.totalSales),
      totalExpenses: days.fold(0.0, (s, d) => s + d.totalExpenses),
      cashCollected: days.fold(0.0, (s, d) => s + d.cashCollected),
      upiCollected: days.fold(0.0, (s, d) => s + d.upiCollected),
      bankCollected: days.fold(0.0, (s, d) => s + d.bankCollected),
      chequeCollected: days.fold(0.0, (s, d) => s + d.chequeCollected),
      totalCollected: days.fold(0.0, (s, d) => s + d.totalCollected),
      creditOutstanding: days.fold(0.0, (s, d) => s + d.creditOutstanding),
      netProfit: days.fold(0.0, (s, d) => s + d.netProfit),
    );
    return DailyReport(days: List.unmodifiable(days), totals: totals);
  }

  @override
  Future<ProductReport> readProductReportRange(ReportRange range) async {
    final message = range.validate();
    if (message != null) throw StateError(message);

    final loads = await readLoads();
    final from = _dayKey(range.from);
    final to = _dayKey(range.to);

    final byProduct = <String, ProductReportRow>{};
    final unitsByProduct = <String, Set<String>>{};
    for (final l in loads) {
      final key = _istDayKey(l['loadedAt']);
      if (key == null || key.compareTo(from) < 0 || key.compareTo(to) > 0) {
        continue;
      }
      final pid = l['productId'] as String? ?? '';
      final unit = l['unit'] as String? ?? '';
      if (unit.isNotEmpty) {
        unitsByProduct.putIfAbsent(pid, () => <String>{}).add(unit);
      }
      final current =
          byProduct[pid] ??
          ProductReportRow(productId: pid, loads: 0, quantity: 0, amount: 0);
      byProduct[pid] = ProductReportRow(
        productId: pid,
        loads: current.loads + 1,
        quantity: current.quantity + _num(l['quantity']),
        amount: current.amount + _num(l['totalAmount']),
      );
    }

    final rows =
        byProduct.values.map((row) {
          final units = unitsByProduct[row.productId] ?? const <String>{};
          return ProductReportRow(
            productId: row.productId,
            loads: row.loads,
            quantity: row.quantity,
            amount: row.amount,
            quantityUnit: units.length == 1 ? units.single : 'mixed',
          );
        }).toList()..sort((a, b) {
          final byAmount = b.amount.compareTo(a.amount);
          if (byAmount != 0) return byAmount;
          return a.productId.compareTo(b.productId);
        });
    return ProductReport(rows: List.unmodifiable(rows));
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
  }) async {
    var rows = await readLoads();

    // Apply filters.
    if (customerId != null) {
      rows = rows.where((l) => l['customerId'] == customerId).toList();
    }
    if (productId != null) {
      rows = rows.where((l) => l['productId'] == productId).toList();
    }
    if (truckId != null) {
      rows = rows.where((l) => l['truckId'] == truckId).toList();
    }
    if (paymentStatus != null) {
      rows = rows.where((l) => l['paymentStatus'] == paymentStatus).toList();
    }
    final from = _dayStart(dateFrom);
    final toExclusive = _dayEndExclusive(dateTo);
    if (from != null) {
      rows = rows.where((l) {
        final dt = _storedInstant(l['loadedAt']);
        return dt != null && !dt.isBefore(from);
      }).toList();
    }
    if (toExclusive != null) {
      rows = rows.where((l) {
        final dt = _storedInstant(l['loadedAt']);
        return dt != null && dt.isBefore(toExclusive);
      }).toList();
    }
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final q = searchQuery.trim().toLowerCase();
      rows = rows.where((l) {
        final challan = (l['challanNumber'] as String? ?? '').toLowerCase();
        final driver = (l['driverName'] as String? ?? '').toLowerCase();
        return challan.contains(q) || driver.contains(q);
      }).toList();
    }

    // Sort: loadedAt desc, id desc.
    rows.sort((a, b) {
      final ta =
          _storedInstant(a['loadedAt']) ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final tb =
          _storedInstant(b['loadedAt']) ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final cmp = tb.compareTo(ta);
      if (cmp != 0) return cmp;
      return ((b['id'] as String?) ?? '').compareTo((a['id'] as String?) ?? '');
    });

    // Offset + limit+1.
    final paged = rows.skip(offset).take(limit + 1).toList();
    return paged;
  }

  @override
  Future<Map<String, dynamic>> readLoadsSummary({
    String? customerId,
    String? productId,
    String? truckId,
    String? paymentStatus,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) async {
    var rows = await readLoads();
    if (customerId != null) {
      rows = rows.where((l) => l['customerId'] == customerId).toList();
    }
    if (productId != null) {
      rows = rows.where((l) => l['productId'] == productId).toList();
    }
    if (truckId != null) {
      rows = rows.where((l) => l['truckId'] == truckId).toList();
    }
    if (paymentStatus != null) {
      rows = rows.where((l) => l['paymentStatus'] == paymentStatus).toList();
    }
    final from = _dayStart(dateFrom);
    final toExclusive = _dayEndExclusive(dateTo);
    if (from != null) {
      rows = rows.where((l) {
        final dt = _storedInstant(l['loadedAt']);
        return dt != null && !dt.isBefore(from);
      }).toList();
    }
    if (toExclusive != null) {
      rows = rows.where((l) {
        final dt = _storedInstant(l['loadedAt']);
        return dt != null && dt.isBefore(toExclusive);
      }).toList();
    }
    final query = searchQuery?.trim().toLowerCase();
    if (query != null && query.isNotEmpty) {
      rows = rows.where((l) {
        final challan = (l['challanNumber'] as String? ?? '').toLowerCase();
        final driver = (l['driverName'] as String? ?? '').toLowerCase();
        return challan.contains(query) || driver.contains(query);
      }).toList();
    }
    final units = rows
        .map((row) => row['unit'] as String? ?? '')
        .where((unit) => unit.isNotEmpty)
        .toSet();
    return {
      'total_amount': rows.fold(0.0, (sum, l) => sum + _num(l['totalAmount'])),
      'total_quantity': rows.fold(0.0, (sum, l) => sum + _num(l['quantity'])),
      'total_count': rows.length,
      'quantity_unit': units.length == 1 ? units.single : null,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> readUnpaidLoadsPage({
    required String customerId,
    required int offset,
    required int limit,
  }) async {
    final rows =
        (await readLoads())
            .where(
              (load) =>
                  load['customerId'] == customerId &&
                  (load['paymentStatus'] == 'credit' ||
                      load['paymentStatus'] == 'partial'),
            )
            .map(Map<String, dynamic>.from)
            .toList()
          ..sort((a, b) {
            final ta =
                _storedInstant(a['loadedAt']) ??
                DateTime.fromMillisecondsSinceEpoch(0);
            final tb =
                _storedInstant(b['loadedAt']) ??
                DateTime.fromMillisecondsSinceEpoch(0);
            final byTime = tb.compareTo(ta);
            if (byTime != 0) return byTime;
            return (b['id'] as String? ?? '').compareTo(
              a['id'] as String? ?? '',
            );
          });
    return rows.skip(offset).take(limit + 1).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> readLoadPaymentsPage({
    required String loadId,
    required int offset,
    required int limit,
  }) async {
    final rows =
        (await readPayments())
            .where((payment) => payment['loadId'] == loadId)
            .map(Map<String, dynamic>.from)
            .toList()
          ..sort((a, b) {
            final byTime = (b['paidAt'] as String? ?? '').compareTo(
              a['paidAt'] as String? ?? '',
            );
            if (byTime != 0) return byTime;
            return (b['id'] as String? ?? '').compareTo(
              a['id'] as String? ?? '',
            );
          });
    return rows.skip(offset).take(limit + 1).toList();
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
  }) async {
    final rows = _filteredPayments(
      await readPayments(),
      customerId: customerId,
      method: method,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
      searchCustomerIds: searchCustomerIds,
    );

    // Sort: paidAt desc, id desc.
    rows.sort((a, b) {
      final ta =
          _storedInstant(a['paidAt']) ?? DateTime.fromMillisecondsSinceEpoch(0);
      final tb =
          _storedInstant(b['paidAt']) ?? DateTime.fromMillisecondsSinceEpoch(0);
      final cmp = tb.compareTo(ta);
      if (cmp != 0) return cmp;
      return ((b['id'] as String?) ?? '').compareTo((a['id'] as String?) ?? '');
    });

    // Mirror the server's embedded load challan number.
    final challanByLoad = {
      for (final l in await readLoads())
        l['id'] as String: l['challanNumber'] as String? ?? '',
    };
    return [
      for (final p in rows.skip(offset).take(limit + 1))
        {...p, 'loadChallanNumber': challanByLoad[p['loadId']] ?? ''},
    ];
  }

  @override
  Future<Map<String, dynamic>> readPaymentsSummary({
    String? customerId,
    String? method,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
    List<String>? searchCustomerIds,
  }) async {
    final rows = _filteredPayments(
      await readPayments(),
      customerId: customerId,
      method: method,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
      searchCustomerIds: searchCustomerIds,
    );
    return {
      'total_amount': rows.fold(0.0, (sum, p) => sum + _num(p['amount'])),
      'total_count': rows.length,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> readExpensesPage({
    required int offset,
    required int limit,
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
    String? truckId,
  }) async {
    final rows = _filteredExpenses(
      await readExpenses(),
      category: category,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
    );
    if (truckId != null) {
      rows.removeWhere((e) => (e['truckId'] as String? ?? '') != truckId);
    }

    // Sort: spentAt desc, id desc.
    rows.sort((a, b) {
      final ta =
          _storedInstant(a['spentAt']) ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final tb =
          _storedInstant(b['spentAt']) ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final cmp = tb.compareTo(ta);
      if (cmp != 0) return cmp;
      return ((b['id'] as String?) ?? '').compareTo((a['id'] as String?) ?? '');
    });

    return rows.skip(offset).take(limit + 1).toList();
  }

  @override
  Future<Map<String, dynamic>> readExpensesSummary({
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) async {
    final rows = _filteredExpenses(
      await readExpenses(),
      category: category,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
    );
    return {
      'total_amount': rows.fold(0.0, (sum, e) => sum + _num(e['amount'])),
      'total_count': rows.length,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> readCustomerLedgerPage({
    required String customerId,
    required int offset,
    required int limit,
    String? type,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async {
    var rows = await _fullCustomerLedger(customerId);

    if (type != null) {
      rows = rows.where((r) => r['entryType'] == type).toList();
    }
    final from = _dayStart(dateFrom);
    final toExclusive = _dayEndExclusive(dateTo);
    if (from != null) {
      rows = rows.where((r) => !_ledgerAt(r).isBefore(from)).toList();
    }
    if (toExclusive != null) {
      rows = rows.where((r) => _ledgerAt(r).isBefore(toExclusive)).toList();
    }

    return rows.skip(offset).take(limit + 1).toList();
  }

  @override
  Future<Map<String, dynamic>?> readCustomerBalance(String customerId) async {
    final customers = await readCustomers();
    final customer = customers.where((c) => c['id'] == customerId).firstOrNull;
    if (customer == null) return null;
    final balances = await readCustomerBalances();
    final row = balances
        .where((b) => b['customer_id'] == customerId)
        .firstOrNull;
    if (row == null) return null;
    return {...row, 'opening_balance': 0.0};
  }

  @override
  Future<List<TruckStats>> readTruckStats() async {
    final byTruck = <String, List<Map<String, dynamic>>>{};
    for (final l in await readLoads()) {
      final truckId = l['truckId'] as String?;
      if (truckId == null || truckId.isEmpty) continue;
      byTruck.putIfAbsent(truckId, () => []).add(l);
    }
    return [
      for (final entry in byTruck.entries)
        TruckStats(
          truckId: entry.key,
          loadCount: entry.value.length,
          totalSales: entry.value.fold(
            0.0,
            (sum, l) => sum + _num(l['totalAmount']),
          ),
        ),
    ];
  }

  @override
  Future<List<TruckPeriodStats>> readTruckStatsRange(ReportRange range) async {
    final message = range.validate();
    if (message != null) throw StateError(message);
    final from = _dayKey(range.from);
    final to = _dayKey(range.to);
    bool inRange(String? key) =>
        key != null && key.compareTo(from) >= 0 && key.compareTo(to) <= 0;

    final trips = <String, int>{};
    final earnings = <String, double>{};
    final quantity = <String, double>{};
    final units = <String, Set<String>>{};
    for (final l in await readLoads()) {
      final truckId = l['truckId'] as String? ?? '';
      if (truckId.isEmpty || !inRange(_istDayKey(l['loadedAt']))) continue;
      trips[truckId] = (trips[truckId] ?? 0) + 1;
      earnings[truckId] = (earnings[truckId] ?? 0) + _num(l['totalAmount']);
      quantity[truckId] = (quantity[truckId] ?? 0) + _num(l['quantity']);
      final unit = l['unit'] as String? ?? '';
      if (unit.isNotEmpty) units.putIfAbsent(truckId, () => {}).add(unit);
    }

    final spent = <String, double>{};
    for (final e in await readExpenses()) {
      final truckId = e['truckId'] as String? ?? '';
      if (truckId.isEmpty || !inRange(_istDayKey(e['spentAt']))) continue;
      spent[truckId] = (spent[truckId] ?? 0) + _num(e['amount']);
    }

    final ids = {...trips.keys, ...spent.keys}.toList()..sort();
    return [
      for (final id in ids)
        TruckPeriodStats(
          truckId: id,
          tripCount: trips[id] ?? 0,
          earnings: earnings[id] ?? 0,
          quantity: quantity[id] ?? 0,
          quantityUnit: !trips.containsKey(id)
              ? null
              : ((units[id]?.length ?? 0) == 1 ? units[id]!.single : 'mixed'),
          expenseTotal: spent[id] ?? 0,
        ),
    ];
  }

  @override
  Future<Map<String, dynamic>?> readExpense(String id) async {
    final expenses = await readExpenses();
    return expenses.where((e) => e['id'] == id).firstOrNull;
  }

  @override
  Future<Map<String, dynamic>> insertExpense(Map<String, dynamic> row) async {
    final expenses = await readExpenses();
    if (expenses.any((e) => e['id'] == row['id'])) {
      throw StateError('This expense already exists');
    }
    final inserted = Map<String, dynamic>.from(row);
    final proposedPayments = _salaryPaymentRows()
      ..removeWhere((payment) => payment['id'] == inserted['id']);
    final mirror = await _buildSalaryExpenseMirror(inserted, proposedPayments);
    if (mirror != null) proposedPayments.add(mirror);

    expenses.add(inserted);
    await writeExpenses(expenses);
    await _persistSalaryMirrorState(proposedPayments, mirror);
    return Map<String, dynamic>.from(inserted);
  }

  @override
  Future<Map<String, dynamic>> updateExpense(Map<String, dynamic> row) async {
    final expenses = await readExpenses();
    final index = expenses.indexWhere((e) => e['id'] == row['id']);
    if (index < 0) {
      throw StateError('This expense no longer exists');
    }
    final updated = <String, dynamic>{
      ...row,
      'createdAt': expenses[index]['createdAt'],
    };
    final proposedPayments = _salaryPaymentRows()
      ..removeWhere((payment) => payment['id'] == updated['id']);
    final mirror = await _buildSalaryExpenseMirror(updated, proposedPayments);
    if (mirror != null) proposedPayments.add(mirror);

    expenses[index] = updated;
    await writeExpenses(expenses);
    await _persistSalaryMirrorState(proposedPayments, mirror);
    return Map<String, dynamic>.from(updated);
  }

  // ── Expense bill photos (local mode keeps them on this device) ──────────

  /// Copies a picked photo out of image_picker's cache (which the OS may
  /// clear) into the app's own documents folder.
  @override
  Future<String?> uploadBillImage({
    required String expenseId,
    required String devicePath,
  }) async {
    final source = File(
      devicePath.startsWith('file:')
          ? Uri.parse(devicePath).toFilePath()
          : devicePath,
    );
    if (!await source.exists()) return null;
    final dir = Directory(
      '${(await getApplicationDocumentsDirectory()).path}/bill_images',
    );
    if (source.parent.path == dir.path) return source.path;
    await dir.create(recursive: true);
    final ext = BillImagePaths.extensionOf(devicePath);
    final copy = await source.copy('${dir.path}/$expenseId-${_uuid.v4()}.$ext');
    return copy.path;
  }

  @override
  Future<String> billImageUrl(String storedPath) async => storedPath;

  @override
  Future<void> removeBillImage(String storedPath) async {
    final file = File(storedPath);
    if (await file.exists()) await file.delete();
  }

  Future<Map<String, dynamic>?> _buildSalaryExpenseMirror(
    Map<String, dynamic> expense,
    List<Map<String, dynamic>> paymentRows, {
    bool historicalRepair = false,
    Map<String, dynamic>? preservedMirror,
  }) async {
    final isSalary = expense['category'] == 'salary';
    final labourId = (expense['labourId'] ?? '').toString();
    if (!isSalary || labourId.isEmpty) return null;
    final worker = (await readLabour())
        .where((item) => item['id'] == labourId)
        .firstOrNull;
    if (worker == null) {
      throw StateError('Labour is not available in this quarry');
    }
    final reviewed =
        worker['wageEffectiveFrom'] != null && _num(worker['wageRate']) > 0;

    final amount = _roundMoney(_num(expense['amount']));
    if (!amount.isFinite || amount <= 0 || amount > 999999999999.99) {
      throw StateError(
        'Salary amount must be between 0.01 and 999999999999.99',
      );
    }
    final paidAt = _storedInstant(expense['spentAt']);
    if (paidAt == null) throw StateError('Salary expense date is invalid');
    final paidDay = _dayKey(QuarryTime.dayOfInstant(paidAt));
    final today = _dayKey(QuarryTime.today());
    if (paidDay.compareTo(today) > 0) {
      throw StateError('Salary expense cannot be recorded in the future');
    }

    final id = expense['id'].toString();
    if (historicalRepair && preservedMirror != null) {
      // The existing same-id row proves expense ownership. Refresh its source
      // fields from the expense while retaining migration-time settlement
      // classification, even after the worker receives a later wage review.
      final otHours = _num(expense['otHours']);
      return {
        'id': id,
        'labourId': labourId,
        'amount': amount,
        'paidAt': paidAt.toUtc().toIso8601String(),
        'settlesThrough': preservedMirror['settlesThrough'],
        'createdAt':
            preservedMirror['createdAt'] ??
            expense['createdAt'] ??
            paidAt.toUtc().toIso8601String(),
        'note': otHours > 0 ? 'Salary expense (incl. OT)' : 'Salary expense',
        'expenseMirror': true,
      };
    }
    if (!historicalRepair) {
      final current = await _calculateLabourPayroll(
        labourId,
        today,
        excludePaymentId: id,
        paymentRows: paymentRows,
      );
      if (paidDay.compareTo(current['periodStart'].toString()) < 0) {
        throw StateError(
          'Salary expense date is before the current payroll period',
        );
      }
      if (amount > _num(current['pending'])) {
        throw StateError('Salary expense exceeds current pending wages');
      }
    }
    var full = false;
    // Historical repair cannot price an unreviewed legacy worker, but a
    // reviewed worker has canonical facts and can safely recover a missing
    // mirror's settlement classification.
    if (!historicalRepair || reviewed) {
      final onDate = await _calculateLabourPayroll(
        labourId,
        paidDay,
        excludePaymentId: id,
        paymentRows: paymentRows,
      );
      if (amount > _num(onDate['pending'])) {
        throw StateError('Salary expense exceeds pending wages');
      }
      full = _num(onDate['pending']) > 0 && amount == _num(onDate['pending']);
    }
    final otHours = _num(expense['otHours']);
    return {
      'id': id,
      'labourId': labourId,
      'amount': amount,
      'paidAt': paidAt.toUtc().toIso8601String(),
      'settlesThrough': full ? paidDay : null,
      'createdAt': expense['createdAt'] ?? paidAt.toUtc().toIso8601String(),
      'note': otHours > 0 ? 'Salary expense (incl. OT)' : 'Salary expense',
      'expenseMirror': true,
    };
  }

  Future<void> _persistSalaryMirrorState(
    List<Map<String, dynamic>> rows,
    Map<String, dynamic>? mirror,
  ) async {
    await _store.writeList(_kSalaryPayments, rows);
    if (mirror?['settlesThrough'] != null) {
      final labour = await readLabour();
      final index = labour.indexWhere(
        (worker) => worker['id'] == mirror!['labourId'],
      );
      if (index >= 0) labour[index]['otHours'] = 0;
      await writeLabour(labour);
    }
    await _syncEmbeddedSalaryPayments();
  }

  Future<void> _reconcileSalaryExpenseMirrors() async {
    final expenses = await readExpenses();
    final expenseIds = expenses.map((row) => row['id'].toString()).toSet();
    final existingById = <String, Map<String, dynamic>>{
      for (final row in _salaryPaymentRows())
        row['id'].toString(): Map<String, dynamic>.from(row),
    };
    final rows = existingById.values.map(Map<String, dynamic>.from).toList()
      ..removeWhere(
        (row) =>
            expenseIds.contains(row['id'].toString()) ||
            row['expenseMirror'] == true,
      );
    final salaryExpenses =
        expenses
            .where(
              (row) =>
                  row['category'] == 'salary' &&
                  (row['labourId'] ?? '').toString().isNotEmpty,
            )
            .map(Map<String, dynamic>.from)
            .toList()
          ..sort((a, b) {
            final byInstant =
                (_storedInstant(a['spentAt']) ??
                        DateTime.fromMillisecondsSinceEpoch(0))
                    .compareTo(
                      _storedInstant(b['spentAt']) ??
                          DateTime.fromMillisecondsSinceEpoch(0),
                    );
            if (byInstant != 0) return byInstant;
            return a['id'].toString().compareTo(b['id'].toString());
          });
    final fullMirrors = <Map<String, dynamic>>[];
    for (final expense in salaryExpenses) {
      final existing = existingById[expense['id'].toString()];
      final mirror = await _buildSalaryExpenseMirror(
        expense,
        rows,
        historicalRepair: true,
        preservedMirror: existing,
      );
      if (mirror == null) continue;
      rows.add(mirror);
      if (mirror['settlesThrough'] != null) fullMirrors.add(mirror);
    }
    await _store.writeList(_kSalaryPayments, rows);
    if (fullMirrors.isNotEmpty) {
      final labour = await readLabour();
      final settledIds = fullMirrors
          .map((row) => row['labourId'].toString())
          .toSet();
      for (final worker in labour) {
        if (settledIds.contains(worker['id'])) worker['otHours'] = 0;
      }
      await writeLabour(labour);
    }
    await _syncEmbeddedSalaryPayments();
  }

  @override
  Future<CustomerHistoryCounts> countCustomerHistory(String customerId) async {
    final loads = await readLoads();
    final payments = await readPayments();
    return CustomerHistoryCounts(
      loads: loads.where((l) => l['customerId'] == customerId).length,
      payments: payments.where((p) => p['customerId'] == customerId).length,
    );
  }

  @override
  Future<ExportChunk> readExportChunk(
    QuarryCollection collection, {
    ExportCursor? cursor,
    required int limit,
  }) async {
    if (limit < 1) {
      throw ArgumentError.value(limit, 'limit', 'must be at least 1');
    }
    final (rows, dateKey) = switch (collection) {
      QuarryCollection.loads => (await readLoads(), 'loadedAt'),
      QuarryCollection.payments => (await readPayments(), 'paidAt'),
      QuarryCollection.expenses => (await readExpenses(), 'spentAt'),
      _ => throw ArgumentError.value(
        collection,
        'collection',
        'only loads, payments and expenses can be exported in chunks',
      ),
    };
    return keysetChunk(rows, dateKey: dateKey, limit: limit, cursor: cursor);
  }

  @override
  Future<int> countCollection(QuarryCollection collection) async {
    final rows = switch (collection) {
      QuarryCollection.loads => await readLoads(),
      QuarryCollection.payments => await readPayments(),
      QuarryCollection.expenses => await readExpenses(),
      _ => throw ArgumentError.value(
        collection,
        'collection',
        'only loads, payments and expenses can be counted for an export',
      ),
    };
    return rows.length;
  }

  static DateTime _ledgerAt(Map<String, dynamic> row) =>
      _storedInstant(row['entryAt']) ?? DateTime.fromMillisecondsSinceEpoch(0);

  static String? _frozenName(Map<String, dynamic> load) {
    final name = load['productName'] as String?;
    return (name == null || name.isEmpty) ? null : name;
  }

  Future<List<Map<String, dynamic>>> _fullCustomerLedger(
    String customerId,
  ) async {
    final customers = await readCustomers();
    final customer = customers.where((c) => c['id'] == customerId).firstOrNull;
    if (customer == null) return [];

    final allLoads = await readLoads();
    final payments = await readPayments();
    final products = await readProducts();
    final trucks = await readTrucks();
    final productNames = {
      for (final p in products) p['id'] as String: p['name'] as String? ?? '',
    };
    final truckNumbers = {
      for (final t in trucks) t['id'] as String: t['number'] as String? ?? '',
    };
    final challanByLoad = {
      for (final l in allLoads)
        l['id'] as String: l['challanNumber'] as String? ?? '',
    };

    final entries = <Map<String, dynamic>>[
      for (final l in allLoads.where((l) => l['customerId'] == customerId))
        {
          'entryType': 'load',
          'entryId': l['id'],
          'entryAt': l['loadedAt'],
          'amount': _num(l['totalAmount']),
          'challanNumber': l['challanNumber'] ?? '',
          'loadId': '',
          'truckNumber': truckNumbers[l['truckId']] ?? '',
          // The name frozen on the load, as the server's customer_ledger
          // returns it. Local rows saved before the name was frozen fall back
          // to the live product.
          'productName': _frozenName(l) ?? productNames[l['productId']] ?? '',
          'quantity': l['quantity'],
          'unit': l['unit'],
          'rate': l['rate'],
          'paymentStatus': l['paymentStatus'],
          'method': null,
          'reference': '',
          'notes': l['notes'] ?? '',
        },
      for (final p in _linkedPaymentsForCustomer(
        allLoads,
        payments,
        customerId,
      ))
        {
          'entryType': 'payment',
          'entryId': p['id'],
          'entryAt': p['paidAt'],
          'amount': _num(p['amount']),
          'challanNumber': challanByLoad[p['loadId']] ?? '',
          'loadId': p['loadId'] ?? '',
          'truckNumber': '',
          'receiptNumber': p['receiptNumber'] ?? '',
          'productName': '',
          'quantity': null,
          'unit': null,
          'rate': null,
          'paymentStatus': null,
          'method': p['method'],
          'reference': p['reference'] ?? '',
          'notes': p['notes'] ?? '',
        },
    ];

    entries.sort((a, b) {
      final byTime = _ledgerAt(b).compareTo(_ledgerAt(a));
      if (byTime != 0) return byTime;
      final byType = kLedgerTypeRank[a['entryType']]!.compareTo(
        kLedgerTypeRank[b['entryType']]!,
      );
      if (byType != 0) return byType;
      return (b['entryId'] as String).compareTo(a['entryId'] as String);
    });

    var balance = 0.0;
    for (var i = entries.length - 1; i >= 0; i--) {
      final e = entries[i];
      balance += e['entryType'] == 'load'
          ? _num(e['amount'])
          : -_num(e['amount']);
      e['balanceAfter'] = balance;
    }
    return entries;
  }

  List<Map<String, dynamic>> _filteredExpenses(
    List<Map<String, dynamic>> source, {
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) {
    var rows = List<Map<String, dynamic>>.from(source);

    if (category != null) {
      rows = rows.where((e) => e['category'] == category).toList();
    }
    final from = _dayStart(dateFrom);
    final toExclusive = _dayEndExclusive(dateTo);
    if (from != null) {
      rows = rows.where((e) {
        final dt = _storedInstant(e['spentAt']);
        return dt != null && !dt.isBefore(from);
      }).toList();
    }
    if (toExclusive != null) {
      rows = rows.where((e) {
        final dt = _storedInstant(e['spentAt']);
        return dt != null && dt.isBefore(toExclusive);
      }).toList();
    }
    final query = searchQuery?.trim().toLowerCase() ?? '';
    if (query.isNotEmpty) {
      rows = rows.where((e) {
        final title = (e['title'] as String? ?? '').toLowerCase();
        final notes = (e['notes'] as String? ?? '').toLowerCase();
        return title.contains(query) || notes.contains(query);
      }).toList();
    }

    return rows;
  }

  /// Payments that settle this customer's live loads. Opening balances and
  /// unlinked payments were retired in 0049.
  Iterable<Map<String, dynamic>> _linkedPaymentsForCustomer(
    List<Map<String, dynamic>> loads,
    List<Map<String, dynamic>> payments,
    String customerId,
  ) {
    final loadIds = loads
        .where((l) => l['customerId'] == customerId)
        .map((l) => l['id'] as String)
        .toSet();
    return payments.where(
      (p) =>
          p['customerId'] == customerId &&
          loadIds.contains(p['loadId'] as String? ?? ''),
    );
  }

  List<Map<String, dynamic>> _filteredPayments(
    List<Map<String, dynamic>> source, {
    String? customerId,
    String? method,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
    List<String>? searchCustomerIds,
  }) {
    var rows = List<Map<String, dynamic>>.from(source);

    if (customerId != null) {
      rows = rows.where((p) => p['customerId'] == customerId).toList();
    }
    if (method != null) {
      rows = rows.where((p) => p['method'] == method).toList();
    }
    final from = _dayStart(dateFrom);
    final toExclusive = _dayEndExclusive(dateTo);
    if (from != null) {
      rows = rows.where((p) {
        final dt = _storedInstant(p['paidAt']);
        return dt != null && !dt.isBefore(from);
      }).toList();
    }
    if (toExclusive != null) {
      rows = rows.where((p) {
        final dt = _storedInstant(p['paidAt']);
        return dt != null && dt.isBefore(toExclusive);
      }).toList();
    }
    final query = searchQuery?.trim().toLowerCase() ?? '';
    if (query.isNotEmpty) {
      final ids = searchCustomerIds ?? const <String>[];
      rows = rows.where((p) {
        final notes = (p['notes'] as String? ?? '').toLowerCase();
        return notes.contains(query) || ids.contains(p['customerId']);
      }).toList();
    }

    return rows;
  }

  /// Parses a stored timestamp as an instant. Old/local rows without an
  /// offset hold quarry wall-clock components, so interpret those components
  /// as IST. Rows written as UTC keep their real instant.
  static DateTime? _storedInstant(dynamic value) {
    if (value is! String || value.isEmpty) return null;
    final parsed = DateTime.tryParse(value);
    if (parsed == null) return null;
    if (parsed.isUtc ||
        value.endsWith('Z') ||
        RegExp(r'[+-]\d\d:\d\d$').hasMatch(value)) {
      return parsed.toUtc();
    }
    return DateTime.utc(
      parsed.year,
      parsed.month,
      parsed.day,
      parsed.hour,
      parsed.minute,
      parsed.second,
      parsed.millisecond,
      parsed.microsecond,
    ).subtract(QuarryTime.offset);
  }

  /// UTC start of the IST day represented by [day], matching Supabase reads.
  static DateTime? _dayStart(DateTime? day) =>
      day == null ? null : QuarryTime.dayStartUtc(day);

  /// UTC start of the next IST day (the exclusive range end).
  static DateTime? _dayEndExclusive(DateTime? day) =>
      day == null ? null : QuarryTime.dayEndExclusiveUtc(day);
}

/// Mutable per-day tally used while building a [DailyReport] locally.
class _DayAccumulator {
  _DayAccumulator(this.day);

  final DateTime day;
  int loads = 0;
  double sales = 0;
  double expenses = 0;
  double cash = 0;
  double upi = 0;
  double bank = 0;
  double cheque = 0;
  double credit = 0;

  DailyReportDay toDay() => DailyReportDay(
    day: day,
    totalLoads: loads,
    totalSales: sales,
    totalExpenses: expenses,
    cashCollected: cash,
    upiCollected: upi,
    bankCollected: bank,
    chequeCollected: cheque,
    totalCollected: cash + upi + bank + cheque,
    creditOutstanding: credit,
    netProfit: sales - expenses,
  );
}
