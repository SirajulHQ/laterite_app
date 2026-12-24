import '../utils/quarry_time.dart';

/// Translates between camelCase Dart model JSON and snake_case Postgres rows.
class SupabaseRowMapper {
  const SupabaseRowMapper._();

  // ── Shared helpers ──────────────────────────────────────────────────────

  static String _str(dynamic v) => v as String? ?? '';

  static String? _emptyToNull(dynamic v) {
    final s = v as String? ?? '';
    return s.isEmpty ? null : s;
  }

  static String _nullToEmpty(dynamic v) => v as String? ?? '';

  static List<Map<String, String>> _loadLabourAssignments(
    Map<String, dynamic> row,
  ) {
    final ids = (row['labour_ids'] as List<dynamic>? ?? const [])
        .map((value) => value.toString())
        .toList();
    final names = (row['labour_names'] as List<dynamic>? ?? const [])
        .map((value) => value.toString())
        .toList();
    if (ids.length != names.length) {
      throw StateError('Load labour assignment data is inconsistent');
    }
    return [
      for (var index = 0; index < ids.length; index++)
        {'id': ids[index], 'name': names[index]},
    ];
  }

  static String? _localIso(dynamic v) {
    if (v == null) return null;
    final parsed = DateTime.tryParse(v as String);
    if (parsed == null) return null;
    return parsed.toLocal().toIso8601String();
  }

  static String? _utcIso(dynamic v) {
    final s = v as String?;
    if (s == null || s.isEmpty) return null;
    final parsed = DateTime.tryParse(s);
    if (parsed == null) return null;
    return parsed.toUtc().toIso8601String();
  }

  static String? _utcInstantIso(dynamic v) {
    if (v == null) return null;
    final parsed = DateTime.tryParse(v as String);
    return parsed?.toUtc().toIso8601String();
  }

  // ── Day windows for date-range filters ──────────────────────────────────

  static String? dayStartUtcIso(DateTime? day) {
    if (day == null) return null;
    return QuarryTime.dayStartUtc(day).toIso8601String();
  }

