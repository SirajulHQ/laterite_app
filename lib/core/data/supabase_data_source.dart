import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../features/expenses/model/bill_image_paths.dart';
import '../../features/reports/model/daily_report.dart';
import '../../features/reports/model/product_report.dart';
import '../../features/reports/model/report_range.dart';
import '../../features/trucks/model/truck_period_stats.dart';
import '../../features/trucks/model/truck_stats.dart';
import '../utils/error_helper.dart';
import '../utils/quarry_time.dart';
import 'quarry_data_source.dart';
import 'supabase_mapper.dart';

/// [QuarryDataSource] backed by Supabase.
class SupabaseDataSource implements QuarryDataSource {
  SupabaseDataSource(this._client, this._quarryId);

  final SupabaseClient _client;
  final String _quarryId;
  final Map<QuarryCollection, Map<String, Map<String, dynamic>>> _snapshots =
      {};

  Map<String, Map<String, dynamic>> _cacheFor(QuarryCollection c) =>
      _snapshots.putIfAbsent(c, () => {});

  static const Map<QuarryCollection, String> _softDeleteRpc = {
    QuarryCollection.products: 'soft_delete_product',
    QuarryCollection.customers: 'soft_delete_customer',
    QuarryCollection.trucks: 'soft_delete_truck',
    QuarryCollection.labour: 'soft_delete_labour',
    QuarryCollection.loads: 'soft_delete_load',
    QuarryCollection.payments: 'soft_delete_payment',
    QuarryCollection.expenses: 'soft_delete_expense',
  };

  @override
  Future<void> initialize() async {}

  // ── Reads ───────────────────────────────────────────────────────────────

  /// Reads a whole master-data table (products, customers, trucks) and keeps a
  /// snapshot so their bulk writes can skip unchanged rows.
  Future<List<Map<String, dynamic>>> _read(
    QuarryCollection collection,
    Map<String, dynamic> Function(Map<String, dynamic>) fromRow,
  ) async {
    final rows = await _client.from(collection.key).select();
    final cache = _cacheFor(collection)..clear();
    final mapped = <Map<String, dynamic>>[];
    for (final raw in rows) {
      final row = Map<String, dynamic>.from(raw as Map);
      cache[row['id'] as String] = row;
      mapped.add(fromRow(row));
    }
    return mapped;
  }

  @override
  Future<List<Map<String, dynamic>>> readProducts() =>
      _read(QuarryCollection.products, SupabaseRowMapper.productFromRow);

  @override
  Future<List<Map<String, dynamic>>> readCustomers() =>
      _read(QuarryCollection.customers, SupabaseRowMapper.customerFromRow);

  @override
  Future<List<Map<String, dynamic>>> readTrucks() =>
      _read(QuarryCollection.trucks, SupabaseRowMapper.truckFromRow);

  // Loads, payments and expenses can grow without bound, so they are never read
  // as a whole table from the server: screens use the paged reads, the
  // summaries and the by-id reads. The methods stay on the interface for
  // LocalDataSource (dev mode).
  static const String _unboundedReadMessage =
      'unbounded read is not allowed against the server';

  @override
  Future<List<Map<String, dynamic>>> readLoads() async =>
      throw UnsupportedError(_unboundedReadMessage);

  @override
  Future<List<Map<String, dynamic>>> readPayments() async =>
      throw UnsupportedError(_unboundedReadMessage);

  @override
  Future<List<Map<String, dynamic>>> readExpenses() async =>
      throw UnsupportedError(_unboundedReadMessage);

  @override
  Future<List<Map<String, dynamic>>> readLabour() async {
    final labourRows = await _client.from('labour').select();
    // Temporary compatibility read. Labour UI uses bounded payroll reads; the
    // CSV export is the only remaining consumer of embedded payment history.
    // Remove this request only when that export is migrated safely.
    final paymentRows = await _client.from('salary_payments').select();

    final cache = _cacheFor(QuarryCollection.labour)..clear();

    final byLabour = <String, List<Map<String, dynamic>>>{};
    for (final raw in paymentRows) {
      final row = Map<String, dynamic>.from(raw as Map);
      byLabour.putIfAbsent(row['labour_id'] as String, () => []).add(row);
    }

    final mapped = <Map<String, dynamic>>[];
    for (final raw in labourRows) {
      final row = Map<String, dynamic>.from(raw as Map);
      cache[row['id'] as String] = row;
      final payments =
          (byLabour[row['id']] ?? const <Map<String, dynamic>>[])
              .map(SupabaseRowMapper.salaryPaymentFromRow)
              .toList()
            ..sort(
              (a, b) => ((b['paidAt'] as String?) ?? '').compareTo(
                (a['paidAt'] as String?) ?? '',
              ),
            );
      mapped.add(SupabaseRowMapper.labourFromRow(row, payments));
    }
    return mapped;
  }

  // ── Writes ──────────────────────────────────────────────────────────────

