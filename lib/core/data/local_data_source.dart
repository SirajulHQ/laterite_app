import 'package:uuid/uuid.dart';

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

  /// Allocates the next payment receipt number locally, mirroring the server's
  /// per-quarry, per-year sequence (0041). The dev data source has one quarry,
  /// so the year-specific key is the only partition it needs.
  Future<String> _nextReceiptNumber() async {
    final year = DateTime.now().year;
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
    final year = DateTime.now().year;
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
    // These values are frozen at creation, including the ordered labour names.
    final updated = <String, dynamic>{
      ...loads[index],
      ...row,
      'challanNumber': loads[index]['challanNumber'],
      'productName': loads[index]['productName'],
      'dispatcherName': loads[index]['dispatcherName'] ?? '',
      'labourAssignments': loads[index]['labourAssignments'] ?? const [],
    };
    loads[index] = updated;
    await writeLoads(loads);
    return Map<String, dynamic>.from(updated);
  }

  @override
  Future<Map<String, dynamic>> recordLabourPayment(
    Map<String, dynamic> input,
  ) async {
    final labourList = await readLabour();
    final index = labourList.indexWhere((l) => l['id'] == input['labourId']);
    if (index < 0) {
      throw StateError('Labour ${input['labourId']} was not found');
    }

    final payments = List<Map<String, dynamic>>.from(
      (labourList[index]['payments'] as List<dynamic>? ?? const []).map(
        (e) => Map<String, dynamic>.from(e as Map),
      ),
    );
    final entry = {
      'id': input['id'],
      'amount': input['amount'],
      'paidAt': input['paidAt'],
      'note': input['note'] ?? '',
    };
    payments.insert(0, entry);
    labourList[index] = {...labourList[index], 'payments': payments};
    await writeLabour(labourList);
    return entry;
  }

  @override
  Future<void> deleteLabourPayment(String labourId, String paymentId) async {
    final labourList = await readLabour();
    final index = labourList.indexWhere((l) => l['id'] == labourId);
    if (index < 0) return;

    final payments = List<Map<String, dynamic>>.from(
      (labourList[index]['payments'] as List<dynamic>? ?? const []).map(
        (e) => Map<String, dynamic>.from(e as Map),
      ),
    );
    payments.removeWhere((p) => p['id'] == paymentId);
    labourList[index] = {...labourList[index], 'payments': payments};
    await writeLabour(labourList);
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
    String? tableName,
    String? actorId,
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
      case QuarryCollection.expenses:
        final rows = await readExpenses();
        rows.removeWhere((e) => e['id'] == id);
        await writeExpenses(rows);
        // The server's trigger retires the salary mirror with the expense.
        await _mirrorSalaryPayment(id, null);
      case QuarryCollection.loads:
        final loads = await readLoads();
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
      // The server's primary key would reject this too.
      throw StateError('This expense already exists');
    }
    final inserted = Map<String, dynamic>.from(row);
    expenses.add(inserted);
    await writeExpenses(expenses);
    await _mirrorSalaryPayment(inserted['id'] as String, inserted);
    return Map<String, dynamic>.from(inserted);
  }

  @override
  Future<Map<String, dynamic>> updateExpense(Map<String, dynamic> row) async {
    final expenses = await readExpenses();
    final index = expenses.indexWhere((e) => e['id'] == row['id']);
    if (index < 0) {
      throw StateError('This expense no longer exists');
    }
    // createdAt is frozen, as on the server.
    final updated = <String, dynamic>{
      ...row,
      'createdAt': expenses[index]['createdAt'],
    };
    expenses[index] = updated;
    await writeExpenses(expenses);
    await _mirrorSalaryPayment(updated['id'] as String, updated);
    return Map<String, dynamic>.from(updated);
  }

  /// Local stand-in for the server's `sync_salary_payment` trigger (migration
  /// 0011): a salary expense with a labour is mirrored into that labour's
  /// salary history under the same id; any other state retires the mirror.
  /// [expense] is null when the expense was deleted.
  Future<void> _mirrorSalaryPayment(
    String id,
    Map<String, dynamic>? expense,
  ) async {
    final isSalary = expense != null && expense['category'] == 'salary';
    final labourId = (expense?['labourId'] as String?) ?? '';
    final otHours = _num(expense?['otHours']);
    final labour = await readLabour();
    var changed = false;
    for (final l in labour) {
      final payments = ((l['payments'] as List?) ?? const [])
          .whereType<Map>()
          .map((p) => Map<String, dynamic>.from(p))
          .toList();
      final hadMirror = payments.any((p) => p['id'] == id);
      final isTarget = isSalary && labourId.isNotEmpty && l['id'] == labourId;
      if (!hadMirror && !isTarget) continue;
      payments.removeWhere((p) => p['id'] == id);
      if (isTarget) {
        payments.add({
          'id': id,
          'amount': expense['amount'],
          'paidAt': expense['spentAt'],
          'note': otHours > 0 ? 'Salary expense (incl. OT)' : 'Salary expense',
        });
      }
      l['payments'] = payments;
      changed = true;
    }
    if (changed) await writeLabour(labour);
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
