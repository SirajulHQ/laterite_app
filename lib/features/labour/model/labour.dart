/// A single salary / wage payment made to a labour, forming the salary
/// history shown on the labour detail page.
class SalaryPayment {
  final String id;
  final double amount;
  final DateTime paidAt;
  final String note;

  const SalaryPayment({
    required this.id,
    required this.amount,
    required this.paidAt,
    this.note = '',
  });

  SalaryPayment copyWith({double? amount, DateTime? paidAt, String? note}) {
    return SalaryPayment(
      id: id,
      amount: amount ?? this.amount,
      paidAt: paidAt ?? this.paidAt,
      note: note ?? this.note,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'amount': amount,
    'paidAt': paidAt.toIso8601String(),
    'note': note,
  };

  factory SalaryPayment.fromJson(Map<String, dynamic> json) {
    return SalaryPayment(
      id: json['id'] as String? ?? '',
      amount: (json['amount'] as num?)?.toDouble() ?? 0,
      paidAt:
          DateTime.tryParse(json['paidAt'] as String? ?? '') ?? DateTime.now(),
      note: json['note'] as String? ?? '',
    );
  }
}

class Labour {
  final String id;
  final String name;
  final String phone;
  final double salary;
  final double otHours;
  final double otRate;
  final DateTime createdAt;

  /// Recorded salary payments, newest first. Backs the salary history view.
  final List<SalaryPayment> payments;

  const Labour({
    required this.id,
    required this.name,
    this.phone = '',
    this.salary = 0,
    this.otHours = 0,
    this.otRate = 0,
    required this.createdAt,
    this.payments = const [],
  });

  /// Overtime amount = OT hours × OT rate per hour.
  double get overtime => otHours * otRate;

  /// Salary plus overtime.
  double get totalPay => salary + overtime;

  /// Sum of all recorded salary payments.
  double get totalPaid => payments.fold(0.0, (sum, p) => sum + p.amount);

  Labour copyWith({
    String? name,
    String? phone,
    double? salary,
    double? otHours,
    double? otRate,
    List<SalaryPayment>? payments,
  }) {
    return Labour(
      id: id,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      salary: salary ?? this.salary,
      otHours: otHours ?? this.otHours,
      otRate: otRate ?? this.otRate,
      createdAt: createdAt,
      payments: payments ?? this.payments,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'phone': phone,
    'salary': salary,
    'otHours': otHours,
    'otRate': otRate,
    'createdAt': createdAt.toIso8601String(),
    'payments': payments.map((p) => p.toJson()).toList(),
  };

  factory Labour.fromJson(Map<String, dynamic> json) {
    // Backward compatibility: older records stored a single flat `overtime`
    // amount with no hours/rate. Carry that value over as a 1-hour entry so
    // the computed overtime stays the same.
    final hasHourly = json.containsKey('otHours') || json.containsKey('otRate');
    final legacyOt = (json['overtime'] as num?)?.toDouble() ?? 0;

    // jsonDecode only types the outer collection map; nested maps come back as
    // Map<dynamic, dynamic>, so normalize each entry before parsing.
    final rawPayments = json['payments'] as List<dynamic>? ?? const [];
    final payments =
        rawPayments
            .whereType<Map>()
            .map((e) => SalaryPayment.fromJson(Map<String, dynamic>.from(e)))
            .toList()
          ..sort((a, b) => b.paidAt.compareTo(a.paidAt));

    return Labour(
      id: json['id'] as String,
      name: json['name'] as String? ?? '',
      phone: json['phone'] as String? ?? '',
      salary: (json['salary'] as num?)?.toDouble() ?? 0,
      otHours: hasHourly
          ? ((json['otHours'] as num?)?.toDouble() ?? 0)
          : (legacyOt > 0 ? 1 : 0),
      otRate: hasHourly
          ? ((json['otRate'] as num?)?.toDouble() ?? 0)
          : legacyOt,
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      payments: payments,
    );
  }
}
