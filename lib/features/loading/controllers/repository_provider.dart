import 'package:flutter/widgets.dart';

import 'quarry_repository.dart';

/// Exposes the [QuarryRepository] to the widget tree and rebuilds dependents
/// when it notifies. Access via `RepositoryScope.of(context)`.
class RepositoryScope extends InheritedNotifier<QuarryRepository> {
  const RepositoryScope({
    super.key,
    required QuarryRepository repository,
    required super.child,
  }) : super(notifier: repository);

  static QuarryRepository of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<RepositoryScope>();
    assert(scope != null, 'No RepositoryScope found in context');
    return scope!.notifier!;
  }

  /// Read without subscribing to rebuilds (for event handlers).
  static QuarryRepository read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<RepositoryScope>();
    assert(scope != null, 'No RepositoryScope found in context');
    return scope!.notifier!;
  }
}