  Future<void> _writeChanged(
    QuarryCollection collection,
    List<Map<String, dynamic>> rows,
    Map<String, dynamic> Function(Map<String, dynamic>, String) insertRow,
    Map<String, dynamic> Function(Map<String, dynamic>) updateRow,
  ) async {
    final cache = _cacheFor(collection);
    for (final json in rows) {
      final id = json['id'] as String;
      final existing = cache[id];
      if (existing == null) {
        final row = insertRow(json, _quarryId);
        await _client.from(collection.key).insert(row);
        cache[id] = Map<String, dynamic>.from(row);
      } else {
        final row = updateRow(json);
        if (SupabaseRowMapper.rowsEqual(existing, row, row.keys)) continue;
        await _client.from(collection.key).update(row).eq('id', id);
        cache[id] = {...existing, ...row};
      }
    }
  }

  static const String _unboundedMessage =
      'unbounded read/write is not allowed against the server';

  @override
  Future<void> writeProducts(List<Map<String, dynamic>> value) => _writeChanged(
    QuarryCollection.products,
    value,
    SupabaseRowMapper.productInsertRow,
    SupabaseRowMapper.productUpdateRow,
  );

  @override
  Future<void> writeCustomers(List<Map<String, dynamic>> value) =>
      _writeChanged(
        QuarryCollection.customers,
        value,
        SupabaseRowMapper.customerInsertRow,
        SupabaseRowMapper.customerUpdateRow,
      );

  @override
  Future<void> writeTrucks(List<Map<String, dynamic>> value) => _writeChanged(
    QuarryCollection.trucks,
    value,
    SupabaseRowMapper.truckInsertRow,
    SupabaseRowMapper.truckUpdateRow,
  );

  // Loads, payments and expenses are written one row at a time (createLoad,
  // updateLoad, recordPayment, softDelete, insertExpense, updateExpense). A
  // bulk write of a whole table against the server is refused.
  @override
  Future<void> writeLoads(List<Map<String, dynamic>> value) async =>
      throw UnsupportedError(_unboundedMessage);

  @override
  Future<void> writePayments(List<Map<String, dynamic>> value) async =>
      throw UnsupportedError(_unboundedMessage);

  @override
  Future<void> writeExpenses(List<Map<String, dynamic>> value) async =>
      throw UnsupportedError(_unboundedMessage);

  @override
  Future<void> writeLabour(List<Map<String, dynamic>> value) async {
    // Compatibility bulk surface only. New app writes are per worker through
    // save_labour_worker; an empty list remains a harmless legacy purge call.
    for (final worker in value) {
      await saveLabourWorker(worker);
    }
  }

  // ── Scalars ─────────────────────────────────────────────────────────────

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

  // ── Server-authoritative operations ─────────────────────────────────────

  Map<String, dynamic> _asRow(dynamic result) {
    if (result is List) {
      if (result.isEmpty) {
        throw StateError('The server returned no row for that request.');
      }
      return Map<String, dynamic>.from(result.first as Map);
    }
    return Map<String, dynamic>.from(result as Map);
  }

  Map<String, dynamic>? _asNullableRow(dynamic result) {
    if (result == null) return null;
    if (result is List) {
      if (result.isEmpty || result.first == null) return null;
      return Map<String, dynamic>.from(result.first as Map);
    }
    return Map<String, dynamic>.from(result as Map);
  }

  Never _throwRpcError(PostgrestException e) {
    final message = e.message.trim();
    throw StateError(
      message.isNotEmpty
          ? message
          : (knownPostgrestErrorMessages[e.code] ??
                'Request was rejected (${e.code}).'),
    );
  }

  @override
  Future<Map<String, dynamic>> createLoad(Map<String, dynamic> input) async {
    try {
      final result = await _client.rpc(
        'create_load',
        params: SupabaseRowMapper.createLoadRpcArgs(input),
      );
      return SupabaseRowMapper.loadFromRow(_asRow(result));
    } on PostgrestException catch (e) {
      _throwRpcError(e);
    }
  }

  @override
  Future<Map<String, dynamic>> recordPayment(Map<String, dynamic> input) async {
    final loadId = input['loadId'] as String? ?? '';
    if (loadId.isEmpty) throw StateError('Choose an unpaid challan');
    try {
      final result = await _client.rpc(
        'record_payment',
        params: SupabaseRowMapper.recordPaymentRpcArgs(input),
      );
      return SupabaseRowMapper.paymentFromRow(_asRow(result));
    } on PostgrestException catch (e) {
      _throwRpcError(e);
    }
  }

  @override
  Future<Map<String, dynamic>> softDeletePayment(String id) async {
    try {
      // soft_delete_payment re-syncs the linked load's status and paid amount
      // in the same transaction and returns the deleted payment, so the caller
      // learns which load moved even if it never held the payment.
      final result = await _client.rpc(
        'soft_delete_payment',
        params: {'p_id': id},
      );
      return SupabaseRowMapper.paymentFromRow(_asRow(result));
    } on PostgrestException catch (e) {
      _throwRpcError(e);
    }
  }

