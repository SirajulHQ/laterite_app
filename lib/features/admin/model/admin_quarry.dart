/// A quarry as the admin Edge Functions describe it.
///
/// Field naming is not consistent across the nine functions, and this is
/// read directly from their actual source rather than assumed:
/// `list-quarries` explicitly remaps its row to camelCase (`challanPrefix`,
/// `isActive`, `createdAt`) and adds the three counts; `create-quarry`,
/// `update-quarry` and `set-quarry-active` return the raw Postgrest row
/// instead (`challan_prefix`, `is_active`, `created_at`, no counts at all).
/// [fromJson] accepts either spelling per field so it works with whichever
/// of the four produced the map, and every field is read defensively —
/// missing, null, or wrong-typed never throws.
class AdminQuarry {
  const AdminQuarry({
    required this.id,
    required this.name,
    required this.address,
    required this.phone,
    required this.challanPrefix,
    required this.isActive,
    this.createdAt,
    this.userCount,
    this.activeUserCount,
    this.superuserCount,
  });

  final String id;
  final String name;
  final String address;
  final String phone;
  final String challanPrefix;
  final bool isActive;
  final DateTime? createdAt;

  /// Only present when this came from `list-quarries` — null when it came
  /// back from `create-quarry`/`update-quarry`/`set-quarry-active` instead,
  /// none of which compute the counts. Callers must not treat a null count
  /// as zero.
  final int? userCount;
  final int? activeUserCount;
  final int? superuserCount;

  factory AdminQuarry.fromJson(Map<String, dynamic> json) {
    return AdminQuarry(
      id: _str(json['id']),
      name: _str(json['name']),
      address: _str(json['address']),
      phone: _str(json['phone']),
      challanPrefix: _str(json['challanPrefix'] ?? json['challan_prefix']),
      isActive: (json['isActive'] ?? json['is_active']) == true,
      createdAt: _date(json['createdAt'] ?? json['created_at']),
      userCount: _int(json['userCount']),
      activeUserCount: _int(json['activeUserCount']),
      superuserCount: _int(json['superuserCount']),
    );
  }

  AdminQuarry copyWith({
    String? name,
    String? address,
    String? phone,
    String? challanPrefix,
    bool? isActive,
  }) {
    return AdminQuarry(
      id: id,
      name: name ?? this.name,
      address: address ?? this.address,
      phone: phone ?? this.phone,
      challanPrefix: challanPrefix ?? this.challanPrefix,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt,
      userCount: userCount,
      activeUserCount: activeUserCount,
      superuserCount: superuserCount,
    );
  }
}

String _str(Object? value) => value is String ? value : '';

int? _int(Object? value) => value is num ? value.toInt() : null;

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;
