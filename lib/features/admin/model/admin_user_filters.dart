import '../../auth/model/auth_session.dart';
import 'admin_quarry.dart';
import 'admin_user.dart';

/// Role filter pills on the admin Users tab.
enum AdminRoleFilter {
  all('All', null),
  admin('Admin', AppRole.admin),
  manager('Manager', AppRole.superuser),
  observer('Observer', AppRole.user);

  const AdminRoleFilter(this.label, this.role);

  final String label;
  final AppRole? role;
}

/// Pure search, filter and label logic for the admin user screens, so it is
/// unit-testable without a widget.
abstract final class AdminUserFilters {
  /// The role's display name: Admin, Manager (`superuser`, can write) or
  /// Observer (`user`, read-only). Same as [AppRole.label] everywhere.
  static String roleLabel(AppRole role) => role.label;

  /// "+91 98470 12345" for a stored 10-digit number; anything else unchanged.
  static String displayPhone(String phone) {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.length != 10) return phone;
    return '+91 ${digits.substring(0, 5)} ${digits.substring(5)}';
  }

  /// True when [user] holds [role] anywhere: Admin is account-wide, Manager
  /// and Observer match a role in any of their quarries.
  static bool hasRole(AdminUser user, AppRole role) {
    if (role == AppRole.admin || user.role == AppRole.admin) {
      return user.role == role;
    }
    final list = user.memberships;
    if (list.isEmpty) return user.role == role;
    return list.any((m) => m.role == role);
  }

  static int count(List<AdminUser> users, AdminRoleFilter filter) =>
      filter.role == null
      ? users.length
      : users.where((u) => hasRole(u, filter.role!)).length;

  /// Users matching [filter] and [query] (name, phone or role), in order.
  static List<AdminUser> apply(
    List<AdminUser> users, {
    required AdminRoleFilter filter,
    required String query,
  }) {
    final q = query.trim().toLowerCase();
    final digits = q.replaceAll(RegExp(r'\D'), '');
    return users.where((u) {
      if (filter.role != null && !hasRole(u, filter.role!)) return false;
      if (q.isEmpty) return true;
      return u.name.toLowerCase().contains(q) ||
          roleLabel(u.highestRole).toLowerCase().contains(q) ||
          (u.quarryName ?? '').toLowerCase().contains(q) ||
          u.memberships.any(
            (m) => (m.quarryName ?? '').toLowerCase().contains(q),
          ) ||
          (digits.isNotEmpty && u.phone.contains(digits));
    }).toList();
  }

  /// The assigned-quarry line on a user card: an admin covers every quarry;
  /// anyone else lists theirs, "A", "A · B" or "A +2 more".
  static String quarryLine(AdminUser user, List<AdminQuarry> quarries) {
    if (user.role == AppRole.admin) {
      final n = quarries.length;
      return n == 1 ? 'All quarries' : 'All $n Quarries';
    }
    final names = user.memberships
        .map(
          (m) =>
              m.quarryName ??
              quarries.where((q) => q.id == m.quarryId).firstOrNull?.name ??
              '',
        )
        .where((name) => name.isNotEmpty)
        .toList();
    if (names.isEmpty) {
      final name =
          user.quarryName ??
          quarries.where((q) => q.id == user.quarryId).firstOrNull?.name;
      return (name == null || name.isEmpty) ? 'No quarry' : name;
    }
    if (names.length == 1) return names.first;
    if (names.length == 2) return '${names[0]} · ${names[1]}';
    return '${names.first} +${names.length - 1} more';
  }
}
