import '../../../core/data/quarry_data_source.dart';

typedef DataSourceBuilder = QuarryDataSource Function(AuthSession session);

enum AppRole {
  admin('admin'),
  superuser('superuser'),
  user('user');

  const AppRole(this.value);

  final String value;

  static AppRole? fromValue(String? value) {
    for (final role in AppRole.values) {
      if (role.value == value) return role;
    }
    return null;
  }
}

/// Authenticated user session read from `profiles`.
class AuthSession {
  const AuthSession({
    required this.userId,
    required this.name,
    required this.phone,
    required this.role,
    this.quarryId,
    this.quarryName,
    this.quarryAddress = '',
    this.quarryPhone = '',
    this.quarryGstin = '',
  });

  final String userId;
  final String name;
  final String phone;
  final AppRole role;

  /// Null for [AppRole.admin]. Always non-null for superuser/user — enforced
  /// by a check constraint on `profiles` server-side.
  final String? quarryId;
  final String? quarryName;
  final String quarryAddress;
  final String quarryPhone;
  final String quarryGstin;

  bool get isAdmin => role == AppRole.admin;
  bool get canWrite => role == AppRole.superuser;

  AuthSession copyWith({
    String? quarryName,
    String? quarryAddress,
    String? quarryPhone,
    String? quarryGstin,
  }) => AuthSession(
    userId: userId,
    name: name,
    phone: phone,
    role: role,
    quarryId: quarryId,
    quarryName: quarryName ?? this.quarryName,
    quarryAddress: quarryAddress ?? this.quarryAddress,
    quarryPhone: quarryPhone ?? this.quarryPhone,
    quarryGstin: quarryGstin ?? this.quarryGstin,
  );
}
