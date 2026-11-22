/// camelCase (Dart model JSON) <-> snake_case (Postgres row) translation for
/// every table `SupabaseDataSource` touches, plus the three gotchas from
/// docs/backend.md §3:
///
///   * absent link: `''` (Dart) <-> `null` (Postgres) for `loadId`/`labourId`
///   * timestamps: a Postgres `timestamptz` round-trips through UTC; the
///     existing Dart models parse/print *local* time with no offset. Both
///     directions convert here so nothing above this file has to know the
///     difference.
///   * frozen / server-owned columns are simply never produced by the
///     `*UpdateRow` functions below — `quarry_id`, `created_at`, `deleted_at`,
///     `deleted_by` on every table, plus `challan_number` on `loads`.
///
/// Each entity gets up to three functions:
///   `<entity>FromRow`    Postgres row         -> camelCase JSON (for reads)
///   `<entity>InsertRow`  camelCase JSON + tenant -> Postgres row (new row)
///   `<entity>UpdateRow`  camelCase JSON         -> Postgres row (existing row)
///
/// `loads` and `payments` have no `*InsertRow`: new rows only ever come from
/// `create_load` / `record_payment`, never from a generic insert — see
/// `createLoadRpcArgs` / `recordPaymentRpcArgs` instead.
class SupabaseRowMapper {
  const SupabaseRowMapper._();

  // ── Shared helpers ──────────────────────────────────────────────────────

  static String _str(dynamic v) => v as String? ?? '';

  static String? _emptyToNull(dynamic v) {
    final s = v as String? ?? '';
    return s.isEmpty ? null : s;
  }

  static String _nullToEmpty(dynamic v) => v as String? ?? '';

  /// Postgres sends a `timestamptz` back as an ISO-8601 string with a UTC
  /// offset. The existing Dart models expect a local-time string with none —
  /// the same shape `DateTime.now().toIso8601String()` has always produced —
  /// so this converts once here rather than asking every model to know about
  /// Supabase.
  static String? _localIso(dynamic v) {
    if (v == null) return null;
    final parsed = DateTime.tryParse(v as String);
    if (parsed == null) return null;
    return parsed.toLocal().toIso8601String();
  }

  /// The reverse: the Dart models serialize a local `DateTime` with no
  /// offset. Postgres needs the absolute instant, so this parses it as local
  /// (which is how `DateTime.parse` reads a string with no offset) and
  /// converts to UTC before it is sent.
  static String? _utcIso(dynamic v) {
    final s = v as String?;
    if (s == null || s.isEmpty) return null;
    final parsed = DateTime.tryParse(s);
    if (parsed == null) return null;
    return parsed.toUtc().toIso8601String();
  }

  // ── Day windows for date-range filters ──────────────────────────────────
  //
  // Every paged list filters on a *day* range, but the columns are
  // `timestamptz`, so a day has to become a half-open instant window:
  // `[start of the day, start of the next day)`. The phone runs in IST, so
  // local midnight is IST midnight — these two functions are the only place
  // that conversion happens, which is what keeps the paged list query and the
  // matching summary RPC on identical boundaries.
  //
  // The time-of-day part of [day] is discarded deliberately: a range picker
  // always hands over midnight, and a stray time component must not silently
  // move the boundary.

  /// The instant the IST day containing [day] begins, as a UTC ISO string.
  /// Null in, null out (no filter on that side).
  static String? dayStartUtcIso(DateTime? day) {
    if (day == null) return null;
    return DateTime(day.year, day.month, day.day).toUtc().toIso8601String();
  }

  /// The instant the IST day *after* [day] begins, as a UTC ISO string — the
  /// exclusive upper bound, so a row at 23:50 IST on [day] is still inside the
  /// window and the first row of the next day is not.
  static String? dayEndExclusiveUtcIso(DateTime? day) {
    if (day == null) return null;
    return DateTime(day.year, day.month, day.day + 1).toUtc().toIso8601String();
  }

