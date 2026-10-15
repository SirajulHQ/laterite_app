class Labour {
  final String id;
  final String name;
  final String phone;
  final double salary;
  final double otHours;
  final double otRate;
  final DateTime createdAt;

  const Labour({
    required this.id,
    required this.name,
    this.phone = '',
    this.salary = 0,
    this.otHours = 0,
    this.otRate = 0,
    required this.createdAt,
  });

  /// Overtime amount = OT hours × OT rate per hour.
  double get overtime => otHours * otRate;

  /// Salary plus overtime.
  double get totalPay => salary + overtime;

  Labour copyWith({
    String? name,
    String? phone,
    double? salary,
    double? otHours,
    double? otRate,
  }) {
    return Labour(
      id: id,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      salary: salary ?? this.salary,
      otHours: otHours ?? this.otHours,
      otRate: otRate ?? this.otRate,
      createdAt: createdAt,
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
  };

  factory Labour.fromJson(Map<String, dynamic> json) {
    // Backward compatibility: older records stored a single flat `overtime`
    // amount with no hours/rate. Carry that value over as a 1-hour entry so
    // the computed overtime stays the same.
    final hasHourly = json.containsKey('otHours') || json.containsKey('otRate');
    final legacyOt = (json['overtime'] as num?)?.toDouble() ?? 0;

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
    );
  }
}
