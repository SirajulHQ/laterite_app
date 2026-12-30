import '../../../core/data/quarry_data_source.dart';

typedef DataSourceBuilder = QuarryDataSource Function(AuthSession session);

enum AppRole {
  admin('admin'),
  superuser('superuser'),
  user('user');

  const AppRole(this.value);

  /// Stored in `profiles.role` and the JWT claim. Never shown to people.
  final String value;

  /// The one name the app shows for this role, on every screen.
  String get label => switch (this) {
    AppRole.admin => 'Admin',
    AppRole.superuser => 'Manager',
    AppRole.user => 'Observer',
  };

  static AppRole? fromValue(String? value) {
    for (final role in AppRole.values) {
      if (role.value == value) return role;
    }
    return null;
  }
}

/// One quarry a user belongs to, with their role there (`quarry_members`).
class QuarryMembership {
  const QuarryMembership({
    required this.quarryId,
    required this.name,
    required this.role,
    this.address = '',
    this.phone = '',
    this.gstin = '',
  });

  /// Reads a `quarry_members` row with its embedded `quarries(...)`. Returns
  /// null for a row the app cannot use: an unknown role, or a quarry that is
  /// not visible (RLS hides deactivated quarries) or is switched off.
  static QuarryMembership? fromRow(Map<String, dynamic> row) {
    final role = AppRole.fromValue(row['role'] as String?);
    final quarryId = row['quarry_id'] as String?;
    final quarryValue = row['quarries'];
    if (role == null || role == AppRole.admin || quarryId == null) return null;
    if (quarryValue is! Map) return null;
    final quarry = Map<String, dynamic>.from(quarryValue);
    if (quarry['is_active'] == false) return null;
    return QuarryMembership(
      quarryId: quarryId,
      name: quarry['name'] as String? ?? '',
      role: role,
      address: quarry['address'] as String? ?? '',
      phone: quarry['phone'] as String? ?? '',
      gstin: quarry['gstin'] as String? ?? '',
    );
  }

  final String quarryId;
  final String name;
  final AppRole role;
  final String address;
  final String phone;
  final String gstin;
}

/// Authenticated user session read from `profiles`.
///
/// A user can belong to several quarries ([memberships]); the quarry fields
/// and [role] describe the one currently selected. Switching quarries is
/// [withQuarry].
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
    this.memberships = const [],
  });

  factory AuthSession.fromProfile(Map<String, dynamic> profile) {
    final role = AppRole.fromValue(profile['role'] as String?);
    if (role == null) {
      throw const FormatException('Unknown profile role');
    }
    final quarryValue = profile['quarries'];
    final quarry = quarryValue is Map
        ? Map<String, dynamic>.from(quarryValue)
        : null;

    return AuthSession(
      userId: profile['id'] as String,
      name: profile['name'] as String? ?? '',
      phone: profile['phone'] as String? ?? '',
      role: role,
      quarryId: profile['quarry_id'] as String?,
      quarryName: quarry?['name'] as String?,
      quarryAddress: quarry?['address'] as String? ?? '',
      quarryPhone: quarry?['phone'] as String? ?? '',
      quarryGstin: quarry?['gstin'] as String? ?? '',
    );
  }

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

  /// Every active quarry this user belongs to. Empty for an admin, and for a
  /// session built straight from a profile ([AuthSession.fromProfile]).
  final List<QuarryMembership> memberships;

  /// True when there is another quarry to switch to.
  bool get hasMultipleQuarries => memberships.length > 1;

  /// The same session acting in [quarryId], with the role held there.
  /// Returns this session unchanged when [quarryId] is not a membership.
  AuthSession withQuarry(String quarryId) {
    for (final m in memberships) {
      if (m.quarryId != quarryId) continue;
      return AuthSession(
        userId: userId,
        name: name,
        phone: phone,
        role: m.role,
        quarryId: m.quarryId,
        quarryName: m.name,
        quarryAddress: m.address,
        quarryPhone: m.phone,
        quarryGstin: m.gstin,
        memberships: memberships,
      );
    }
    return this;
  }

  /// This session with [list] as its memberships (the selected quarry is
  /// unchanged).
  AuthSession withMemberships(List<QuarryMembership> list) => AuthSession(
    userId: userId,
    name: name,
    phone: phone,
    role: role,
    quarryId: quarryId,
    quarryName: quarryName,
    quarryAddress: quarryAddress,
    quarryPhone: quarryPhone,
    quarryGstin: quarryGstin,
    memberships: List.unmodifiable(list),
  );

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
    memberships: memberships,
  );
}