  /// True if two flat `{String: primitive}` maps hold the same values for
  /// every key in [keys] — used to skip sending an update for a row that did
  /// not actually change.
  static bool rowsEqual(
    Map<String, dynamic>? a,
    Map<String, dynamic> b,
    Iterable<String> keys,
  ) {
    if (a == null) return false;
    for (final key in keys) {
      if (a[key] != b[key]) return false;
    }
    return true;
  }

  // ── products ────────────────────────────────────────────────────────────

  static Map<String, dynamic> productFromRow(Map<String, dynamic> row) => {
    'id': row['id'],
    'name': _str(row['name']),
    'unit': row['unit'],
    'defaultRate': row['default_rate'],
    'active': row['active'],
    'createdAt': _localIso(row['created_at']),
  };

  static Map<String, dynamic> productInsertRow(
    Map<String, dynamic> json,
    String quarryId,
  ) => {'id': json['id'], 'quarry_id': quarryId, ...productUpdateRow(json)};

  static Map<String, dynamic> productUpdateRow(Map<String, dynamic> json) => {
    'name': json['name'],
    'unit': json['unit'],
    'default_rate': json['defaultRate'],
    'active': json['active'],
  };

  // ── customers ───────────────────────────────────────────────────────────

  static Map<String, dynamic> customerFromRow(Map<String, dynamic> row) => {
    'id': row['id'],
    'name': _str(row['name']),
    'phone': _nullToEmpty(row['phone']),
    'address': _nullToEmpty(row['address']),
    'company': _nullToEmpty(row['company']),
    'gstNumber': _nullToEmpty(row['gst_number']),
    'openingBalance': row['opening_balance'],
    'createdAt': _localIso(row['created_at']),
  };

  static Map<String, dynamic> customerInsertRow(
    Map<String, dynamic> json,
    String quarryId,
  ) => {'id': json['id'], 'quarry_id': quarryId, ...customerUpdateRow(json)};

  static Map<String, dynamic> customerUpdateRow(Map<String, dynamic> json) => {
    'name': json['name'],
    'phone': json['phone'],
    'address': json['address'],
    'company': json['company'],
    'gst_number': json['gstNumber'],
    'opening_balance': json['openingBalance'],
  };

  // ── trucks ──────────────────────────────────────────────────────────────

  static Map<String, dynamic> truckFromRow(Map<String, dynamic> row) => {
    'id': row['id'],
    'number': _str(row['number']),
    'ownerName': _nullToEmpty(row['owner_name']),
    'driverName': _nullToEmpty(row['driver_name']),
    'driverPhone': _nullToEmpty(row['driver_phone']),
    'truckType': _nullToEmpty(row['truck_type']),
    'capacity': row['capacity'],
    'createdAt': _localIso(row['created_at']),
  };

  static Map<String, dynamic> truckInsertRow(
    Map<String, dynamic> json,
    String quarryId,
  ) => {'id': json['id'], 'quarry_id': quarryId, ...truckUpdateRow(json)};

  static Map<String, dynamic> truckUpdateRow(Map<String, dynamic> json) => {
    'number': json['number'],
    'owner_name': json['ownerName'],
    'driver_name': json['driverName'],
    'driver_phone': json['driverPhone'],
    'truck_type': json['truckType'],
    'capacity': json['capacity'],
  };

  // ── labour (real columns only — payments are a separate table) ─────────

  static Map<String, dynamic> labourFromRow(
    Map<String, dynamic> row,
    List<Map<String, dynamic>> payments,
  ) => {
    'id': row['id'],
    'name': _str(row['name']),
    'phone': _nullToEmpty(row['phone']),
    'salary': row['salary'],
    'otHours': row['ot_hours'],
    'otRate': row['ot_rate'],
    'createdAt': _localIso(row['created_at']),
    'payments': payments,
  };

  static Map<String, dynamic> labourInsertRow(
    Map<String, dynamic> json,
    String quarryId,
  ) => {'id': json['id'], 'quarry_id': quarryId, ...labourUpdateRow(json)};

