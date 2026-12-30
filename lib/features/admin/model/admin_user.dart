import '../../auth/model/auth_session.dart';

/// One quarry a user belongs to, with their role there (`quarry_members`).
class AdminMembership {
  const AdminMembership({
    required this.quarryId,
    required this.role,
    this.quarryName,
    this.quarryActive = true,
  });

  final String quarryId;
  final String? quarryName;

  /// [AppRole.superuser] (Manager) or [AppRole.user] (Observer).
  final AppRole role;
  final bool quarryActive;

  static AdminMembership? fromJson(Map<String, dynamic> json) {
    final quarryId = json['quarryId'];
    final role = AppRole.fromValue(json['role'] as String?);
    if (quarryId is! String || quarryId.isEmpty) return null;
    if (role == null || role == AppRole.admin) return null;
    return AdminMembership(
      quarryId: quarryId,
      role: role,
      quarryName: json['quarryName'] is String
          ? json['quarryName'] as String
          : null,
      quarryActive: json['quarryActive'] != false,
    );
  }
}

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
    List<AdminMembership> memberships = const [],
  }) : _memberships = memberships;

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

  final List<AdminMembership> _memberships;

  /// Every quarry this user belongs to, home quarry first. Falls back to the
  /// single [quarryId] when the server did not send a list (before 0057).
  List<AdminMembership> get memberships {
    if (_memberships.isNotEmpty || role == AppRole.admin) return _memberships;
    final id = quarryId;
    if (id == null || id.isEmpty) return const [];
    return [AdminMembership(quarryId: id, quarryName: quarryName, role: role)];
  }

  /// The role shown on the user card: Admin, else Manager if they manage any
  /// of their quarries, else Observer.
  AppRole get highestRole {
    if (role == AppRole.admin) return AppRole.admin;
    final list = memberships;
    if (list.isEmpty) return role;
    return list.any((m) => m.role == AppRole.superuser)
        ? AppRole.superuser
        : AppRole.user;
  }

  /// This user's role in [quarryId], or null when they are not a member.
  AppRole? roleIn(String quarryId) {
    for (final m in memberships) {
      if (m.quarryId == quarryId) return m.role;
    }
    return null;
  }

  factory AdminUser.fromJson(Map<String, dynamic> json) {
    final rawMemberships = json['memberships'];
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
      memberships: [
        if (rawMemberships is List)
          for (final m in rawMemberships)
            if (m is Map)
              ?AdminMembership.fromJson(Map<String, dynamic>.from(m)),
      ],
    );
  }

  AdminUser copyWith({
    String? name,
    AppRole? role,
    bool? isActive,
    String? quarryId,
    String? quarryName,
    List<AdminMembership>? memberships,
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
    memberships: memberships ?? _memberships,
  );
}

String _str(Object? value) => value is String ? value : '';

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;