  @override
  Future<Map<String, dynamic>?> fetchLoad(String id) async {
    final row = await _client.from('loads').select().eq('id', id).maybeSingle();
    if (row == null) return null;
    return SupabaseRowMapper.loadFromRow(Map<String, dynamic>.from(row));
  }

  @override
  Future<Map<String, dynamic>> updateLoad(Map<String, dynamic> row) async {
    final id = row['id'] as String;
    // loadUpdateRow holds only the eight columns an edit may change: no row
    // identity, product, labour, dispatcher or payment columns (all fixed at
    // creation or managed by payment operations). A plain .select() (a list)
    // instead of .maybeSingle(), as for expenses: an update
    // that matches no live row answers with an empty list.
    final updated = await _client
        .from('loads')
        .update(SupabaseRowMapper.loadUpdateRow(row))
        .eq('id', id)
        .select();
    if (updated.isEmpty) {
      throw StateError('This load no longer exists');
    }
    return SupabaseRowMapper.loadFromRow(
      Map<String, dynamic>.from(updated.first),
    );
  }

  @override
  Future<Map<String, dynamic>> recordLabourPayment(
    Map<String, dynamic> input,
  ) async {
    try {
      final result = await _client.rpc(
        'record_labour_payment',
        params: SupabaseRowMapper.recordLabourPaymentRpcArgs(input),
      );
      return SupabaseRowMapper.salaryPaymentFromRow(_asRow(result));
    } on PostgrestException catch (e) {
      _throwRpcError(e);
    }
  }

  @override
  Future<void> deleteLabourPayment(String labourId, String paymentId) async {
    try {
      await _client.rpc(
        'soft_delete_salary_payment',
        params: {'p_id': paymentId},
      );
    } on PostgrestException catch (e) {
      _throwRpcError(e);
    }
  }

  Future<dynamic> _labourRpc(
    String name, [
    Map<String, dynamic> params = const {},
  ]) async {
    try {
      return await _client.rpc(name, params: params);
    } on PostgrestException catch (e) {
      _throwRpcError(e);
    }
  }

  @override
  Future<Map<String, dynamic>> saveLabourWorker(
    Map<String, dynamic> input,
  ) async {
    final id = (input['id'] ?? '').toString();
    final wageRate = input['wageRate'];
    final effective = input['wageEffectiveFrom'];
    final incomingUnreviewed =
        wageRate is! num ||
        !wageRate.isFinite ||
        wageRate <= 0 ||
        effective == null ||
        effective.toString().isEmpty;
    final cached = _cacheFor(QuarryCollection.labour)[id];
    final cachedUnreviewed =
        cached != null &&
        cached['deleted_at'] == null &&
        (cached['wage_effective_from'] == null ||
            cached['wage_rate'] is! num ||
            (cached['wage_rate'] as num) <= 0);

    if (incomingUnreviewed && cachedUnreviewed) {
      final name = (input['name'] ?? '').toString().trim();
      final phone = (input['phone'] ?? '').toString().trim();
      final role = (input['role'] ?? '').toString().trim();
      final otRate = input['otRate'];
      if (name.isEmpty || name.length > 120) {
        throw StateError('Labour name must be 1 to 120 characters');
      }
      if (phone.length > 120) {
        throw StateError('Labour phone must be at most 120 characters');
      }
      if (role.isEmpty || role.length > 120) {
        throw StateError('Labour role must be 1 to 120 characters');
      }
      if (otRate is! num ||
          !otRate.isFinite ||
          otRate < 0 ||
          otRate > 9999999999.99) {
        throw StateError(
          'Labour overtime rate must be non-negative and fit numeric(12,2)',
        );
      }
      final updated = await _client
          .from('labour')
          .update({
            'name': name,
            'phone': phone,
            'role': role,
            'ot_rate': otRate,
          })
          .eq('id', id)
          .select()
          .single();
      final row = Map<String, dynamic>.from(updated);
      _cacheFor(QuarryCollection.labour)[id] = row;
      return SupabaseRowMapper.labourFromRow(row);
    }

    if (incomingUnreviewed) {
      throw StateError(
        cached == null
            ? 'A new worker needs a canonical wage review before saving. '
                  'Legacy salary is not used as a wage rate.'
            : 'This worker needs a canonical wage review before saving. '
                  'Legacy salary is not used as a wage rate.',
      );
    }
    final result = await _labourRpc(
      'save_labour_worker',
      SupabaseRowMapper.saveLabourWorkerRpcArgs(input),
    );
    final row = _asRow(result);
    _cacheFor(QuarryCollection.labour)[row['id'] as String] = row;
    return SupabaseRowMapper.labourFromRow(row);
  }

