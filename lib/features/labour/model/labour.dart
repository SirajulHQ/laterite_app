import 'payroll_parsing.dart';
import 'wage_type.dart';

/// A single salary / wage payment made to a labour. The optional canonical
/// fields keep the pre-0050 constructor source-compatible until Phase 3 moves
/// the detail page to paged payroll history.
class SalaryPayment {
  final String id;
  final String labourId;
  final double amount;
  final DateTime paidAt;
  final DateTime? settlesThrough;
  final DateTime? createdAt;
  final String note;

  /// OT hours included in this payment, carried from the payroll summary so
  /// the detail page can show the full breakdown even when wages were paid
  /// through "Pay Wages" rather than the salary expense form.
  final double otHours;

  /// OT rate per hour at the time of payment (snapshot from the labour record).
  final double otRate;

  const SalaryPayment({
    required this.id,
    this.labourId = '',
    required this.amount,
    required this.paidAt,
    this.settlesThrough,
    this.createdAt,
    this.note = '',
    this.otHours = 0,
    this.otRate = 0,
  });

  SalaryPayment copyWith({
    String? labourId,
    double? amount,
    DateTime? paidAt,
    DateTime? settlesThrough,
    DateTime? createdAt,
    String? note,
    double? otHours,
    double? otRate,
  }) {
    return SalaryPayment(
      id: id,
      labourId: labourId ?? this.labourId,
      amount: amount ?? this.amount,
      paidAt: paidAt ?? this.paidAt,
      settlesThrough: settlesThrough ?? this.settlesThrough,
      createdAt: createdAt ?? this.createdAt,
      note: note ?? this.note,
      otHours: otHours ?? this.otHours,
      otRate: otRate ?? this.otRate,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'labourId': labourId,
    'amount': amount,
    'paidAt': paidAt.toIso8601String(),
    'settlesThrough': settlesThrough == null
        ? null
        : PayrollParsing.dateWire(settlesThrough!),
    'createdAt': createdAt?.toIso8601String(),
    'note': note,
  };

  factory SalaryPayment.fromJson(Map<String, dynamic> json) {
    return SalaryPayment(
      id: (json['id'] ?? '').toString(),
      labourId: (json['labourId'] ?? json['labour_id'] ?? '').toString(),
      amount: PayrollParsing.number(json['amount']),
      paidAt:
          PayrollParsing.instant(json['paidAt'] ?? json['paid_at']) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      settlesThrough: PayrollParsing.date(
        json['settlesThrough'] ?? json['settles_through'],
      ),
      createdAt: PayrollParsing.instant(
        json['createdAt'] ?? json['created_at'],
      ),
      note: (json['note'] ?? '').toString(),
      // otHours / otRate are UI-only fields not persisted in salary_payments.
      // They are populated by the Pay Wages sheet so the expense detail page
      // can show the full OT breakdown without a separate lookup.
    );
  }
}

class Labour {
  final String id;
  final String name;
  final String phone;
  final String role;
  final WageType wageType;
  final double wageRate;
  final DateTime? wageEffectiveFrom;

  /// Compatibility fields retained until the Phase 3 Labour UI migration.
  final double salary;
  final double otHours;
  final double otRate;
  final double legacyOtOpeningHours;
  final double legacyOtOpeningRate;
  final DateTime createdAt;

  /// Temporary embedded compatibility mirror. Canonical history is paged.
  final List<SalaryPayment> payments;

  const Labour({
    required this.id,
    required this.name,
    this.phone = '',
    this.role = 'Other',
    this.wageType = WageType.daily,
    this.wageRate = 0,
    this.wageEffectiveFrom,
    this.salary = 0,
    this.otHours = 0,
    this.otRate = 0,
    this.legacyOtOpeningHours = 0,
    this.legacyOtOpeningRate = 0,
    required this.createdAt,
    this.payments = const [],
  });

