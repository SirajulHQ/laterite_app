import 'package:flutter/widgets.dart';

import '../../../core/utils/toastification_helper.dart';
import 'auth_session.dart';
import '../controller/auth_scope.dart';

/// Role-based UI capability flags derived from [AuthSession].
class Permissions {
  const Permissions._({
    required this.canWrite,
    required this.isAdmin,
    required this.isReadOnly,
  });

  factory Permissions.fromSession(AuthSession? session) {
    final role = session?.role;
    return Permissions._(
      canWrite: role == AppRole.superuser,
      isAdmin: role == AppRole.admin,
      isReadOnly: role == AppRole.user,
    );
  }

  final bool canWrite;
  final bool isAdmin;
  final bool isReadOnly;

  static Permissions of(BuildContext context) =>
      Permissions.fromSession(AuthScope.of(context).session);
}

class PermissionDenied implements Exception {
  const PermissionDenied();

  @override
  String toString() => 'You have read-only access.';
}

/// Pops the route with a toast if the session does not have write access.
mixin ReadOnlyFormGuard<T extends StatefulWidget> on State<T> {
  bool _readOnlyGuardChecked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_readOnlyGuardChecked) return;
    _readOnlyGuardChecked = true;
    if (Permissions.of(context).canWrite) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.of(context).pop();
      ToastificationHelper.showError(context, 'Read-only access');
    });
  }
}

/// Pops the route with a toast if the session is not an admin.
mixin AdminOnlyGuard<T extends StatefulWidget> on State<T> {
  bool _adminGuardChecked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_adminGuardChecked) return;
    _adminGuardChecked = true;
    if (Permissions.of(context).isAdmin) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.of(context).pop();
      ToastificationHelper.showError(context, 'Admin access only');
    });
  }
}
