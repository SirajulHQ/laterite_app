import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/trucks/model/truck_stats.dart';
import '../utils/error_helper.dart';
import 'quarry_data_source.dart';
import 'supabase_mapper.dart';

/// [QuarryDataSource] backed by the Supabase project built in phase 1
/// (docs/backend.md). Reads go straight to the tables — RLS already excludes
/// soft-deleted rows, so nothing here adds a `deleted_at` filter. Writes never
/// upsert a whole collection: each call diffs the incoming rows against what
/// this source last saw and sends only the ones that actually changed, as a
/// real per-row `insert` or `update` (never a blanket `upsert` — see
/// [_writeChanged] for why that specifically would break on the second edit
/// of anything). Deletes and the three server-authoritative creates go
/// through dedicated RPCs; see [QuarryDataSource]'s doc comments for why.
class SupabaseDataSource implements QuarryDataSource {
  SupabaseDataSource(this._client, this._quarryId);

  final SupabaseClient _client;

  /// The signed-in superuser/user's own quarry. Needed only for the INSERT
  /// side of a new row — the RPCs never take a quarry id from the client at
  /// all, deriving it from the caller's profile instead (docs/backend.md §6).
  final String _quarryId;

  /// What this source last saw persisted for each collection, keyed by row
  /// id, in Postgres's own snake_case shape. Seeded by every read and kept
  /// current by every write and by every RPC that creates or removes a row.
  /// Used only to decide "insert or update" and "did this row actually
  /// change" — never to infer that a row was deleted (see
  /// [QuarryDataSource.softDelete]).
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

