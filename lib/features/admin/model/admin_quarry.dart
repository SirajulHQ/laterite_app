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
      todaySales: json['todaySales'] is num
          ? (json['todaySales'] as num).toDouble()
          : null,
    );
  }

  AdminQuarry copyWith({
    String? name,
    String? address,
    String? phone,
    String? gstin,
    String? challanPrefix,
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
    );
  }
}

String _str(Object? value) => value is String ? value : '';

int? _int(Object? value) => value is num ? value.toInt() : null;

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;
