import 'package:flutter/widgets.dart';

import '../../../core/utils/toastification_helper.dart';
import 'auth_session.dart';
import '../controller/auth_scope.dart';

/// The single place every screen asks "can I show a write control / am I
/// admin / am I read-only" — never `session?.role == AppRole.user` scattered
/// through the UI. Derived from [AuthSession]; a null session (signed out)
/// resolves to the same no-write state as a read-only one.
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

  /// Subscribes to rebuilds whenever the session changes (login, logout, or
  /// — should it ever happen mid-session — a role change), via [AuthScope].
  static Permissions of(BuildContext context) =>
      Permissions.fromSession(AuthScope.of(context).session);
}

/// Thrown by a [QuarryRepository] mutation when the session's role cannot
/// write. This is the second line of defence: RLS and the write RPCs already
/// refuse the same thing server-side (docs/backend.md §5–§6), but this stops
/// the request from leaving the device at all, and turns a UI gating mistake
/// into a caught, user-facing message instead of a raw Postgrest/RLS error.
class PermissionDenied implements Exception {
  const PermissionDenied();

  @override
  String toString() => 'You have read-only access.';
}

/// Mixed into every create/edit form page's `State`. Pops the page with a
/// "Read-only access" toast before the first frame if the session can't
/// write, so a read-only user can never actually sit on a form — not
/// because every entry point into it is hidden (they are, but that is a
/// separate, first line of defence; see the file-by-file audit), but
/// because the page itself refuses to stay open if somehow reached anyway
/// (a missed entry point, a deep link, system back/forward).
///
/// `Permissions.of` depends on an `InheritedWidget` ancestor that is not
/// guaranteed to be attached yet during `initState`, so the check runs from
/// `didChangeDependencies` instead, guarded by [_readOnlyGuardChecked] so it
/// only ever runs once per page even though `didChangeDependencies` can
/// fire again later.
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

/// Same shape as [ReadOnlyFormGuard], for every admin screen (phase 4).
/// Routing already only ever constructs these screens for an `admin`
/// session (`SplashPage`/`LoginPage` send superuser/user to
/// `MainNavigationPage` instead) — this is the second line of defence, the
/// same role a per-form guard plays everywhere else in the app: it pops
/// with a toast if somehow reached any other way (a missed call site, a
/// future bug in routing), rather than trust that the first line never
/// fails.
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