  /// Two plain reads rather than a nested PostgREST embed. `salary_payments`
  /// relates to `labour` through a *composite* foreign key
  /// (`quarry_id, labour_id`), and resource embedding across a composite FK
  /// is not something to rely on sight-unseen against a live project — a
  /// `labour_id` group-by in Dart is a few lines and has no such risk.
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
            // `paidAt` is non-null by schema, but this compares the mapped
            // string directly rather than going through a model's fromJson
            // (which always falls back to `?? DateTime.now()`) — so it is
            // made null-safe here too, rather than trust that invariant two
            // layers away from where it is enforced.
            ..sort(
              (a, b) => ((b['paidAt'] as String?) ?? '').compareTo(
                (a['paidAt'] as String?) ?? '',
              ),
            );
      mapped.add(SupabaseRowMapper.labourFromRow(row, payments));
    }
    return mapped;
  }

  // ── Writes: per changed row, never a whole-collection upsert ────────────
  //
  // Postgrest's `.upsert()` compiles to a single `INSERT ... ON CONFLICT DO
  // UPDATE SET <every column in the payload>` — on the UPDATE branch that SET
  // list runs against the UPDATE column grant, not the INSERT one. Including
  // `quarry_id` so a *new* row can be inserted would make that same payload
  // fail with "permission denied for column quarry_id" the moment the same
  // call hits an *existing* row instead, since quarry_id is deliberately not
  // in the UPDATE grant (docs/backend.md §5). So new and existing rows use
  // genuinely different statements — `insert` with `quarry_id`, `update`
  // without it — decided by whether this source has seen the id before.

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

  /// Same diff-and-send-only-what-changed behaviour, but for `loads` and
  /// `payments`, which never go through a generic insert — a brand-new row in
  /// either table only ever comes from [createLoad] / [recordPayment]. If an
  /// id turns up here that this source has never read or created, something
  /// upstream is wrong (most likely a bug that tried to create a load without
  /// going through the RPC), and that must fail loudly rather than silently
  /// do nothing — see [QuarryDataSource.softDelete]'s doc comment for the
  /// same principle applied to deletes.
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

  /// Excludes `payments` from what actually gets sent — see
  /// `SupabaseRowMapper.labourUpdateRow`'s doc comment. A labour edit that
  /// only touched the in-memory `payments` list (the expense-mirror
  /// bookkeeping in `QuarryRepository`) compares equal on every real column
  /// and sends nothing at all, which is what "do not write salary_payments
  /// from the client" means in practice here.
  @override
  Future<void> writeLabour(List<Map<String, dynamic>> value) => _writeChanged(
    QuarryCollection.labour,
    value,
    SupabaseRowMapper.labourInsertRow,
    SupabaseRowMapper.labourUpdateRow,
  );

  // ── Scalars: the server owns seeding and challan numbering now ──────────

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

  /// A function returning a single composite row (none of
  /// `create_load`/`record_payment`/`record_labour_payment` are `setof`) is
  /// expected back as one JSON object, not a one-element array — but this
  /// copes with either shape rather than assume it.
  Map<String, dynamic> _asRow(dynamic result) {
    if (result is List) {
      if (result.isEmpty) {
        throw StateError('The server returned no row for that request.');
      }
      return Map<String, dynamic>.from(result.first as Map);
    }
    return Map<String, dynamic>.from(result as Map);
  }

  /// The RPC's own `raise exception '<message>'` lands in `.message` — that
  /// is the human-readable string phase 1 wrote on purpose (e.g. "Product is
  /// not available in this quarry", "This salary payment comes from a salary
  /// expense. Delete the expense instead."). Surfaced as-is rather than a raw
  /// `PostgrestException` dump, so it reaches the UI as something a quarry
  /// owner can act on. Falls back to [knownPostgrestErrorMessages] — shared
  /// with `friendlyErrorMessage` — for the rare case where `.message` itself
  /// is empty.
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

  // ── Phase 3B: recently deleted, restore, audit log ──────────────────────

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
      // Exhaustive by construction (every QuarryCollection is a key above);
      // this only fires if the enum grows without updating the map, which is
      // exactly the "fail loudly, never pretend to succeed" case this method
      // exists to guarantee.
      throw StateError('No soft-delete RPC is mapped for ${collection.key}.');
    }
    try {
      await _client.rpc(rpc, params: {'p_id': id});
    } on PostgrestException catch (e) {
      _throwRpcError(e);
    }
    _cacheFor(collection).remove(id);
    // `soft_delete_load` cascades to its payments server-side. Drop them from
    // the payments cache too, so an attempt to edit one of those afterwards
    // is correctly treated as "this id is unknown" (see _updateOnlyChanged)
    // rather than compared against a snapshot of a row that is now deleted
    // and would silently match zero rows on UPDATE.
    if (collection == QuarryCollection.loads) {
      _cacheFor(
        QuarryCollection.payments,
      ).removeWhere((_, row) => row['load_id'] == id);
    }
  }

  // ── Phase 5F: server-side aggregate reads ────────────────────────────────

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
      // The row is passed through whole, so `overdue_customers` (the last
      // column, added by migration 0026) reaches the caller with the five
      // original keys untouched.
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

  // ── Phase 5F: server-side paged reads ────────────────────────────────────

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
      // Match against challan_number OR driver_name (case-insensitive).
      // Customer/product/truck names are resolved to IDs by the caller.
      builder = builder.or(
        'challan_number.ilike.$pattern,driver_name.ilike.$pattern',
      );
    }

    final rows = await builder
        .order('loaded_at', ascending: false)
        .order('id', ascending: false)
        .range(offset, offset + limit); // limit+1 rows (0-indexed, inclusive)

    // Mapping goes through the shared mapper, same as every other read, so
    // `loaded_at` gets the same timestamptz -> local-time conversion the rest
    // of the app relies on.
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
    // The window instants come from the same two helpers the page query uses,
    // so the RPC cannot land on a different boundary than the list.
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
    // The window instants come from the same two helpers the page query uses,
    // so the RPC cannot land on a different boundary than the list.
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
    // One call, merged and ordered on the server. limit+1 rows so the caller
    // can detect end-of-list; the window instants come from the same two
    // helpers every other paged list uses.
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

  // ── Batch F step 7: reads that replace the full in-memory lists ──────────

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
    // RLS already hides soft-deleted and other quarries' rows, so "no row" is
    // the whole answer for all three; maybeSingle turns it into null. Reads
    // only: unlike [fetchLoad] this does not touch the write snapshot, which
    // is seeded by the list reads and by writes.
    final row = await _client
        .from('expenses')
        .select()
        .eq('id', id)
        .maybeSingle();
    if (row == null) return null;
    return SupabaseRowMapper.expenseFromRow(Map<String, dynamic>.from(row));
  }

  @override
  Future<CustomerHistoryCounts> countCustomerHistory(String customerId) async {
    // HEAD requests with `Prefer: count=exact`: the server answers with the
    // count in a header and sends no rows. Live rows only, by RLS, like every
    // other read here. Two requests in parallel; either failing throws.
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
      // The cursor comes from the RAW strings of the last kept row, before
      // the mapper converts the timestamp to a local-time string.
      next: hasMore
          ? ExportCursor(
              at: kept.last[dateColumn] as String,
              id: kept.last['id'] as String,
            )
          : null,
    );
  }

  /// The PostgREST `or=(...)` body that selects every row strictly after
  /// [cursor] in `date desc, id desc` order. With `at` and `id` standing for
  /// the cursor's two values it reads
  /// `date.lt."at",and(date.eq."at",id.lt."id")`.
  ///
  /// Both values are double-quoted because a timestamp holds `:` and `.`,
  /// which are reserved inside a logical filter. The query builder turns the
  /// whole string into one URL query parameter, so the `+` of a `+00:00`
  /// offset leaves as `%2B`; a bare `+` in a URL query reads as a space on the
  /// server, which would silently shift the cursor.
  @visibleForTesting
  static String exportKeysetFilter(String dateColumn, ExportCursor cursor) {
    final at = _quoteFilterValue(cursor.at);
    final id = _quoteFilterValue(cursor.id);
    return '$dateColumn.lt.$at,and($dateColumn.eq.$at,id.lt.$id)';
  }

  /// A double-quoted PostgREST filter value, with `\` and `"` escaped so a
  /// value can never close the quote early.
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
    // HEAD with `Prefer: count=exact`: the count comes back in a header, no
    // rows are sent. Live rows only, by RLS.
    return _client.from(collection.key).count(CountOption.exact);
  }

  /// PostgREST `or=(...)` body for the expenses text search, or null when
  /// there is nothing to search for. Mirrors the RPC's search predicate:
  /// `title ILIKE '%q%' OR notes ILIKE '%q%'`.
  static String? _expensesSearchFilter(String? searchQuery) {
    final query = searchQuery?.trim() ?? '';
    if (query.isEmpty) return null;
    final pattern = _likePattern(query);
    return 'title.ilike.$pattern,notes.ilike.$pattern';
  }

  /// `'%query%'` with the PostgREST wildcards the user typed left alone (the
  /// loads search has always behaved that way) but `"` and `\` escaped, so a
  /// quoted filter value cannot be broken out of.
  static String _likePattern(String query) {
    final escaped = query.trim().replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    return '"%$escaped%"';
  }

  /// The customer-name half of the payments text search, trimmed to the ids
  /// that are actually usable. Null when there is no text query or no match,
  /// so the filter string never carries an empty `in.()`.
  static List<String>? _searchCustomerIds(
    String? searchQuery,
    List<String>? searchCustomerIds,
  ) {
    final query = searchQuery?.trim() ?? '';
    if (query.isEmpty) return null;
    if (searchCustomerIds == null || searchCustomerIds.isEmpty) return null;
    return searchCustomerIds;
  }

  /// PostgREST `or=(...)` body for the payments text search, or null when
  /// there is nothing to search for. Mirrors the RPC's search predicate:
  /// `notes ILIKE '%q%' OR customer_id = any(ids)`.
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
