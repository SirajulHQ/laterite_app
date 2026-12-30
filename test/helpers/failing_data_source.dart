import 'package:quarry_manager/core/data/quarry_data_source.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/reports/model/daily_report.dart';
import 'package:quarry_manager/features/reports/model/product_report.dart';
import 'package:quarry_manager/features/reports/model/report_range.dart';
import 'package:quarry_manager/features/trucks/model/truck_period_stats.dart';
import 'package:quarry_manager/features/trucks/model/truck_stats.dart';

/// A [QuarryDataSource] stub whose writes throw [StateError] when [shouldFail] is true.
class FailingDataSource implements QuarryDataSource {
  bool shouldFail = false;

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
    final loadId = input['loadId'] as String? ?? '';
    if (loadId.isEmpty) throw StateError('Choose an unpaid challan');
    final load = _loads.where((l) => l['id'] == loadId).firstOrNull;
    if (load == null || load['customerId'] != input['customerId']) {
      throw StateError('That load does not belong to this customer');
    }
    final collected = _payments
        .where((p) => p['loadId'] == loadId)
        .fold(0.0, (s, p) => s + _n(p['amount']));
    if (_n(input['amount']) > _n(load['totalAmount']) - collected + 0.005) {
      throw StateError('Payment exceeds the challan due');
    }
    _payments.add(input);
    return input;
  }

  @override
  Future<Map<String, dynamic>> softDeletePayment(String id) async {
    _checkFail();
    final index = _payments.indexWhere((p) => p['id'] == id);
    if (index < 0) {
      throw StateError('Payment not found in this quarry, or already deleted');
    }
    return Map<String, dynamic>.from(_payments.removeAt(index));
  }

  @override
  Future<Map<String, dynamic>?> fetchLoad(String id) async =>
      _loads.where((l) => l['id'] == id).firstOrNull;

  @override
  Future<Map<String, dynamic>> updateLoad(Map<String, dynamic> row) async {
    _checkFail();
    final index = _loads.indexWhere((l) => l['id'] == row['id']);
    if (index < 0) throw StateError('This load no longer exists');
    final updated = <String, dynamic>{
      ..._loads[index],
      ...row,
      'challanNumber': _loads[index]['challanNumber'],
    };
    _loads[index] = updated;
    return Map<String, dynamic>.from(updated);
  }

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
  Future<Map<String, dynamic>> saveLabourWorker(
    Map<String, dynamic> input,
  ) async {
    _checkFail();
    final index = _labour.indexWhere((row) => row['id'] == input['id']);
    if (index >= 0) {
      _labour[index] = Map<String, dynamic>.from(input);
    } else {
      _labour.add(Map<String, dynamic>.from(input));
    }
    return Map<String, dynamic>.from(input);
  }

  @override
  Future<List<Map<String, dynamic>>> readLabourPayrollSummary(
    String asOf,
  ) async => const [];

  @override
  Future<List<Map<String, dynamic>>> readLabourAttendanceMonth({
    required String labourId,
    required String month,
  }) async => const [];

  @override
  Future<List<Map<String, dynamic>>> readLabourWageLedgerPage({
    required String labourId,
    required String asOf,
    required int offset,
    required int limit,
  }) async => const [];

  @override
  Future<Map<String, dynamic>> countLabourHistory(String labourId) async => {
    'attendanceCount': 0,
    'overtimeCount': 0,
    'advancesCount': 0,
    'salaryPaymentsCount': 0,
  };

  @override
  Future<Map<String, dynamic>?> setLabourAttendance({
    required String labourId,
    required String date,
    required String? status,
  }) async {
    _checkFail();
    if (status == null) return null;
    return {
      'id': 'attendance-$labourId-$date',
      'labourId': labourId,
      'date': date,
      'status': status,
    };
  }

  @override
  Future<Map<String, dynamic>> logLabourOvertime(
    Map<String, dynamic> input,
  ) async {
    _checkFail();
    return Map<String, dynamic>.from(input);
  }

  @override
  Future<Map<String, dynamic>> deleteLabourOvertime(String id) async {
    _checkFail();
    return {'id': id, 'labourId': '', 'workDate': '1970-01-01'};
  }

  @override
  Future<Map<String, dynamic>> restoreLabourOvertime(String id) async {
    _checkFail();
    return {'id': id, 'labourId': '', 'workDate': '1970-01-01'};
  }

  @override
  Future<Map<String, dynamic>> recordLabourAdvance(
    Map<String, dynamic> input,
  ) async {
    _checkFail();
    return Map<String, dynamic>.from(input);
  }

  @override
  Future<Map<String, dynamic>> deleteLabourAdvance(String id) async {
    _checkFail();
    return {'id': id, 'labourId': '', 'advanceDate': '1970-01-01'};
  }

  @override
  Future<Map<String, dynamic>> restoreLabourAdvance(String id) async {
    _checkFail();
    return {'id': id, 'labourId': '', 'advanceDate': '1970-01-01'};
  }

  @override
  Future<Map<String, dynamic>> payLabourWages(
    Map<String, dynamic> input,
  ) async {
    _checkFail();
    return Map<String, dynamic>.from(input);
  }

  @override
  Future<List<Map<String, dynamic>>> readSalaryPaymentsPage({
    required String labourId,
    required int offset,
    required int limit,
  }) async => const [];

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
    List<String>? tableNames,
    String? actorId,
    String? action,
    DateTime? from,
    DateTime? to,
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
        _payments.removeWhere((p) => p['loadId'] == id);
      case QuarryCollection.payments:
        _payments.removeWhere((e) => e['id'] == id);
    }
  }

  // ── Phase 5F aggregate reads (compute from stored data) ─────────────────────

  double _n(dynamic v) => (v as num?)?.toDouble() ?? 0;

  bool _dayMatch(dynamic ts, int year, int month, int day) {
    if (ts is! String) return false;
    final dt = DateTime.tryParse(ts);
    return dt != null && dt.year == year && dt.month == month && dt.day == day;
  }

  @override
  Future<Map<String, dynamic>?> readDailySummary(String isoDay) async {
    final parts = isoDay.split('-');
    final y = int.parse(parts[0]);
    final mo = int.parse(parts[1]);
    final d = int.parse(parts[2]);
    final dl = _loads.where((l) => _dayMatch(l['loadedAt'], y, mo, d)).toList();
    final dp = _payments
        .where((p) => _dayMatch(p['paidAt'], y, mo, d))
        .toList();
    final de = _expenses
        .where((e) => _dayMatch(e['spentAt'], y, mo, d))
        .toList();
    final ts = dl.fold(0.0, (s, l) => s + _n(l['totalAmount']));
    final te = de.fold(0.0, (s, e) => s + _n(e['amount']));
    return {
      'day': isoDay,
      'total_loads': dl.length,
      'total_sales': ts,
      'total_expenses': te,
      'cash_collected': dp
          .where((p) => p['method'] == 'cash')
          .fold(0.0, (s, p) => s + _n(p['amount'])),
      'upi_collected': dp
          .where((p) => p['method'] == 'upi')
          .fold(0.0, (s, p) => s + _n(p['amount'])),
      'bank_collected': dp
          .where((p) => p['method'] == 'bank')
          .fold(0.0, (s, p) => s + _n(p['amount'])),
      'cheque_collected': dp
          .where((p) => p['method'] == 'cheque')
          .fold(0.0, (s, p) => s + _n(p['amount'])),
      'total_collected': dp.fold(0.0, (s, p) => s + _n(p['amount'])),
      'credit_outstanding': dl
          .where((l) => l['paymentStatus'] != 'paid')
          .fold(0.0, (s, l) => s + _n(l['totalAmount']) - _n(l['paidAmount'])),
      'net_profit': ts - te,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> readProductBreakdown(String isoDay) async {
    final parts = isoDay.split('-');
    final y = int.parse(parts[0]);
    final mo = int.parse(parts[1]);
    final d = int.parse(parts[2]);
    final byPid = <String, Map<String, dynamic>>{};
    for (final l in _loads.where((l) => _dayMatch(l['loadedAt'], y, mo, d))) {
      final pid = l['productId'] as String? ?? '';
      final b = byPid.putIfAbsent(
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
      b['quantity'] = _n(b['quantity']) + _n(l['quantity']);
      b['amount'] = _n(b['amount']) + _n(l['totalAmount']);
    }
    return byPid.values.toList();
  }

  @override
  Future<List<Map<String, dynamic>>> readSalesTrend(int days) async {
    final now = DateTime.now();
    return List.generate(days, (i) {
      final day = DateTime(now.year, now.month, now.day - (days - 1 - i));
      final iso =
          '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
      final total = _loads
          .where((l) => _dayMatch(l['loadedAt'], day.year, day.month, day.day))
          .fold(0.0, (s, l) => s + _n(l['totalAmount']));
      return {'day': iso, 'total': total};
    });
  }

  Iterable<Map<String, dynamic>> _linkedPaymentsFor(String customerId) {
    final loadIds = _loads
        .where((l) => l['customerId'] == customerId)
        .map((l) => l['id'] as String)
        .toSet();
    return _payments.where(
      (p) =>
          p['customerId'] == customerId &&
          loadIds.contains(p['loadId'] as String? ?? ''),
    );
  }

  @override
  Future<Map<String, dynamic>> readDashboardTotals() async {
    double outstanding = 0;
    for (final c in _customers) {
      final billed = _loads
          .where((l) => l['customerId'] == c['id'])
          .fold(0.0, (s, l) => s + _n(l['totalAmount']));
      final collected = _linkedPaymentsFor(
        c['id'] as String,
      ).fold(0.0, (s, p) => s + _n(p['amount']));
      outstanding += billed - collected;
    }
    return {
      'total_outstanding': outstanding,
      'total_expenses': _expenses.fold(0.0, (s, e) => s + _n(e['amount'])),
      'total_labour_pay': _labour.fold(
        0.0,
        (s, l) => s + _n(l['salary']) + _n(l['otHours']) * _n(l['otRate']),
      ),
      'total_loads': _loads.length,
      'total_sales': _loads.fold(0.0, (s, l) => s + _n(l['totalAmount'])),
      'overdue_customers': _customers.where((c) {
        final billed = _loads
            .where((l) => l['customerId'] == c['id'])
            .fold(0.0, (s, l) => s + _n(l['totalAmount']));
        final collected = _linkedPaymentsFor(
          c['id'] as String,
        ).fold(0.0, (s, p) => s + _n(p['amount']));
        return billed - collected > 0.5;
      }).length,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> readCustomerBalances() async =>
      _customers.map((c) {
        final billed = _loads
            .where((l) => l['customerId'] == c['id'])
            .fold(0.0, (s, l) => s + _n(l['totalAmount']));
        final collected = _linkedPaymentsFor(
          c['id'] as String,
        ).fold(0.0, (s, p) => s + _n(p['amount']));
        return {
          'customer_id': c['id'],
          'name': c['name'],
          'outstanding': billed - collected,
          'total_billed': billed,
          'total_collected': collected,
        };
      }).toList();

  String? _istDayKey(dynamic ts) {
    if (ts is! String) return null;
    final dt = DateTime.tryParse(ts);
    if (dt == null) return null;
    final ist = dt.toUtc().add(kIstOffset);
    return '${ist.year.toString().padLeft(4, '0')}-'
        '${ist.month.toString().padLeft(2, '0')}-'
        '${ist.day.toString().padLeft(2, '0')}';
  }

  String _dayKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  @override
  Future<DailyReport> readDailyReportRange(ReportRange range) async {
    final message = range.validate();
    if (message != null) throw StateError(message);
    final rows = <Map<String, dynamic>>[];
    final totals = <String, double>{};
    void add(String k, double v) => totals[k] = (totals[k] ?? 0) + v;
    for (
      var d = range.from;
      !d.isAfter(range.to);
      d = d.add(const Duration(days: 1))
    ) {
      final key = _dayKey(d);
      final dl = _loads.where((l) => _istDayKey(l['loadedAt']) == key).toList();
      final dp = _payments
          .where((p) => _istDayKey(p['paidAt']) == key)
          .toList();
      final de = _expenses
          .where((e) => _istDayKey(e['spentAt']) == key)
          .toList();
      final sales = dl.fold(0.0, (s, l) => s + _n(l['totalAmount']));
      final spent = de.fold(0.0, (s, e) => s + _n(e['amount']));
      final cash = dp
          .where((p) => p['method'] == 'cash')
          .fold(0.0, (s, p) => s + _n(p['amount']));
      final upi = dp
          .where((p) => p['method'] == 'upi')
          .fold(0.0, (s, p) => s + _n(p['amount']));
      final bank = dp
          .where((p) => p['method'] == 'bank')
          .fold(0.0, (s, p) => s + _n(p['amount']));
      final cheque = dp
          .where((p) => p['method'] == 'cheque')
          .fold(0.0, (s, p) => s + _n(p['amount']));
      final credit = dl
          .where((l) => l['paymentStatus'] != 'paid')
          .fold(0.0, (s, l) => s + _n(l['totalAmount']) - _n(l['paidAmount']));
      rows.add({
        'is_total': false,
        'day': key,
        'total_loads': dl.length,
        'total_sales': sales,
        'total_expenses': spent,
        'cash_collected': cash,
        'upi_collected': upi,
        'bank_collected': bank,
        'cheque_collected': cheque,
        'total_collected': cash + upi + bank + cheque,
        'credit_outstanding': credit,
        'net_profit': sales - spent,
      });
      add('total_loads', dl.length.toDouble());
      add('total_sales', sales);
      add('total_expenses', spent);
      add('cash_collected', cash);
      add('upi_collected', upi);
      add('bank_collected', bank);
      add('cheque_collected', cheque);
      add('total_collected', cash + upi + bank + cheque);
      add('credit_outstanding', credit);
      add('net_profit', sales - spent);
    }
    rows.add({
      'is_total': true,
      'day': null,
      'total_loads': (totals['total_loads'] ?? 0).toInt(),
      'total_sales': totals['total_sales'] ?? 0,
      'total_expenses': totals['total_expenses'] ?? 0,
      'cash_collected': totals['cash_collected'] ?? 0,
      'upi_collected': totals['upi_collected'] ?? 0,
      'bank_collected': totals['bank_collected'] ?? 0,
      'cheque_collected': totals['cheque_collected'] ?? 0,
      'total_collected': totals['total_collected'] ?? 0,
      'credit_outstanding': totals['credit_outstanding'] ?? 0,
      'net_profit': totals['net_profit'] ?? 0,
    });
    return DailyReport.fromRows(rows);
  }

  @override
  Future<ProductReport> readProductReportRange(ReportRange range) async {
    final message = range.validate();
    if (message != null) throw StateError(message);
    final from = _dayKey(range.from);
    final to = _dayKey(range.to);
    final byPid = <String, Map<String, dynamic>>{};
    for (final l in _loads) {
      final key = _istDayKey(l['loadedAt']);
      if (key == null || key.compareTo(from) < 0 || key.compareTo(to) > 0) {
        continue;
      }
      final pid = l['productId'] as String? ?? '';
      final b = byPid.putIfAbsent(
        pid,
        () => {'product_id': pid, 'loads': 0, 'quantity': 0.0, 'amount': 0.0},
      );
      b['loads'] = (b['loads'] as int) + 1;
      b['quantity'] = _n(b['quantity']) + _n(l['quantity']);
      b['amount'] = _n(b['amount']) + _n(l['totalAmount']);
    }
    final rows = byPid.values.toList()
      ..sort((a, b) {
        final byAmount = _n(b['amount']).compareTo(_n(a['amount']));
        if (byAmount != 0) return byAmount;
        return (a['product_id'] as String).compareTo(b['product_id'] as String);
      });
    return ProductReport.fromRows(rows);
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
    var rows = List<Map<String, dynamic>>.from(_loads);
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
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final q = searchQuery.trim().toLowerCase();
      rows = rows.where((l) {
        final challan = (l['challanNumber'] as String? ?? '').toLowerCase();
        final driver = (l['driverName'] as String? ?? '').toLowerCase();
        return challan.contains(q) || driver.contains(q);
      }).toList();
    }
    rows.sort((a, b) {
      final ta = a['loadedAt'] as String? ?? '';
      final tb = b['loadedAt'] as String? ?? '';
      final cmp = tb.compareTo(ta);
      if (cmp != 0) return cmp;
      return ((b['id'] as String?) ?? '').compareTo((a['id'] as String?) ?? '');
    });
    return rows.skip(offset).take(limit + 1).toList();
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
    final rows = await readLoadsPage(
      offset: 0,
      limit: 1000000,
      customerId: customerId,
      productId: productId,
      truckId: truckId,
      paymentStatus: paymentStatus,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
    );
    return {
      'total_amount': rows.fold(0.0, (s, l) => s + _n(l['totalAmount'])),
      'total_quantity': rows.fold(0.0, (s, l) => s + _n(l['quantity'])),
      'total_count': rows.length,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> readUnpaidLoadsPage({
    required String customerId,
    required int offset,
    required int limit,
  }) async {
    final rows =
        _loads
            .where(
              (load) =>
                  load['customerId'] == customerId &&
                  (load['paymentStatus'] == 'credit' ||
                      load['paymentStatus'] == 'partial'),
            )
            .map(Map<String, dynamic>.from)
            .toList()
          ..sort((a, b) {
            final byTime = (b['loadedAt'] as String? ?? '').compareTo(
              a['loadedAt'] as String? ?? '',
            );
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
        _payments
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
    final rows = _filterPayments(
      customerId: customerId,
      method: method,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
      searchCustomerIds: searchCustomerIds,
    );
    rows.sort((a, b) {
      final ta = a['paidAt'] as String? ?? '';
      final tb = b['paidAt'] as String? ?? '';
      final cmp = tb.compareTo(ta);
      if (cmp != 0) return cmp;
      return ((b['id'] as String?) ?? '').compareTo((a['id'] as String?) ?? '');
    });
    return rows.skip(offset).take(limit + 1).toList();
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
    final rows = _filterPayments(
      customerId: customerId,
      method: method,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
      searchCustomerIds: searchCustomerIds,
    );
    return {
      'total_amount': rows.fold(0.0, (s, p) => s + _n(p['amount'])),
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
    final rows = _filterExpenses(
      category: category,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
    );
    if (truckId != null) {
      rows.removeWhere((e) => (e['truckId'] as String? ?? '') != truckId);
    }
    rows.sort((a, b) {
      final ta = a['spentAt'] as String? ?? '';
      final tb = b['spentAt'] as String? ?? '';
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
    final rows = _filterExpenses(
      category: category,
      dateFrom: dateFrom,
      dateTo: dateTo,
      searchQuery: searchQuery,
    );
    return {
      'total_amount': rows.fold(0.0, (s, e) => s + _n(e['amount'])),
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
    final customer = _customers.where((c) => c['id'] == customerId).firstOrNull;
    if (customer == null) return [];

    DateTime at(Map<String, dynamic> r) =>
        DateTime.tryParse(r['entryAt'] as String? ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0);

    final entries = <Map<String, dynamic>>[
      for (final l in _loads.where((l) => l['customerId'] == customerId))
        {
          'entryType': 'load',
          'entryId': l['id'],
          'entryAt': l['loadedAt'],
          'amount': _n(l['totalAmount']),
          'challanNumber': l['challanNumber'] ?? '',
          'loadId': '',
          'productName': '',
          'quantity': l['quantity'],
          'unit': l['unit'],
          'rate': l['rate'],
          'paymentStatus': l['paymentStatus'],
          'method': null,
          'reference': '',
          'notes': l['notes'] ?? '',
        },
      for (final p in _linkedPaymentsFor(customerId))
        {
          'entryType': 'payment',
          'entryId': p['id'],
          'entryAt': p['paidAt'],
          'amount': _n(p['amount']),
          'challanNumber': '',
          'loadId': p['loadId'] ?? '',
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
      final byTime = at(b).compareTo(at(a));
      if (byTime != 0) return byTime;
      final byType = kLedgerTypeRank[a['entryType']]!.compareTo(
        kLedgerTypeRank[b['entryType']]!,
      );
      if (byType != 0) return byType;
      return (b['entryId'] as String).compareTo(a['entryId'] as String);
    });
    var balance = 0.0;
    for (var i = entries.length - 1; i >= 0; i--) {
      balance += entries[i]['entryType'] == 'load'
          ? _n(entries[i]['amount'])
          : -_n(entries[i]['amount']);
      entries[i]['balanceAfter'] = balance;
    }

    var rows = entries;
    if (type != null) {
      rows = rows.where((r) => r['entryType'] == type).toList();
    }
    if (dateFrom != null) {
      final from = DateTime(dateFrom.year, dateFrom.month, dateFrom.day);
      rows = rows.where((r) => !at(r).isBefore(from)).toList();
    }
    if (dateTo != null) {
      final end = DateTime(dateTo.year, dateTo.month, dateTo.day + 1);
      rows = rows.where((r) => at(r).isBefore(end)).toList();
    }
    return rows.skip(offset).take(limit + 1).toList();
  }

  @override
  Future<Map<String, dynamic>?> readCustomerBalance(String customerId) async {
    final customer = _customers.where((c) => c['id'] == customerId).firstOrNull;
    if (customer == null) return null;
    final billed = _loads
        .where((l) => l['customerId'] == customerId)
        .fold(0.0, (s, l) => s + _n(l['totalAmount']));
    final collected = _linkedPaymentsFor(
      customerId,
    ).fold(0.0, (s, p) => s + _n(p['amount']));
    return {
      'customer_id': customerId,
      'name': customer['name'],
      'outstanding': billed - collected,
      'total_billed': billed,
      'total_collected': collected,
      'opening_balance': 0.0,
    };
  }

  // ── Batch F step 7 reads (always succeed, like the other reads) ───────────

  @override
  Future<List<TruckPeriodStats>> readTruckStatsRange(ReportRange range) async =>
      const [];

  @override
  Future<List<TruckStats>> readTruckStats() async {
    final byTruck = <String, List<Map<String, dynamic>>>{};
    for (final l in _loads) {
      byTruck.putIfAbsent(l['truckId'] as String, () => []).add(l);
    }
    return [
      for (final e in byTruck.entries)
        TruckStats(
          truckId: e.key,
          loadCount: e.value.length,
          totalSales: e.value.fold(0.0, (s, l) => s + _n(l['totalAmount'])),
        ),
    ];
  }

  @override
  Future<Map<String, dynamic>?> readExpense(String id) async =>
      _expenses.where((e) => e['id'] == id).firstOrNull;

  @override
  Future<Map<String, dynamic>> insertExpense(Map<String, dynamic> row) async {
    _checkFail();
    final inserted = Map<String, dynamic>.from(row);
    _expenses.add(inserted);
    return Map<String, dynamic>.from(inserted);
  }

  @override
  Future<Map<String, dynamic>> updateExpense(Map<String, dynamic> row) async {
    _checkFail();
    final index = _expenses.indexWhere((e) => e['id'] == row['id']);
    if (index < 0) throw StateError('This expense no longer exists');
    final updated = <String, dynamic>{
      ...row,
      'createdAt': _expenses[index]['createdAt'],
    };
    _expenses[index] = updated;
    return Map<String, dynamic>.from(updated);
  }

  /// Stored bill photos by path, so tests can see uploads and removals.
  final Map<String, String> billImages = {};

  @override
  Future<String?> uploadBillImage({
    required String expenseId,
    required String devicePath,
  }) async {
    _checkFail();
    final stored = 'test-quarry-id/$expenseId/${billImages.length}.jpg';
    billImages[stored] = devicePath;
    return stored;
  }

  @override
  Future<String> billImageUrl(String storedPath) async =>
      'https://storage.test/$storedPath';

  @override
  Future<void> removeBillImage(String storedPath) async {
    billImages.remove(storedPath);
  }

  @override
  Future<CustomerHistoryCounts> countCustomerHistory(String customerId) async =>
      CustomerHistoryCounts(
        loads: _loads.where((l) => l['customerId'] == customerId).length,
        payments: _payments.where((p) => p['customerId'] == customerId).length,
      );

  @override
  Future<ExportChunk> readExportChunk(
    QuarryCollection collection, {
    ExportCursor? cursor,
    required int limit,
  }) async {
    final (rows, dateKey) = switch (collection) {
      QuarryCollection.loads => (_loads, 'loadedAt'),
      QuarryCollection.payments => (_payments, 'paidAt'),
      QuarryCollection.expenses => (_expenses, 'spentAt'),
      _ => throw ArgumentError.value(collection, 'collection'),
    };
    return keysetChunk(rows, dateKey: dateKey, limit: limit, cursor: cursor);
  }

  @override
  Future<int> countCollection(QuarryCollection collection) async =>
      switch (collection) {
        QuarryCollection.loads => _loads.length,
        QuarryCollection.payments => _payments.length,
        QuarryCollection.expenses => _expenses.length,
        _ => throw ArgumentError.value(collection, 'collection'),
      };

  /// Shared by the paged read and the summary, mirroring the single predicate
  /// the real sources share.
  List<Map<String, dynamic>> _filterExpenses({
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) {
    var rows = List<Map<String, dynamic>>.from(_expenses);
    if (category != null) {
      rows = rows.where((e) => e['category'] == category).toList();
    }
    if (dateFrom != null) {
      final from = DateTime(dateFrom.year, dateFrom.month, dateFrom.day);
      rows = rows.where((e) {
        final dt = DateTime.tryParse(e['spentAt'] as String? ?? '');
        return dt != null && !dt.isBefore(from);
      }).toList();
    }
    if (dateTo != null) {
      final end = DateTime(dateTo.year, dateTo.month, dateTo.day + 1);
      rows = rows.where((e) {
        final dt = DateTime.tryParse(e['spentAt'] as String? ?? '');
        return dt != null && dt.isBefore(end);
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

  /// Shared by the paged read and the summary, mirroring the single predicate
  /// the real sources share.
  List<Map<String, dynamic>> _filterPayments({
    String? customerId,
    String? method,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
    List<String>? searchCustomerIds,
  }) {
    var rows = List<Map<String, dynamic>>.from(_payments);
    if (customerId != null) {
      rows = rows.where((p) => p['customerId'] == customerId).toList();
    }
    if (method != null) {
      rows = rows.where((p) => p['method'] == method).toList();
    }
    if (dateFrom != null) {
      final from = DateTime(dateFrom.year, dateFrom.month, dateFrom.day);
      rows = rows.where((p) {
        final dt = DateTime.tryParse(p['paidAt'] as String? ?? '');
        return dt != null && !dt.isBefore(from);
      }).toList();
    }
    if (dateTo != null) {
      final end = DateTime(dateTo.year, dateTo.month, dateTo.day + 1);
      rows = rows.where((p) {
        final dt = DateTime.tryParse(p['paidAt'] as String? ?? '');
        return dt != null && dt.isBefore(end);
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
