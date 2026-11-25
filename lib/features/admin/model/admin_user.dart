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
    this.createdAt,
    this.tempPassword,
  });

  final String id;
  final String name;
  final String phone;
  final AppRole role;
  final bool isActive;
  final String? quarryId;
  final DateTime? createdAt;
  final String? tempPassword;

  factory AdminUser.fromJson(Map<String, dynamic> json) {
    return AdminUser(
      id: _str(json['id']),
      name: _str(json['name']),
      phone: _str(json['phone']),
      role: AppRole.fromValue(json['role'] as String?) ?? AppRole.user,
      isActive: json['isActive'] == true,
      quarryId: json['quarryId'] as String?,
      createdAt: json['createdAt'] is String
          ? DateTime.tryParse(json['createdAt'] as String)
          : null,
      tempPassword: json['tempPassword'] as String?,
    );
  }
}

String _str(Object? value) => value is String ? value : '';
