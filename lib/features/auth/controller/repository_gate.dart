import 'package:flutter/widgets.dart';

import '../../loading/controller/quarry_controller.dart';
import '../../loading/controller/repository_provider.dart';
import '../model/auth_session.dart';
import 'auth_controller.dart';

/// Sits between [AuthScope] and the rest of the app — above `MaterialApp`,
/// and therefore above its `Navigator` — and provides a [RepositoryScope]
/// built fresh for whichever session [AuthController] currently holds.
///
/// This has to live above the `Navigator`, not inside one of the routes it
/// manages. Every page pushed with `Navigator.push` becomes a new,
/// independent branch under the `Navigator`'s `Overlay` — a *sibling* of the
/// route that pushed it, not a descendant of that route's widget subtree.
/// A `RepositoryScope` provided by a widget that is itself one specific
/// route is therefore invisible to every page pushed on top of it. That is
/// the exact shape of "No RepositoryScope found in context": any screen
/// reached via `Navigator.push` from inside `MainNavigationPage` (Trucks,
/// Products, Payments, Expenses, Labour, Daily Report, every detail page)
/// crashed, while the four tabs switched via `IndexedStack` inside
/// `MainNavigationPage` itself did not. Living above the Navigator instead
/// means every route, at any depth, is a true descendant.
///
/// This still satisfies "a repository created per session and fully cleared
/// on logout": a new [QuarryRepository] is built in reaction to
/// [AuthController]'s `session` changing, and the previous one is disposed
/// on that same transition. Moving this widget only changes *where* the
/// resulting `RepositoryScope` sits in the tree, not when the repository
/// itself is created or torn down.
///
/// No `RepositoryScope` is provided at all while signed out, or signed in as
/// an admin (who has no quarry) — [widget.child] is returned unwrapped.
/// Nothing on those paths (`LoginPage`, `SplashPage`, `AdminShellPage`) ever
/// reads one.
class RepositoryGate extends StatefulWidget {
  const RepositoryGate({
    super.key,
    required this.authController,
    required this.dataSourceBuilder,
    required this.child,
  });

  final AuthController authController;
  final DataSourceBuilder dataSourceBuilder;
  final Widget child;

  @override
  State<RepositoryGate> createState() => _RepositoryGateState();
}

class _RepositoryGateState extends State<RepositoryGate> {
  QuarryRepository? _repository;
  String? _activeUserId;
  bool _activeCanWrite = false;

  @override
  void initState() {
    super.initState();
    widget.authController.addListener(_onAuthChanged);
    _onAuthChanged();
  }

  void _onAuthChanged() {
    final session = widget.authController.session;

    if (session == null || session.role == AppRole.admin) {
      _retire();
      return;
    }

    // Already serving this exact session with the same write permission —
    // e.g. some other listener's notifyListeners() fired without the
    // session itself changing. A role change on the *same* user id (a
    // refresh or re-login after an admin promotes/demotes them) must still
    // rebuild: a stale `canWrite` baked into the old repository would
    // otherwise linger for the rest of that session.
    if (_activeUserId == session.userId &&
        _activeCanWrite == session.canWrite) {
      return;
    }

    final previous = _repository;
    final repository = QuarryRepository(
      widget.dataSourceBuilder(session),
      canWrite: session.canWrite,
    );
    setState(() {
      _repository = repository;
      _activeUserId = session.userId;
      _activeCanWrite = session.canWrite;
    });
    // Not awaited: MainNavigationPage mounts immediately with empty lists
    // until this resolves, which every list screen already renders as an
    // empty state rather than a blank/loading gap.
    repository.init();
    previous?.dispose();
  }

  void _retire() {
    final previous = _repository;
    if (previous == null) return;
    setState(() {
      _repository = null;
      _activeUserId = null;
      _activeCanWrite = false;
    });
    previous.dispose();
  }

  @override
  void dispose() {
    widget.authController.removeListener(_onAuthChanged);
    _repository?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repository = _repository;
    if (repository == null) return widget.child;
    return RepositoryScope(repository: repository, child: widget.child);
  }
}