  /// Deliberately excludes `payments`: that key is the embedded salary
  /// history, which lives in `salary_payments` and is never written by
  /// saving a `labour` row. A direct salary-history entry goes through
  /// `record_labour_payment`; an expense-mirrored one is written by the
  /// server's own trigger. Either way, the client never writes
  /// `salary_payments` itself.
  static Map<String, dynamic> labourUpdateRow(Map<String, dynamic> json) => {
    'name': json['name'],
    'phone': json['phone'],
    'salary': json['salary'],
    'ot_hours': json['otHours'],
    'ot_rate': json['otRate'],
  };

  static Map<String, dynamic> salaryPaymentFromRow(Map<String, dynamic> row) =>
      {
        'id': row['id'],
        'amount': row['amount'],
        'paidAt': _localIso(row['paid_at']),
        'note': _nullToEmpty(row['note']),
      };

  static Map<String, dynamic> recordLabourPaymentRpcArgs(
    Map<String, dynamic> json,
  ) => {
    'p_id': json['id'],
    'p_labour_id': json['labourId'],
    'p_amount': json['amount'],
    'p_paid_at': _utcIso(json['paidAt']),
    'p_note': _str(json['note']),
  };

  // ── loads — no InsertRow; new rows only ever come from create_load ──────

  static Map<String, dynamic> loadFromRow(Map<String, dynamic> row) => {
    'id': row['id'],
    'customerId': row['customer_id'],
    'truckId': row['truck_id'],
    'productId': row['product_id'],
    'driverName': _nullToEmpty(row['driver_name']),
    'driverPhone': _nullToEmpty(row['driver_phone']),
    'quantity': row['quantity'],
    'unit': row['unit'],
    'rate': row['rate'],
    'totalAmount': row['total_amount'],
    'paymentStatus': row['payment_status'],
    'paymentMethod': row['payment_method'],
    'paidAmount': row['paid_amount'],
    'notes': _nullToEmpty(row['notes']),
    'loadedAt': _localIso(row['loaded_at']),
    'challanNumber': _nullToEmpty(row['challan_number']),
  };

  /// Excludes `challan_number`, `id`, `quarry_id`, `created_at` — none of
  /// those are in the server's UPDATE grant for `loads`, and `challan_number`
  /// is frozen for the row's lifetime regardless.
  static Map<String, dynamic> loadUpdateRow(Map<String, dynamic> json) => {
    'customer_id': json['customerId'],
    'truck_id': json['truckId'],
    'product_id': json['productId'],
    'driver_name': json['driverName'],
    'driver_phone': json['driverPhone'],
    'quantity': json['quantity'],
    'unit': json['unit'],
    'rate': json['rate'],
    'total_amount': json['totalAmount'],
    'payment_status': json['paymentStatus'],
    'payment_method': json['paymentMethod'],
    'paid_amount': json['paidAmount'],
    'notes': json['notes'],
    'loaded_at': _utcIso(json['loadedAt']),
  };

  /// `p_unit` is sent explicitly (not left to default to the product's own
  /// unit) because the loading form already resolves the unit the caller
  /// wants before this is called, matching today's behaviour.
  static Map<String, dynamic> createLoadRpcArgs(Map<String, dynamic> json) => {
    'p_id': json['id'],
    'p_customer_id': json['customerId'],
    'p_truck_id': json['truckId'],
    'p_product_id': json['productId'],
    'p_quantity': json['quantity'],
    'p_rate': json['rate'],
    'p_total_amount': json['totalAmount'],
    'p_payment_status': json['paymentStatus'],
    'p_payment_method': json['paymentMethod'],
    'p_paid_amount': json['paidAmount'],
    'p_unit': json['unit'],
    'p_driver_name': _str(json['driverName']),
    'p_driver_phone': _str(json['driverPhone']),
    'p_notes': _str(json['notes']),
    'p_loaded_at': _utcIso(json['loadedAt']),
  };

  // ── payments — no InsertRow; new rows only ever come from record_payment ─

  static Map<String, dynamic> paymentFromRow(Map<String, dynamic> row) => {
    'id': row['id'],
    'customerId': row['customer_id'],
    'loadId': _nullToEmpty(row['load_id']),
    'amount': row['amount'],
    'method': row['method'],
    'reference': _nullToEmpty(row['reference']),
    'notes': _nullToEmpty(row['notes']),
    'paidAt': _localIso(row['paid_at']),
  };

