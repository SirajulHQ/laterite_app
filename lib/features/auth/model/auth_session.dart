import '../../../core/data/quarry_data_source.dart';

/// Builds the [QuarryDataSource] a freshly signed-in session should use.
///
/// Lives here (rather than next to the widget that first needed it) because
/// anywhere the app has to route back to the login flow — most directly
/// `AuthScope.dataSourceBuilderOf`, used when logging out from deep inside
/// the authenticated UI — needs this type without depending on a view file.
typedef DataSourceBuilder = QuarryDataSource Function(AuthSession session);

/// Platform roles, matching `public.app_role` in the database exactly
/// (`admin`, `superuser`, `user`) — see docs/backend.md §2.
///
///   admin     : platform owner, no quarry, no access to operational data.
///   superuser : full read + write on their own quarry.
///   user      : read-only on their own quarry.
enum AppRole {
  admin('admin'),
  superuser('superuser'),
  user('user');

  const AppRole(this.value);

  /// The exact string stored in `profiles.role` and in the `user_role` JWT
  /// claim. Never derive this from a label or guess — always round-trip
  /// through [value]/[fromValue].
  final String value;

  static AppRole? fromValue(String? value) {
    for (final role in AppRole.values) {
      if (role.value == value) return role;
    }
    return null;
  }
}

/// The signed-in user, as read from their own `profiles` row — never from the
/// JWT's `user_role`/`quarry_id` claims, which can be up to the token's
/// lifetime stale. See [AuthController] for where this is built.
class AuthSession {
  const AuthSession({
    required this.userId,
    required this.name,
    required this.phone,
    required this.role,
    this.quarryId,
    this.quarryName,
  });

  final String userId;
  final String name;
  final String phone;
  final AppRole role;

  /// Null for [AppRole.admin]. Always non-null for superuser/user — enforced
  /// by a check constraint on `profiles` server-side.
  final String? quarryId;
  final String? quarryName;

  bool get isAdmin => role == AppRole.admin;
  bool get canWrite => role == AppRole.superuser;

  AuthSession copyWith({String? quarryName}) => AuthSession(
    userId: userId,
    name: name,
    phone: phone,
    role: role,
    quarryId: quarryId,
    quarryName: quarryName ?? this.quarryName,
  );
}
