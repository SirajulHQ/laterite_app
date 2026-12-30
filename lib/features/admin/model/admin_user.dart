import '../../auth/model/auth_session.dart';

/// Quarry member record returned by the admin Edge Functions.
class AdminUser {
  const AdminUser({
    required this.id,
    required this.name,
    required this.phone,
    required this.role,
    required this.isActive,
    this.quarryId,
    this.quarryName,
    this.createdAt,
    this.lastSignInAt,
    this.monthEntries,
    this.tempPassword,
  });

  final String id;
  final String name;
  final String phone;
  final AppRole role;
  final bool isActive;
  final String? quarryId;

  /// Name of [quarryId], when `list-users` sent it.
  final String? quarryName;
  final DateTime? createdAt;

  /// Last successful sign-in, from Supabase Auth. Null if never or unknown.
  final DateTime? lastSignInAt;

  /// Loads + expenses this user entered this IST month. Null when unknown.
  final int? monthEntries;
  final String? tempPassword;

  factory AdminUser.fromJson(Map<String, dynamic> json) {
    return AdminUser(
      id: _str(json['id']),
      name: _str(json['name']),
      phone: _str(json['phone']),
      role: AppRole.fromValue(json['role'] as String?) ?? AppRole.user,
      isActive: json['isActive'] == true,
      quarryId: json['quarryId'] is String ? json['quarryId'] as String : null,
      quarryName: json['quarryName'] is String
          ? json['quarryName'] as String
          : null,
      createdAt: _date(json['createdAt']),
      lastSignInAt: _date(json['lastSignInAt']),
      monthEntries: json['monthEntries'] is num
          ? (json['monthEntries'] as num).toInt()
          : null,
      tempPassword: json['tempPassword'] as String?,
    );
  }

  AdminUser copyWith({
    String? name,
    AppRole? role,
    bool? isActive,
    String? quarryId,
    String? quarryName,
  }) => AdminUser(
    id: id,
    name: name ?? this.name,
    phone: phone,
    role: role ?? this.role,
    isActive: isActive ?? this.isActive,
    quarryId: quarryId ?? this.quarryId,
    quarryName: quarryName ?? this.quarryName,
    createdAt: createdAt,
    lastSignInAt: lastSignInAt,
    monthEntries: monthEntries,
  );
}

String _str(Object? value) => value is String ? value : '';

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;