  static Map<String, dynamic> paymentUpdateRow(Map<String, dynamic> json) => {
    'customer_id': json['customerId'],
    'load_id': _emptyToNull(json['loadId']),
    'amount': json['amount'],
    'method': json['method'],
    'reference': json['reference'],
    'notes': json['notes'],
    'paid_at': _utcIso(json['paidAt']),
  };

  static Map<String, dynamic> recordPaymentRpcArgs(Map<String, dynamic> json) =>
      {
        'p_id': json['id'],
        'p_customer_id': json['customerId'],
        'p_amount': json['amount'],
        'p_method': json['method'],
        'p_load_id': _emptyToNull(json['loadId']),
        'p_reference': _str(json['reference']),
        'p_notes': _str(json['notes']),
        'p_paid_at': _utcIso(json['paidAt']),
      };

  // ── customer ledger — rows of customer_ledger() (migration 0024) ───────
  //
  // Read-only: a ledger row is neither inserted nor updated through this
  // path. The columns are those of the function's `returns table (...)`, so a
  // row has the keys of BOTH entry types, with the ones that do not apply to
  // its type null. `challan_number` is the load's own challan on a load row and
  // the challan of the load a payment was recorded against on a payment row.

  static Map<String, dynamic> ledgerEntryFromRow(Map<String, dynamic> row) => {
    'entryType': row['entry_type'],
    'entryId': row['entry_id'],
    'entryAt': _localIso(row['entry_at']),
    'amount': row['amount'],
    'balanceAfter': row['balance_after'],
    'challanNumber': _nullToEmpty(row['challan_number']),
    'loadId': _nullToEmpty(row['load_id']),
    'productName': _nullToEmpty(row['product_name']),
    'quantity': row['quantity'],
    'unit': row['unit'],
    'rate': row['rate'],
    'paymentStatus': row['payment_status'],
    'method': row['method'],
    'reference': _nullToEmpty(row['reference']),
    'notes': _nullToEmpty(row['notes']),
  };

  // ── truck stats — rows of v_truck_stats (migration 0025) ───────────────
  //
  // Read-only. `load_count` is a bigint and `total_sales` a numeric; both
  // arrive as JSON numbers. A truck with no live loads has no row at all.

  static Map<String, dynamic> truckStatsFromRow(Map<String, dynamic> row) => {
    'truckId': row['truck_id'],
    'loadCount': row['load_count'],
    'totalSales': row['total_sales'],
  };

  // ── expenses ────────────────────────────────────────────────────────────

  static Map<String, dynamic> expenseFromRow(Map<String, dynamic> row) => {
    'id': row['id'],
    'category': row['category'],
    'title': _nullToEmpty(row['title']),
    'amount': row['amount'],
    'hours': row['hours'],
    'hourlyRate': row['hourly_rate'],
    'notes': _nullToEmpty(row['notes']),
    'billImagePath': _nullToEmpty(row['bill_image_path']),
    'spentAt': _localIso(row['spent_at']),
    'createdAt': _localIso(row['created_at']),
    'labourId': _nullToEmpty(row['labour_id']),
    'otHours': row['ot_hours'],
    'quantity': row['quantity'],
    'rate': row['rate'],
  };

  static Map<String, dynamic> expenseInsertRow(
    Map<String, dynamic> json,
    String quarryId,
  ) => {'id': json['id'], 'quarry_id': quarryId, ...expenseUpdateRow(json)};

  static Map<String, dynamic> expenseUpdateRow(Map<String, dynamic> json) => {
    'category': json['category'],
    'title': json['title'],
    'amount': json['amount'],
    'hours': json['hours'],
    'hourly_rate': json['hourlyRate'],
    'notes': json['notes'],
    'bill_image_path': json['billImagePath'],
    'spent_at': _utcIso(json['spentAt']),
    'labour_id': _emptyToNull(json['labourId']),
    'ot_hours': json['otHours'],
    'quantity': json['quantity'],
    'rate': json['rate'],
  };
}
