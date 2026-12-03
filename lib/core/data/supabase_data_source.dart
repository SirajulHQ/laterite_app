import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/trucks/model/truck_stats.dart';
import '../utils/error_helper.dart';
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

  @override
  Future<List<Map<String, dynamic>>> readLoads() =>
      _read(QuarryCollection.loads, SupabaseRowMapper.loadFromRow);

  @override
  Future<List<Map<String, dynamic>>> readPayments() =>
      _read(QuarryCollection.payments, SupabaseRowMapper.paymentFromRow);

  @override
  Future<List<Map<String, dynamic>>> readExpenses() =>
      _read(QuarryCollection.expenses, SupabaseRowMapper.expenseFromRow);

  @override
  Future<List<Map<String, dynamic>>> readLabour() async {
    final labourRows = await _client.from('labour').select();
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

  Future<void> _updateOnlyChanged(
    QuarryCollection collection,
    List<Map<String, dynamic>> rows,
    Map<String, dynamic> Function(Map<String, dynamic>) updateRow,
  ) async {
    final cache = _cacheFor(collection);
    for (final json in rows) {
      final id = json['id'] as String;
      final existing = cache[id];
      if (existing == null) {
        throw StateError(
          'Cannot update ${collection.key} row $id: this session never read '
          'or created it. New ${collection.key} rows must be created through '
          'their dedicated RPC, not a bulk write.',
        );
      }
      final row = updateRow(json);
      if (SupabaseRowMapper.rowsEqual(existing, row, row.keys)) continue;
      await _client.from(collection.key).update(row).eq('id', id);
      cache[id] = {...existing, ...row};
    }
  }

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

  @override
  Future<void> writeLoads(List<Map<String, dynamic>> value) =>
      _updateOnlyChanged(
        QuarryCollection.loads,
        value,
        SupabaseRowMapper.loadUpdateRow,
      );

  @override
  Future<void> writePayments(List<Map<String, dynamic>> value) =>
      _updateOnlyChanged(
        QuarryCollection.payments,
        value,
        SupabaseRowMapper.paymentUpdateRow,
      );

  @override
  Future<void> writeExpenses(List<Map<String, dynamic>> value) => _writeChanged(
    QuarryCollection.expenses,
    value,
    SupabaseRowMapper.expenseInsertRow,
    SupabaseRowMapper.expenseUpdateRow,
  );

  @override
  Future<void> writeLabour(List<Map<String, dynamic>> value) => _writeChanged(
    QuarryCollection.labour,
    value,
    SupabaseRowMapper.labourInsertRow,
    SupabaseRowMapper.labourUpdateRow,
  );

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
      final row = _asRow(result);
      _cacheFor(QuarryCollection.loads)[row['id'] as String] = row;
      return SupabaseRowMapper.loadFromRow(row);
    } on PostgrestException catch (e) {
      _throwRpcError(e);
    }
  }

  @override
  Future<Map<String, dynamic>> recordPayment(Map<String, dynamic> input) async {
    try {
      final result = await _client.rpc(
        'record_payment',
        params: SupabaseRowMapper.recordPaymentRpcArgs(input),
      );
      final row = _asRow(result);
      _cacheFor(QuarryCollection.payments)[row['id'] as String] = row;
      return SupabaseRowMapper.paymentFromRow(row);
    } on PostgrestException catch (e) {
      _throwRpcError(e);
    }
  }

  @override
  Future<Map<String, dynamic>?> fetchLoad(String id) async {
    final row = await _client.from('loads').select().eq('id', id).maybeSingle();
    if (row == null) return null;
    final mapped = Map<String, dynamic>.from(row);
    _cacheFor(QuarryCollection.loads)[id] = mapped;
    return SupabaseRowMapper.loadFromRow(mapped);
  }

  @override
  Future<Map<String, dynamic>> updateLoad(Map<String, dynamic> row) async {
    final id = row['id'] as String;
    // loadUpdateRow holds exactly the columns the 0006 grant lets an edit
    // change: no id, quarry_id, created_at or challan_number. A plain
    // .select() (a list) instead of .maybeSingle(), as for expenses: an update
    // that matches no live row answers with an empty list.
    final updated = await _client
        .from('loads')
        .update(SupabaseRowMapper.loadUpdateRow(row))
        .eq('id', id)
        .select();
    if (updated.isEmpty) {
      throw StateError('This load no longer exists');
    }
    final stored = Map<String, dynamic>.from(updated.first);
    // Keep the session snapshot honest for the bulk writeLoads (until 7.7c).
    _cacheFor(QuarryCollection.loads)[id] = stored;
    return SupabaseRowMapper.loadFromRow(stored);
  }

  @override
  Future<List<Map<String, dynamic>>> readPaymentsForLoad(String loadId) async {
    final rows = await _client
        .from('payments')
        .select()
        .eq('load_id', loadId)
        .order('paid_at')
        .order('id');
    return [
      for (final row in rows)
        SupabaseRowMapper.paymentFromRow(Map<String, dynamic>.from(row)),
    ];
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
    String? tableName,
    String? actorId,
  }) async {
    var query = _client.from('audit_log').select();
    if (tableName != null) query = query.eq('table_name', tableName);
    if (actorId != null) query = query.eq('actor_id', actorId);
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
    _cacheFor(collection).remove(id);
    if (collection == QuarryCollection.loads) {
      _cacheFor(
        QuarryCollection.payments,
      ).removeWhere((_, row) => row['load_id'] == id);
    }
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
    var builder = _client.from('payments').select();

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
  }) async {
    var builder = _client.from('expenses').select();

    if (category != null) {
      builder = builder.eq('category', category);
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
