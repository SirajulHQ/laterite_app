/// Quarry record returned by the admin Edge Functions.
class AdminQuarry {
  const AdminQuarry({
    required this.id,
    required this.name,
    required this.address,
    required this.phone,
    this.gstin = '',
    required this.challanPrefix,
    required this.isActive,
    this.createdAt,
    this.userCount,
    this.activeUserCount,
    this.superuserCount,
    this.todayLogCount,
    this.todaySales,
    this.ownerName = '',
    this.monthSales,
    this.monthLoadCount,
    this.monthExpenses,
    this.monthExpenseCategories = const [],
  });

  final String id;
  final String name;
  final String address;
  final String phone;
  final String gstin;
  final String challanPrefix;
  final bool isActive;
  final DateTime? createdAt;
  final int? userCount;
  final int? activeUserCount;
  final int? superuserCount;
  final int? todayLogCount;
  final double? todaySales;

  /// Business owner shown on the quarry page. Display only.
  final String ownerName;

  /// This IST month: live loads' total, their count, live expenses' total and
  /// the three biggest expense categories (enum names), largest first.
  final double? monthSales;
  final int? monthLoadCount;
  final double? monthExpenses;
  final List<String> monthExpenseCategories;

  factory AdminQuarry.fromJson(Map<String, dynamic> json) {
    return AdminQuarry(
      id: _str(json['id']),
      name: _str(json['name']),
      address: _str(json['address']),
      phone: _str(json['phone']),
      gstin: _str(json['gstin']),
      challanPrefix: _str(json['challanPrefix'] ?? json['challan_prefix']),
      isActive: (json['isActive'] ?? json['is_active']) == true,
      createdAt: _date(json['createdAt'] ?? json['created_at']),
      userCount: _int(json['userCount']),
      activeUserCount: _int(json['activeUserCount']),
      superuserCount: _int(json['superuserCount']),
      todayLogCount: _int(json['todayLogCount']),
      todaySales: _double(json['todaySales']),
      ownerName: _str(json['ownerName'] ?? json['owner_name']),
      monthSales: _double(json['monthSales']),
      monthLoadCount: _int(json['monthLoadCount']),
      monthExpenses: _double(json['monthExpenses']),
      monthExpenseCategories: json['monthExpenseCategories'] is List
          ? (json['monthExpenseCategories'] as List)
                .whereType<String>()
                .toList()
          : const [],
    );
  }

  AdminQuarry copyWith({
    String? name,
    String? address,
    String? phone,
    String? gstin,
    String? challanPrefix,
    String? ownerName,
    bool? isActive,
  }) {
    return AdminQuarry(
      id: id,
      name: name ?? this.name,
      address: address ?? this.address,
      phone: phone ?? this.phone,
      gstin: gstin ?? this.gstin,
      challanPrefix: challanPrefix ?? this.challanPrefix,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt,
      userCount: userCount,
      activeUserCount: activeUserCount,
      superuserCount: superuserCount,
      todayLogCount: todayLogCount,
      todaySales: todaySales,
      ownerName: ownerName ?? this.ownerName,
      monthSales: monthSales,
      monthLoadCount: monthLoadCount,
      monthExpenses: monthExpenses,
      monthExpenseCategories: monthExpenseCategories,
    );
  }
}

String _str(Object? value) => value is String ? value : '';

int? _int(Object? value) => value is num ? value.toInt() : null;

double? _double(Object? value) => value is num ? value.toDouble() : null;

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;
