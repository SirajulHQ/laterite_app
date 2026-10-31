import '../../auth/model/auth_session.dart';

/// A quarry member (superuser or user) as returned by `list-users`,
/// `create-user`, `change-user-role`, or `set-user-active`. Unlike
/// [AdminQuarry], every one of these functions returns the user object in
/// the same camelCase shape, so there is no either-spelling concern here —
/// but every field is still read defensively (missing/null/wrong-typed
/// never throws), since this is still untrusted network input.
///
/// `list-users` never returns an `admin` row (admin profiles have no
/// quarry), but [role] is parsed the same way `AuthSession` does rather than
/// assumed to exclude it, so a wrong value degrades to the least-privileged
/// reading instead of crashing.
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

  /// Only present in the response from `create-quarry`'s `firstUser` and
  /// `create-user`'s `user` — the two calls that just minted this account
  /// and need to echo the password back once. Null everywhere else
  /// (`list-users`, `change-user-role`, `set-user-active` never include
  /// it). Never held any longer than it takes to hand to
  /// `showCredentialsDialog` — see that function's own doc comment.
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