  static String? dayEndExclusiveUtcIso(DateTime? day) {
    if (day == null) return null;
    return QuarryTime.dayEndExclusiveUtc(day).toIso8601String();
  }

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
    'category': row['category'],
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
    'category': json['category'],
  };

  // ── customers ───────────────────────────────────────────────────────────

  static Map<String, dynamic> customerFromRow(Map<String, dynamic> row) => {
    'id': row['id'],
    'name': _str(row['name']),
    'phone': _nullToEmpty(row['phone']),
    'address': _nullToEmpty(row['address']),
    'company': _nullToEmpty(row['company']),
    'gstNumber': _nullToEmpty(row['gst_number']),
    // Compatibility field retained in the model; 0049 fixes it at zero.
    'openingBalance': 0,
    'creditLimit': row['credit_limit'],
    'notes': _nullToEmpty(row['notes']),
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
    // Opening balance was retired in 0049; keep the physical compatibility
    // column at zero even if an old in-memory model carries another value.
    'opening_balance': 0,
    'credit_limit': json['creditLimit'],
    'notes': json['notes'] ?? '',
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
    'status': row['status'],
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
    'status': json['status'] ?? 'active',
  };

  // ── labour payroll (migration 0050) ────────────────────────────────────

  static String? _dateWire(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) {
      return '${value.year.toString().padLeft(4, '0')}-'
          '${value.month.toString().padLeft(2, '0')}-'
          '${value.day.toString().padLeft(2, '0')}';
    }
    final text = value.toString();
    if (text.length >= 10) return text.substring(0, 10);
    return null;
  }

  static Map<String, dynamic> labourFromRow(
    Map<String, dynamic> row, [
    List<Map<String, dynamic>> payments = const [],
  ]) => {
    'id': row['id'],
    'name': _str(row['name']),
    'phone': _nullToEmpty(row['phone']),
    'role': _nullToEmpty(row['role']).trim().isEmpty
        ? 'Other'
        : _nullToEmpty(row['role']),
    'wageType': row['wage_type'] ?? 'daily',
    'wageRate': row['wage_rate'] ?? 0,
    'wageEffectiveFrom': _dateWire(row['wage_effective_from']),
    // Compatibility fields remain until the Phase 3 Labour UI migration.
    'salary': row['salary'],
    'otHours': row['ot_hours'],
    'otRate': row['ot_rate'],
    'legacyOtOpeningHours': row['legacy_ot_opening_hours'] ?? row['ot_hours'],
    'legacyOtOpeningRate': row['legacy_ot_opening_rate'] ?? row['ot_rate'],
    'createdAt': _localIso(row['created_at']),
    'payments': payments,
  };

  static Map<String, dynamic> saveLabourWorkerRpcArgs(
    Map<String, dynamic> json,
  ) => {
    'p_id': _emptyToNull(json['id']),
    'p_name': _str(json['name']),
    'p_phone': _str(json['phone']),
    'p_role': _str(json['role']),
    'p_wage_type': _str(json['wageType']),
    'p_wage_rate': json['wageRate'],
    'p_ot_rate': json['otRate'],
    'p_wage_effective_from': _dateWire(json['wageEffectiveFrom']),
  };

  // Retained for local/test compatibility. Supabase worker writes use the RPC.
  static Map<String, dynamic> labourInsertRow(
    Map<String, dynamic> json,
    String quarryId,
  ) => {'id': json['id'], 'quarry_id': quarryId, ...labourUpdateRow(json)};

  static Map<String, dynamic> labourUpdateRow(Map<String, dynamic> json) => {
    'name': json['name'],
    'phone': json['phone'],
    'role': json['role'] ?? 'Other',
    'wage_type': json['wageType'] ?? 'daily',
    'wage_rate': json['wageRate'] ?? 0,
    'wage_effective_from': _dateWire(json['wageEffectiveFrom']),
    'salary': json['salary'],
    'ot_hours': json['otHours'],
    'ot_rate': json['otRate'],
  };

  static Map<String, dynamic> salaryPaymentFromRow(Map<String, dynamic> row) =>
      {
        'id': row['id'],
        'labourId': row['labour_id'] ?? '',
        'amount': row['amount'],
        'paidAt': _localIso(row['paid_at']),
        'settlesThrough': _dateWire(row['settles_through']),
        'createdAt': _localIso(row['created_at']),
        'note': _nullToEmpty(row['note']),
      };

  static Map<String, dynamic> recordLabourPaymentRpcArgs(
    Map<String, dynamic> json,
  ) => payLabourWagesRpcArgs(json);

  static Map<String, dynamic> payLabourWagesRpcArgs(
    Map<String, dynamic> json,
  ) => {
    'p_id': _emptyToNull(json['id']),
    'p_labour_id': json['labourId'],
    'p_amount': json['amount'],
    'p_paid_at': _utcIso(json['paidAt']),
    'p_note': _str(json['note']),
  };

  static Map<String, dynamic> payrollSummaryFromRow(Map<String, dynamic> row) =>
      {
        'labourId': row['labour_id'],
        'labourName': _str(row['labour_name']),
        'labourRole': _str(row['labour_role']),
        'wageType': row['wage_type'],
        'wageRate': row['wage_rate'],
        'periodStart': _dateWire(row['period_start']),
        'periodEnd': _dateWire(row['period_end']),
        'needsWageReview': row['needs_wage_review'] == true,
        'earnedUnits': row['earned_units'],
        'baseEarned': row['base_earned'],
        'overtimeHours': row['overtime_hours'],
        'overtimePay': row['overtime_pay'],
        'advancesTotal': row['advances_total'],
        'partialPaymentsTotal': row['partial_payments_total'],
        'pending': row['pending'],
      };

  static Map<String, dynamic> attendanceDayFromRow(Map<String, dynamic> row) =>
      {
        'date': _dateWire(row['attendance_date']),
        'attendanceId': row['attendance_id'],
        'status': row['status'],
        'overtimeId': row['overtime_id'],
        'overtimeHours': row['overtime_hours'],
        'overtimeRate': row['overtime_rate'],
        'overtimeNote': _nullToEmpty(row['overtime_note']),
      };

  static Map<String, dynamic> attendanceEntryFromRow(
    Map<String, dynamic> row,
  ) => {
    'id': row['id'],
    'labourId': row['labour_id'],
    'date': _dateWire(row['attendance_date']),
    'status': row['status'],
    'createdAt': _localIso(row['created_at']),
    'updatedAt': _localIso(row['updated_at']),
  };

  static Map<String, dynamic> overtimeEntryFromRow(Map<String, dynamic> row) =>
      {
        'id': row['id'],
        'labourId': row['labour_id'],
        'workDate': _dateWire(row['work_date']),
        'hours': row['hours'],
        'rate': row['rate'],
        'note': _nullToEmpty(row['note']),
        'createdAt': _localIso(row['created_at']),
        'updatedAt': _localIso(row['updated_at']),
      };

  static Map<String, dynamic> labourAdvanceFromRow(Map<String, dynamic> row) =>
      {
        'id': row['id'],
        'labourId': row['labour_id'],
        'advanceDate': _dateWire(row['advance_date']),
        'amount': row['amount'],
        'method': row['method'],
        'note': _nullToEmpty(row['note']),
        'createdAt': _localIso(row['created_at']),
      };

  static Map<String, dynamic> wageLedgerEntryFromRow(
    Map<String, dynamic> row,
  ) => {
    'entryType': row['entry_type'],
    'entryId': row['entry_id'],
    'date': _dateWire(row['entry_date']),
    'title': _str(row['title']),
    'subtitle': _str(row['subtitle']),
    'amount': row['amount'],
    'sortDate': _dateWire(row['sort_date']),
    'sortAt': _localIso(row['sort_at']),
    'sortPriority': row['sort_priority'],
  };

  static Map<String, dynamic> labourHistoryCountsFromRow(
    Map<String, dynamic> row,
  ) => {
    'attendanceCount': row['attendance_count'],
    'overtimeCount': row['overtime_count'],
    'advancesCount': row['advances_count'],
    'salaryPaymentsCount': row['salary_payments_count'],
  };

  static Map<String, dynamic> logLabourOvertimeRpcArgs(
    Map<String, dynamic> json,
  ) => {
    'p_id': _emptyToNull(json['id']),
    'p_labour_id': json['labourId'],
    'p_date': _dateWire(json['workDate']),
    'p_hours': json['hours'],
    'p_rate': json['rate'],
    'p_note': _str(json['note']),
  };

  static Map<String, dynamic> recordLabourAdvanceRpcArgs(
    Map<String, dynamic> json,
  ) => {
    'p_id': _emptyToNull(json['id']),
    'p_labour_id': json['labourId'],
    'p_date': _dateWire(json['advanceDate']),
    'p_amount': json['amount'],
    'p_method': json['method'],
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
    'productName': _nullToEmpty(row['product_name']),
    'labourAssignments': _loadLabourAssignments(row),
    'dispatcherName': _nullToEmpty(row['dispatcher_name']),
  };

  /// The columns an edit may change, and nothing else.
  ///
  /// Deliberately absent, because they are fixed when the load is created:
  ///   * product_id, unit, rate: the sale's identity and its frozen price;
  ///   * labour_ids, labour_names, dispatcher_name: the frozen assignment and
  ///     creator snapshot;
  ///   * payment_status, paid_amount, payment_method: kept in step with the
  ///     payments table by create_load, record_payment and the payment
  ///     soft-delete, never by a direct edit.
  /// The server refuses updates to those columns, so a body that carried them
  /// would be rejected with "permission denied for column".
  static Map<String, dynamic> loadUpdateRow(Map<String, dynamic> json) => {
    'customer_id': json['customerId'],
    'truck_id': json['truckId'],
    'driver_name': json['driverName'],
    'driver_phone': json['driverPhone'],
    'quantity': json['quantity'],
    'total_amount': json['totalAmount'],
    'notes': json['notes'],
    'loaded_at': _utcIso(json['loadedAt']),
  };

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
    'p_labour_ids': json['labourIds'] ?? const <String>[],
  };

  // ── payments — no InsertRow; new rows only ever come from record_payment ─

  static Map<String, dynamic> paymentFromRow(Map<String, dynamic> row) => {
    'id': row['id'],
    'customerId': row['customer_id'],
    'loadId': _nullToEmpty(row['load_id']),
    'receiptNumber': _nullToEmpty(row['receipt_number']),
    // Present only where the read embeds the load (the payments list).
    'loadChallanNumber': _nullToEmpty((row['load'] as Map?)?['challan_number']),
    'amount': row['amount'],
    'method': row['method'],
    'reference': _nullToEmpty(row['reference']),
    'notes': _nullToEmpty(row['notes']),
    'paidAt': _utcInstantIso(row['paid_at']),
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

  // ── customer ledger ─────────────────────────────────────────────────────

  static Map<String, dynamic> ledgerEntryFromRow(Map<String, dynamic> row) => {
    'entryType': row['entry_type'],
    'entryId': row['entry_id'],
    'entryAt': _localIso(row['entry_at']),
    'amount': row['amount'],
    'balanceAfter': row['balance_after'],
    'challanNumber': _nullToEmpty(row['challan_number']),
    'loadId': _nullToEmpty(row['load_id']),
    'truckNumber': _nullToEmpty(row['truck_number']),
    'receiptNumber': _nullToEmpty(row['receipt_number']),
    'productName': _nullToEmpty(row['product_name']),
    'quantity': row['quantity'],
    'unit': row['unit'],
    'rate': row['rate'],
    'paymentStatus': row['payment_status'],
    'method': row['method'],
    'reference': _nullToEmpty(row['reference']),
    'notes': _nullToEmpty(row['notes']),
  };

  // ── truck stats ─────────────────────────────────────────────────────────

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
    'truckId': _nullToEmpty(row['truck_id']),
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
    'truck_id': _emptyToNull(json['truckId']),
    'ot_hours': json['otHours'],
    'quantity': json['quantity'],
    'rate': json['rate'],
  };
}
