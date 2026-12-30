import '../../auth/model/auth_session.dart';
import 'admin_quarry.dart';
import 'admin_user.dart';

/// Role filter pills on the admin Users tab.
enum AdminRoleFilter {
  all('All', null),
  admin('Admin', AppRole.admin),
  manager('Manager', AppRole.superuser),
  operator('Operator', AppRole.user);

  const AdminRoleFilter(this.label, this.role);

  final String label;
  final AppRole? role;
}

/// Pure search, filter and label logic for the admin user screens, so it is
/// unit-testable without a widget.
abstract final class AdminUserFilters {
  /// The admin console's names for the three roles. `superuser` writes, `user`
  /// is read-only.
  static String roleLabel(AppRole role) => switch (role) {
    AppRole.admin => 'Admin',
    AppRole.superuser => 'Manager',
    AppRole.user => 'Operator',
  };

  /// "+91 98470 12345" for a stored 10-digit number; anything else unchanged.
  static String displayPhone(String phone) {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.length != 10) return phone;
    return '+91 ${digits.substring(0, 5)} ${digits.substring(5)}';
  }

  static int count(List<AdminUser> users, AdminRoleFilter filter) =>
      filter.role == null
      ? users.length
      : users.where((u) => u.role == filter.role).length;

  /// Users matching [filter] and [query] (name, phone or role), in order.
  static List<AdminUser> apply(
    List<AdminUser> users, {
    required AdminRoleFilter filter,
    required String query,
  }) {
    final q = query.trim().toLowerCase();
    final digits = q.replaceAll(RegExp(r'\D'), '');
    return users.where((u) {
      if (filter.role != null && u.role != filter.role) return false;
      if (q.isEmpty) return true;
      return u.name.toLowerCase().contains(q) ||
          roleLabel(u.role).toLowerCase().contains(q) ||
          (u.quarryName ?? '').toLowerCase().contains(q) ||
          (digits.isNotEmpty && u.phone.contains(digits));
    }).toList();
  }

  /// The assigned-quarry line on a user card: an admin covers every quarry.
  static String quarryLine(AdminUser user, List<AdminQuarry> quarries) {
    if (user.role == AppRole.admin) {
      final n = quarries.length;
      return n == 1 ? 'All quarries' : 'All $n Quarries';
    }
    final name =
        user.quarryName ??
        quarries.where((q) => q.id == user.quarryId).firstOrNull?.name;
    return (name == null || name.isEmpty) ? 'No quarry' : name;
  }
}
