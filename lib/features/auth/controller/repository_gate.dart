import 'package:flutter/widgets.dart';

import '../../loading/controller/quarry_repository.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/auth_session.dart';
import 'auth_controller.dart';

/// Provides a session-scoped [RepositoryScope] above `MaterialApp`/`Navigator`
/// for non-admin signed-in users. A new repository is built whenever the user,
/// their write access or the selected quarry changes.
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
  String? _activeQuarryId;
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

    if (_activeUserId == session.userId &&
        _activeQuarryId == session.quarryId &&
        _activeCanWrite == session.canWrite) {
      return;
    }

    final previous = _repository;
    final repository = QuarryRepository(
      widget.dataSourceBuilder(session),
      canWrite: session.canWrite,
      dispatcherName: session.name,
    );
    setState(() {
      _repository = repository;
      _activeUserId = session.userId;
      _activeQuarryId = session.quarryId;
      _activeCanWrite = session.canWrite;
    });
    repository.init();
    previous?.dispose();
  }

  void _retire() {
    final previous = _repository;
    if (previous == null) return;
    setState(() {
      _repository = null;
      _activeUserId = null;
      _activeQuarryId = null;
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
