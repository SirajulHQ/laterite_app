import 'package:flutter/widgets.dart';

import 'auth_controller.dart';

/// Makes the app's one [AuthController] reachable via [BuildContext], in the
/// exact same shape as `RepositoryScope`
/// (lib/features/loading/controller/repository_provider.dart) — an
/// [InheritedNotifier] wrapping a [ChangeNotifier], with the same `of`/`read`
/// split.
class AuthScope extends InheritedNotifier<AuthController> {
  const AuthScope({
    super.key,
    required AuthController controller,
    required super.child,
  }) : super(notifier: controller);

  /// Subscribes to rebuilds on every `notifyListeners()` call.
  static AuthController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AuthScope>();
    assert(scope != null, 'No AuthScope found in context');
    return scope!.notifier!;
  }

  /// Read without subscribing to rebuilds (for event handlers).
  static AuthController read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AuthScope>();
    assert(scope != null, 'No AuthScope found in context');
    return scope!.notifier!;
  }
}