  double get overtime => otHours * otRate;
  double get totalPay => salary + overtime;
  double get totalPaid => payments.fold(0.0, (sum, p) => sum + p.amount);
  bool get needsWageReview => wageEffectiveFrom == null || wageRate <= 0;

  Labour copyWith({
    String? name,
    String? phone,
    String? role,
    WageType? wageType,
    double? wageRate,
    DateTime? wageEffectiveFrom,
    double? salary,
    double? otHours,
    double? otRate,
    double? legacyOtOpeningHours,
    double? legacyOtOpeningRate,
    List<SalaryPayment>? payments,
  }) {
    return Labour(
      id: id,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      role: role ?? this.role,
      wageType: wageType ?? this.wageType,
      wageRate: wageRate ?? this.wageRate,
      wageEffectiveFrom: wageEffectiveFrom ?? this.wageEffectiveFrom,
      salary: salary ?? this.salary,
      otHours: otHours ?? this.otHours,
      otRate: otRate ?? this.otRate,
      legacyOtOpeningHours: legacyOtOpeningHours ?? this.legacyOtOpeningHours,
      legacyOtOpeningRate: legacyOtOpeningRate ?? this.legacyOtOpeningRate,
      createdAt: createdAt,
      payments: payments ?? this.payments,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'phone': phone,
    'role': role,
    'wageType': wageType.wireName,
    'wageRate': wageRate,
    'wageEffectiveFrom': wageEffectiveFrom == null
        ? null
        : PayrollParsing.dateWire(wageEffectiveFrom!),
    'salary': salary,
    'otHours': otHours,
    'otRate': otRate,
    'legacyOtOpeningHours': legacyOtOpeningHours,
    'legacyOtOpeningRate': legacyOtOpeningRate,
    'createdAt': createdAt.toIso8601String(),
    'payments': payments.map((p) => p.toJson()).toList(),
  };

  factory Labour.fromJson(Map<String, dynamic> json) {
    final hasHourly =
        json.containsKey('otHours') ||
        json.containsKey('ot_hours') ||
        json.containsKey('otRate') ||
        json.containsKey('ot_rate');
    final legacyOt = PayrollParsing.number(json['overtime']);

    final rawPayments = json['payments'] as List<dynamic>? ?? const [];
    final payments =
        rawPayments
            .whereType<Map>()
            .map((e) => SalaryPayment.fromJson(Map<String, dynamic>.from(e)))
            .toList()
          ..sort((a, b) => b.paidAt.compareTo(a.paidAt));
    final role = (json['role'] ?? 'Other').toString().trim();

    return Labour(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      phone: (json['phone'] ?? '').toString(),
      role: role.isEmpty ? 'Other' : role,
      wageType: WageType.fromWire(json['wageType'] ?? json['wage_type']),
      wageRate: PayrollParsing.number(json['wageRate'] ?? json['wage_rate']),
      wageEffectiveFrom: PayrollParsing.date(
        json['wageEffectiveFrom'] ?? json['wage_effective_from'],
      ),
      salary: PayrollParsing.number(json['salary']),
      otHours: hasHourly
          ? PayrollParsing.number(json['otHours'] ?? json['ot_hours'])
          : (legacyOt > 0 ? 1 : 0),
      otRate: hasHourly
          ? PayrollParsing.number(json['otRate'] ?? json['ot_rate'])
          : legacyOt,
      legacyOtOpeningHours: PayrollParsing.number(
        json['legacyOtOpeningHours'] ??
            json['legacy_ot_opening_hours'] ??
            json['otHours'] ??
            json['ot_hours'],
      ),
      legacyOtOpeningRate: PayrollParsing.number(
        json['legacyOtOpeningRate'] ??
            json['legacy_ot_opening_rate'] ??
            json['otRate'] ??
            json['ot_rate'],
      ),
      createdAt:
          PayrollParsing.instant(json['createdAt'] ?? json['created_at']) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      payments: payments,
    );
  }
}