  @override
  Future<List<Map<String, dynamic>>> readLabourPayrollSummary(
    String asOf,
  ) async {
    final result = await _labourRpc('labour_payroll_summary', {
      'p_as_of': asOf,
    });
    return (result as List)
        .map(
          (row) => SupabaseRowMapper.payrollSummaryFromRow(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> readLabourAttendanceMonth({
    required String labourId,
    required String month,
  }) async {
    final result = await _labourRpc('labour_attendance_month', {
      'p_labour_id': labourId,
      'p_month': month,
    });
    return (result as List)
        .map(
          (row) => SupabaseRowMapper.attendanceDayFromRow(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> readLabourWageLedgerPage({
    required String labourId,
    required String asOf,
    required int offset,
    required int limit,
  }) async {
    final today = QuarryTime.today();
    final todayKey =
        '${today.year.toString().padLeft(4, '0')}-'
        '${today.month.toString().padLeft(2, '0')}-'
        '${today.day.toString().padLeft(2, '0')}';
    if (asOf.compareTo(todayKey) > 0) {
      throw StateError('Payroll as-of date cannot be in the future');
    }
    if (limit < 1 || limit > 199 || offset < 0) {
      throw StateError('Invalid ledger page');
    }
    final result = await _labourRpc('labour_wage_ledger', {
      'p_labour_id': labourId,
      'p_as_of': asOf,
      'p_limit': limit + 1,
      'p_offset': offset,
    });
    return (result as List)
        .map(
          (row) => SupabaseRowMapper.wageLedgerEntryFromRow(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList();
  }

  @override
  Future<Map<String, dynamic>> countLabourHistory(String labourId) async {
    final result = await _labourRpc('labour_history_counts', {
      'p_labour_id': labourId,
    });
    return SupabaseRowMapper.labourHistoryCountsFromRow(_asRow(result));
  }

  @override
  Future<Map<String, dynamic>?> setLabourAttendance({
    required String labourId,
    required String date,
    required String? status,
  }) async {
    final result = await _labourRpc('set_labour_attendance', {
      'p_labour_id': labourId,
      'p_date': date,
      'p_status': status,
    });
    final row = _asNullableRow(result);
    return row == null ? null : SupabaseRowMapper.attendanceEntryFromRow(row);
  }

  @override
  Future<Map<String, dynamic>> logLabourOvertime(
    Map<String, dynamic> input,
  ) async {
    final result = await _labourRpc(
      'log_labour_overtime',
      SupabaseRowMapper.logLabourOvertimeRpcArgs(input),
    );
    return SupabaseRowMapper.overtimeEntryFromRow(_asRow(result));
  }

  @override
  Future<Map<String, dynamic>> deleteLabourOvertime(String id) async {
    final result = await _labourRpc('soft_delete_labour_overtime', {
      'p_id': id,
    });
    return SupabaseRowMapper.overtimeEntryFromRow(_asRow(result));
  }

  @override
  Future<Map<String, dynamic>> restoreLabourOvertime(String id) async {
    final result = await _labourRpc('restore_labour_overtime', {'p_id': id});
    return SupabaseRowMapper.overtimeEntryFromRow(_asRow(result));
  }

  @override
  Future<Map<String, dynamic>> recordLabourAdvance(
    Map<String, dynamic> input,
  ) async {
    final result = await _labourRpc(
      'record_labour_advance',
      SupabaseRowMapper.recordLabourAdvanceRpcArgs(input),
    );
    return SupabaseRowMapper.labourAdvanceFromRow(_asRow(result));
  }

  @override
  Future<Map<String, dynamic>> deleteLabourAdvance(String id) async {
    final result = await _labourRpc('soft_delete_labour_advance', {'p_id': id});
    return SupabaseRowMapper.labourAdvanceFromRow(_asRow(result));
  }

  @override
  Future<Map<String, dynamic>> restoreLabourAdvance(String id) async {
    final result = await _labourRpc('restore_labour_advance', {'p_id': id});
    return SupabaseRowMapper.labourAdvanceFromRow(_asRow(result));
  }

  @override
  Future<Map<String, dynamic>> payLabourWages(
    Map<String, dynamic> input,
  ) async {
    final result = await _labourRpc(
      'pay_labour_wages',
      SupabaseRowMapper.payLabourWagesRpcArgs(input),
    );
    return SupabaseRowMapper.salaryPaymentFromRow(_asRow(result));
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
    try {
      final rows = await _client
          .from('salary_payments')
          .select()
          .eq('labour_id', labourId)
          .isFilter('deleted_at', null)
          .order('paid_at', ascending: false)
          .order('id', ascending: false)
          .range(offset, offset + limit);
      return (rows as List)
          .map(
            (row) => SupabaseRowMapper.salaryPaymentFromRow(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .toList();
    } on PostgrestException catch (e) {
      _throwRpcError(e);
    }
  }

  // ── Recently deleted, restore, audit log ───────────────────────────────

  @override
  Future<List<Map<String, dynamic>>> recentlyDeleted() async {
    try {
      final result = await _client.rpc('recently_deleted');
      return (result as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
    } on PostgrestException catch (e) {
      _throwRpcError(e);
    }
  }

  @override
  Future<void> restore(String entity, String id) async {
    try {
      await _client.rpc('restore_$entity', params: {'p_id': id});
    } on PostgrestException catch (e) {
      _throwRpcError(e);
    }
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
  }) async {
    var query = _client.from('audit_log').select();
    if (tableNames != null) query = query.inFilter('table_name', tableNames);
    if (actorId != null) query = query.eq('actor_id', actorId);
    if (action != null) query = query.eq('action', action);
    if (from != null) {
      query = query.gte('created_at', from.toUtc().toIso8601String());
    }
    if (to != null) {
      query = query.lt('created_at', to.toUtc().toIso8601String());
    }
    final rows = await query
        .order('created_at', ascending: false)
        .range(offset, offset + limit - 1);
    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  @override
  Future<void> softDelete(QuarryCollection collection, String id) async {
    final rpc = _softDeleteRpc[collection];
    if (rpc == null) {
      throw StateError('No soft-delete RPC is mapped for ${collection.key}.');
    }
    try {
      await _client.rpc(rpc, params: {'p_id': id});
    } on PostgrestException catch (e) {
      _throwRpcError(e);
    }
    // Master-data tables keep a snapshot for their bulk writes; loads,
    // payments and expenses keep none.
    _snapshots[collection]?.remove(id);
  }

  // ── Aggregate reads ─────────────────────────────────────────────────────

  @override
  Future<Map<String, dynamic>?> readDailySummary(String isoDay) async {
    final rows = await _client
        .from('v_daily_summary')
        .select()
        .eq('day', isoDay);
    if (rows.isEmpty) return null;
    return Map<String, dynamic>.from(rows.first as Map);
  }

  @override
  Future<List<Map<String, dynamic>>> readProductBreakdown(String isoDay) async {
    final rows = await _client
        .from('v_product_daily_breakdown')
        .select()
        .eq('day', isoDay);
    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> readSalesTrend(int days) async {
    final result = await _client.rpc('sales_trend', params: {'p_days': days});
    return (result as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> readDashboardTotals() async {
    final result = await _client.rpc('quarry_dashboard');
    if (result is List) {
      if (result.isEmpty) {
        return {
          'total_outstanding': 0,
          'total_expenses': 0,
          'total_labour_pay': 0,
          'total_loads': 0,
          'total_sales': 0,
          'overdue_customers': 0,
        };
      }
      return Map<String, dynamic>.from(result.first as Map);
    }
    return Map<String, dynamic>.from(result as Map);
  }

  @override
  Future<List<Map<String, dynamic>>> readCustomerBalances() async {
    final rows = await _client.from('v_customer_balances').select();
    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  @override
  Future<DailyReport> readDailyReportRange(ReportRange range) async {
    try {
      final result = await _client.rpc(
        'daily_report_range',
        params: range.toRpcArgs(),
      );
      final rows = (result as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      return DailyReport.fromRows(rows);
    } on PostgrestException catch (e) {
      // A bad range comes back as 22023; _throwRpcError surfaces the server's
      // own message ('A report can cover at most 31 days', etc.).
      _throwRpcError(e);
    }
  }

  @override
  Future<ProductReport> readProductReportRange(ReportRange range) async {
    try {
      final result = await _client.rpc(
        'product_report_range',
        params: range.toRpcArgs(),
      );
      final rows = (result as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      return ProductReport.fromRows(rows);
    } on PostgrestException catch (e) {
      _throwRpcError(e);
    }
  }

  // ── Paged reads ─────────────────────────────────────────────────────────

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
    // Fetch limit+1 so the caller can detect end-of-list.
    var builder = _client.from('loads').select();

    if (customerId != null) {
      builder = builder.eq('customer_id', customerId);
    }
    if (productId != null) {
      builder = builder.eq('product_id', productId);
    }
    if (truckId != null) {
      builder = builder.eq('truck_id', truckId);
    }
    if (paymentStatus != null) {
      builder = builder.eq('payment_status', paymentStatus);
    }
    // Day range -> half-open instant window, via the one shared conversion.
    final from = SupabaseRowMapper.dayStartUtcIso(dateFrom);
    final toExclusive = SupabaseRowMapper.dayEndExclusiveUtcIso(dateTo);
    if (from != null) {
      builder = builder.gte('loaded_at', from);
    }
    if (toExclusive != null) {
      builder = builder.lt('loaded_at', toExclusive);
    }
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final pattern = _likePattern(searchQuery);
      builder = builder.or(
        'challan_number.ilike.$pattern,driver_name.ilike.$pattern',
      );
    }

    final rows = await builder
        .order('loaded_at', ascending: false)
        .order('id', ascending: false)
        .range(offset, offset + limit);

    return (rows as List)
        .map(
          (row) => SupabaseRowMapper.loadFromRow(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList();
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
    final query = searchQuery?.trim();
    final result = await _client.rpc(
      'loads_summary',
      params: {
        'p_customer_id': customerId,
        'p_product_id': productId,
        'p_truck_id': truckId,
        'p_payment_status': paymentStatus,
        'p_from': SupabaseRowMapper.dayStartUtcIso(dateFrom),
        'p_to': SupabaseRowMapper.dayEndExclusiveUtcIso(dateTo),
        'p_search': (query == null || query.isEmpty) ? null : query,
      },
    );
    final row = result is List
        ? (result.isEmpty ? null : result.first)
        : result;
    if (row == null) {
      return {'total_amount': 0, 'total_quantity': 0, 'total_count': 0};
    }
    return Map<String, dynamic>.from(row as Map);
  }

  @override
  Future<List<Map<String, dynamic>>> readUnpaidLoadsPage({
    required String customerId,
    required int offset,
    required int limit,
  }) async {
    final rows = await _client
        .from('loads')
        .select()
        .eq('customer_id', customerId)
        .inFilter('payment_status', const ['credit', 'partial'])
        .isFilter('deleted_at', null)
        .order('loaded_at', ascending: false)
        .order('id', ascending: false)
        .range(offset, offset + limit);
    return (rows as List)
        .map(
          (row) => SupabaseRowMapper.loadFromRow(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> readLoadPaymentsPage({
    required String loadId,
    required int offset,
    required int limit,
  }) async {
    final rows = await _client
        .from('payments')
        .select()
        .eq('load_id', loadId)
        .isFilter('deleted_at', null)
        .order('paid_at', ascending: false)
        .order('id', ascending: false)
        .range(offset, offset + limit);
    return (rows as List)
        .map(
          (row) => SupabaseRowMapper.paymentFromRow(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList();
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
    // The linked load's challan number comes embedded through payments_load_fk
    // (one join per row of a bounded page), so the list can show it without a
    // request per payment. RLS hides a deleted load, which leaves it null.
    var builder = _client
        .from('payments')
        .select('*, load:loads!payments_load_fk(challan_number)')
        .isFilter('deleted_at', null);

    if (customerId != null) {
      builder = builder.eq('customer_id', customerId);
    }
    if (method != null) {
      builder = builder.eq('method', method);
    }
    final from = SupabaseRowMapper.dayStartUtcIso(dateFrom);
    final toExclusive = SupabaseRowMapper.dayEndExclusiveUtcIso(dateTo);
    if (from != null) {
      builder = builder.gte('paid_at', from);
    }
    if (toExclusive != null) {
      builder = builder.lt('paid_at', toExclusive);
    }
    final search = _paymentsSearchFilter(searchQuery, searchCustomerIds);
    if (search != null) {
      builder = builder.or(search);
    }

    final rows = await builder
        .order('paid_at', ascending: false)
        .order('id', ascending: false)
        .range(offset, offset + limit); // limit+1 rows (0-indexed, inclusive)

    return (rows as List)
        .map(
          (row) => SupabaseRowMapper.paymentFromRow(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList();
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
    final ids = _searchCustomerIds(searchQuery, searchCustomerIds);
    final query = searchQuery?.trim();
    final result = await _client.rpc(
      'payments_summary',
      params: {
        'p_customer_id': customerId,
        'p_method': method,
        'p_from': SupabaseRowMapper.dayStartUtcIso(dateFrom),
        'p_to': SupabaseRowMapper.dayEndExclusiveUtcIso(dateTo),
        'p_search': (query == null || query.isEmpty) ? null : query,
        'p_search_customer_ids': ids,
      },
    );

    final row = result is List
        ? (result.isEmpty ? null : result.first)
        : result;
    if (row == null) return {'total_amount': 0, 'total_count': 0};
    return Map<String, dynamic>.from(row as Map);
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
    var builder = _client.from('expenses').select();

    if (category != null) {
      builder = builder.eq('category', category);
    }
    if (truckId != null) {
      builder = builder.eq('truck_id', truckId);
    }
    final from = SupabaseRowMapper.dayStartUtcIso(dateFrom);
    final toExclusive = SupabaseRowMapper.dayEndExclusiveUtcIso(dateTo);
    if (from != null) {
      builder = builder.gte('spent_at', from);
    }
    if (toExclusive != null) {
      builder = builder.lt('spent_at', toExclusive);
    }
    final search = _expensesSearchFilter(searchQuery);
    if (search != null) {
      builder = builder.or(search);
    }

    final rows = await builder
        .order('spent_at', ascending: false)
        .order('id', ascending: false)
        .range(offset, offset + limit); // limit+1 rows (0-indexed, inclusive)

    return (rows as List)
        .map(
          (row) => SupabaseRowMapper.expenseFromRow(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList();
  }

  @override
  Future<Map<String, dynamic>> readExpensesSummary({
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) async {
    final query = searchQuery?.trim();
    final result = await _client.rpc(
      'expenses_summary',
      params: {
        'p_category': category,
        'p_from': SupabaseRowMapper.dayStartUtcIso(dateFrom),
        'p_to': SupabaseRowMapper.dayEndExclusiveUtcIso(dateTo),
        'p_search': (query == null || query.isEmpty) ? null : query,
      },
    );

    final row = result is List
        ? (result.isEmpty ? null : result.first)
        : result;
    if (row == null) return {'total_amount': 0, 'total_count': 0};
    return Map<String, dynamic>.from(row as Map);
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
    final result = await _client.rpc(
      'customer_ledger',
      params: {
        'p_customer_id': customerId,
        'p_type': type,
        'p_from': SupabaseRowMapper.dayStartUtcIso(dateFrom),
        'p_to': SupabaseRowMapper.dayEndExclusiveUtcIso(dateTo),
        'p_limit': limit + 1,
        'p_offset': offset,
      },
    );
    return (result as List)
        .map(
          (row) => SupabaseRowMapper.ledgerEntryFromRow(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList();
  }

  @override
  Future<Map<String, dynamic>?> readCustomerBalance(String customerId) async {
    final rows = await _client
        .from('v_customer_balances')
        .select()
        .eq('customer_id', customerId);
    final list = rows as List;
    if (list.isEmpty) return null;
    return Map<String, dynamic>.from(list.first as Map);
  }

  @override
  Future<List<TruckStats>> readTruckStats() async {
    final rows = await _client
        .from('v_truck_stats')
        .select('truck_id,load_count,total_sales');
    return (rows as List)
        .map(
          (row) => TruckStats.fromJson(
            SupabaseRowMapper.truckStatsFromRow(
              Map<String, dynamic>.from(row as Map),
            ),
          ),
        )
        .toList();
  }

  @override
  Future<List<TruckPeriodStats>> readTruckStatsRange(ReportRange range) async {
    try {
      final result = await _client.rpc(
        'truck_stats_range',
        params: range.toRpcArgs(),
      );
      return (result as List)
          .map(
            (row) =>
                TruckPeriodStats.fromRow(Map<String, dynamic>.from(row as Map)),
          )
          .toList();
    } on PostgrestException catch (e) {
      // A bad range comes back as 22023 with the server's own message.
      _throwRpcError(e);
    }
  }

  @override
  Future<Map<String, dynamic>?> readExpense(String id) async {
    final row = await _client
        .from('expenses')
        .select()
        .eq('id', id)
        .maybeSingle();
    if (row == null) return null;
    return SupabaseRowMapper.expenseFromRow(Map<String, dynamic>.from(row));
  }

  @override
  Future<Map<String, dynamic>> insertExpense(Map<String, dynamic> row) async {
    final inserted = await _client
        .from('expenses')
        .insert(SupabaseRowMapper.expenseInsertRow(row, _quarryId))
        .select()
        .single();
    return SupabaseRowMapper.expenseFromRow(
      Map<String, dynamic>.from(inserted),
    );
  }

  @override
  Future<Map<String, dynamic>> updateExpense(Map<String, dynamic> row) async {
    final id = row['id'] as String;
    // expenseUpdateRow carries neither id, quarry_id nor created_at; the id
    // is used only in the filter.
    // Plain .select() (a list) instead of .maybeSingle(): on an update,
    // maybeSingle asks PostgREST for a single object, and a newer server
    // answers "no rows" with a 406 whose wording the client does not treat
    // as null. An empty list is the same signal without that dependency.
    final updated = await _client
        .from('expenses')
        .update(SupabaseRowMapper.expenseUpdateRow(row))
        .eq('id', id)
        .select();
    if (updated.isEmpty) {
      throw StateError('This expense no longer exists');
    }
    return SupabaseRowMapper.expenseFromRow(
      Map<String, dynamic>.from(updated.first),
    );
  }

  // ── Expense bill photos (bucket bill-images, migration 0056) ────────────

  static const String _billBucket = 'bill-images';

  /// How long a signed photo URL stays valid.
  static const int _billUrlSeconds = 3600;

  @override
  Future<String?> uploadBillImage({
    required String expenseId,
    required String devicePath,
  }) async {
    final file = File(
      devicePath.startsWith('file:')
          ? Uri.parse(devicePath).toFilePath()
          : devicePath,
    );
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    final ext = BillImagePaths.extensionOf(devicePath);
    // A fresh name per upload: nothing is ever overwritten in place, and the
    // storage policies need no UPDATE rule.
    final path = '$_quarryId/$expenseId/${const Uuid().v4()}.$ext';
    try {
      await _client.storage
          .from(_billBucket)
          .uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(
              contentType: BillImagePaths.contentTypeOf(ext),
              upsert: false,
            ),
          );
    } on StorageException catch (e) {
      throw StateError(
        e.statusCode == '413'
            ? 'That photo is too large to upload.'
            : 'Could not upload the bill photo. Check your connection and try again.',
      );
    }
    return path;
  }

  @override
  Future<String> billImageUrl(String storedPath) => _client.storage
      .from(_billBucket)
      .createSignedUrl(storedPath, _billUrlSeconds);

  @override
  Future<void> removeBillImage(String storedPath) async {
    await _client.storage.from(_billBucket).remove([storedPath]);
  }

  @override
  Future<CustomerHistoryCounts> countCustomerHistory(String customerId) async {
    final results = await Future.wait([
      _client
          .from('loads')
          .count(CountOption.exact)
          .eq('customer_id', customerId),
      _client
          .from('payments')
          .count(CountOption.exact)
          .eq('customer_id', customerId),
    ]);
    return CustomerHistoryCounts(loads: results[0], payments: results[1]);
  }

  /// Date column each exportable collection is ordered and cursored by.
  static const Map<QuarryCollection, String> _exportDateColumn = {
    QuarryCollection.loads: 'loaded_at',
    QuarryCollection.payments: 'paid_at',
    QuarryCollection.expenses: 'spent_at',
  };

  static const Map<
    QuarryCollection,
    Map<String, dynamic> Function(Map<String, dynamic>)
  >
  _exportRowMapper = {
    QuarryCollection.loads: SupabaseRowMapper.loadFromRow,
    QuarryCollection.payments: SupabaseRowMapper.paymentFromRow,
    QuarryCollection.expenses: SupabaseRowMapper.expenseFromRow,
  };

  @override
  Future<ExportChunk> readExportChunk(
    QuarryCollection collection, {
    ExportCursor? cursor,
    required int limit,
  }) async {
    final dateColumn = _exportDateColumn[collection];
    final mapRow = _exportRowMapper[collection];
    if (dateColumn == null || mapRow == null) {
      throw ArgumentError.value(
        collection,
        'collection',
        'only loads, payments and expenses can be exported in chunks',
      );
    }
    if (limit < 1) {
      throw ArgumentError.value(limit, 'limit', 'must be at least 1');
    }

    var builder = _client.from(collection.key).select();
    if (cursor != null) {
      builder = builder.or(exportKeysetFilter(dateColumn, cursor));
    }
    // limit + 1 rows: the extra one only says whether another chunk exists.
    final rows =
        (await builder
                .order(dateColumn, ascending: false)
                .order('id', ascending: false)
                .limit(limit + 1))
            as List;

    final raw = rows
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    final hasMore = raw.length > limit;
    final kept = hasMore ? raw.sublist(0, limit) : raw;

    return ExportChunk(
      rows: kept.map(mapRow).toList(),
      // Raw strings preserve exact Postgres timestamp precision for the cursor.
      next: hasMore
          ? ExportCursor(
              at: kept.last[dateColumn] as String,
              id: kept.last['id'] as String,
            )
          : null,
    );
  }

  @visibleForTesting
  static String exportKeysetFilter(String dateColumn, ExportCursor cursor) {
    final at = _quoteFilterValue(cursor.at);
    final id = _quoteFilterValue(cursor.id);
    return '$dateColumn.lt.$at,and($dateColumn.eq.$at,id.lt.$id)';
  }

  static String _quoteFilterValue(String value) {
    final escaped = value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    return '"$escaped"';
  }

  @override
  Future<int> countCollection(QuarryCollection collection) {
    if (!_exportDateColumn.containsKey(collection)) {
      throw ArgumentError.value(
        collection,
        'collection',
        'only loads, payments and expenses can be counted for an export',
      );
    }
    return _client.from(collection.key).count(CountOption.exact);
  }

  static String? _expensesSearchFilter(String? searchQuery) {
    final query = searchQuery?.trim() ?? '';
    if (query.isEmpty) return null;
    final pattern = _likePattern(query);
    return 'title.ilike.$pattern,notes.ilike.$pattern';
  }

  static String _likePattern(String query) {
    final escaped = query.trim().replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    return '"%$escaped%"';
  }

  static List<String>? _searchCustomerIds(
    String? searchQuery,
    List<String>? searchCustomerIds,
  ) {
    final query = searchQuery?.trim() ?? '';
    if (query.isEmpty) return null;
    if (searchCustomerIds == null || searchCustomerIds.isEmpty) return null;
    return searchCustomerIds;
  }

  static String? _paymentsSearchFilter(
    String? searchQuery,
    List<String>? searchCustomerIds,
  ) {
    final query = searchQuery?.trim() ?? '';
    if (query.isEmpty) return null;
    final clauses = <String>['notes.ilike.${_likePattern(query)}'];
    final ids = _searchCustomerIds(searchQuery, searchCustomerIds);
    if (ids != null) {
      clauses.add('customer_id.in.(${ids.join(',')})');
    }
    return clauses.join(',');
  }
}
