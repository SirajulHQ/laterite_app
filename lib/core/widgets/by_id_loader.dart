import 'package:flutter/material.dart';

import '../../features/loading/controller/quarry_controller.dart';
import '../../features/loading/controller/repository_provider.dart';
import '../utils/coalescer.dart';
import '../utils/error_helper.dart';
import '../utils/toastification_helper.dart';
import 'app_widgets.dart';

/// Reads one record by id from the server for a detail screen.
typedef ByIdFetch<T> = Future<T?> Function(QuarryRepository repository);

/// Builds the screen for a loaded record. [handle] gives the screen the two
/// things it must route through the loader: pull-to-refresh and "I am about to
/// delete this and close".
typedef ByIdBuilder<T> =
    Widget Function(BuildContext context, T value, ByIdHandle handle);

/// What a detail screen can ask of its [ByIdLoader].
abstract class ByIdHandle {
  /// Pull-to-refresh: reloads the repository's masters (names, trucks,
  /// products), then re-reads the record. Keeps what is on screen on a failure
  /// and shows ONE toast; the first thing that fails ends the refresh. Pass it
  /// straight to a `RefreshIndicator`.
  Future<void> refresh();

  /// Runs [action], which deletes this record, with the page marked as
  /// closing. Call it BEFORE the repository so the notification the delete
  /// causes cannot start a reload that finds the record gone and flashes
  /// "no longer exists" for a moment before the page pops. If [action] throws,
  /// the page is live again (and re-reads the record), and the error is
  /// rethrown for the caller to report. On success the caller pops the page.
  Future<R> closeAfter<R>(Future<R> Function() action);
}

/// A detail screen's record, read by id from the server, with the four states
/// every such screen needs:
///
///  * loading: an app bar with [title] and a centred progress indicator;
///  * error: the message and a Retry button;
///  * not found: [notFoundMessage] and a Back button, never a blank page;
///  * data: whatever [builder] draws.
///
/// If [initial] is given (a row the caller already holds, such as the one a
/// load was just created as) the screen starts in the data state at once and
/// still re-reads the record by id straight away.
///
/// After that the record stays current without the screen doing anything:
///
///  * the loader listens to the repository, which notifies after every write
///    and restore, and re-reads the record once a second at most (a burst of
///    notifications is one read, through [Coalescer]);
///  * that reload is quiet. The old data stays on screen while it runs, and if
///    it fails nothing changes and nobody is told;
///  * if it finds the record gone (deleted on another device) the screen
///    switches to not found, also without a toast;
///  * the latest request wins: a reply that belongs to an older request is
///    thrown away, whatever order the replies arrive in.
///
/// The loader depends on the repository scope, so [builder] runs again when the
/// repository's masters change (a renamed customer, say), without a re-read.
class ByIdLoader<T> extends StatefulWidget {
  const ByIdLoader({
    super.key,
    required this.title,
    required this.notFoundMessage,
    required this.fetch,
    required this.builder,
    this.initial,
    this.equals,
    this.notFoundDetail =
        'It may have been deleted. Go back to see the '
        'current list.',
  });

  /// App bar title for the loading, error and not-found states.
  final String title;

  /// Headline of the not-found state, such as "This load no longer exists".
  final String notFoundMessage;

  /// Second line of the not-found state.
  final String notFoundDetail;

  final ByIdFetch<T> fetch;
  final ByIdBuilder<T> builder;

  /// A row already known to the caller, shown immediately.
  final T? initial;

  /// When given, a reload that returns a record equal to the one on screen
  /// changes nothing (no rebuild). Useful where rebuilding is costly.
  final bool Function(T a, T b)? equals;

  @override
  State<ByIdLoader<T>> createState() => _ByIdLoaderState<T>();
}

enum _Phase { loading, data, error, notFound }

class _ByIdLoaderState<T> extends State<ByIdLoader<T>> implements ByIdHandle {
  /// How long a burst of repository notifications is gathered into one reload.
  static const _repoChangeWindow = Duration(seconds: 1);

  _Phase _phase = _Phase.loading;
  T? _value;
  Object? _error;

  /// Bumped by every read (and by [closeAfter]); a reply whose number is no
  /// longer the latest is stale and is discarded.
  int _seq = 0;

  /// True from the moment the page starts deleting its record until it pops.
  bool _closing = false;

  QuarryRepository? _repository;
  late final Coalescer _reloadOnChange = Coalescer(
    window: _repoChangeWindow,
    onFire: _reloadQuietly,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reading, not depending: build() depends on the scope, which makes this
    // run again for every notification. Notifications are handled by the
    // listener (through the coalescer); only the first call, or a different
    // repository (a new session), reads straight away.
    final repo = RepositoryScope.read(context);
    if (identical(repo, _repository)) return;
    _repository?.removeListener(_onRepositoryChanged);
    _repository = repo..addListener(_onRepositoryChanged);

    final initial = widget.initial;
    if (initial != null) {
      _phase = _Phase.data;
      _value = initial;
      _load(quiet: true);
    } else {
      _load(quiet: false);
    }
  }

  @override
  void dispose() {
    _reloadOnChange.dispose();
    _repository?.removeListener(_onRepositoryChanged);
    super.dispose();
  }

  void _onRepositoryChanged() {
    if (_closing) return;
    _reloadOnChange.trigger();
  }

  void _reloadQuietly() {
    if (!mounted || _closing) return;
    _load(quiet: true);
  }

  /// Reads the record. Returns the error if the read failed (null on success,
  /// on not-found, or if a newer read has taken over), so a pull-to-refresh
  /// can tell the user while the quiet reloads ignore it.
  ///
  /// A [quiet] read leaves the screen alone unless it learns something:
  /// success shows the record, not-found shows not-found, and a failure
  /// changes nothing. A foreground read shows the loading state first and the
  /// error state if it fails.
  Future<Object?> _load({required bool quiet}) async {
    final seq = ++_seq;
    final repo = _repository!;
    if (!quiet && _phase != _Phase.loading) {
      setState(() {
        _phase = _Phase.loading;
        _error = null;
      });
    }
    try {
      final value = await widget.fetch(repo);
      if (!mounted || seq != _seq || _closing) return null;
      if (value == null) {
        if (_phase != _Phase.notFound) {
          setState(() {
            _phase = _Phase.notFound;
            _value = null;
          });
        }
        return null;
      }
      final current = _value;
      final same =
          _phase == _Phase.data &&
          current != null &&
          (widget.equals?.call(current, value) ?? false);
      if (!same) {
        setState(() {
          _phase = _Phase.data;
          _value = value;
          _error = null;
        });
      }
      return null;
    } catch (error) {
      if (!mounted || seq != _seq || _closing) return null;
      if (!quiet) {
        setState(() {
          _phase = _Phase.error;
          _error = error;
        });
      }
      return error;
    }
  }

  @override
  Future<void> refresh() async {
    try {
      await _repository!.refresh();
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
      return;
    }
    final error = await _load(quiet: true);
    if (error != null && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  @override
  Future<R> closeAfter<R>(Future<R> Function() action) async {
    _closing = true;
    _seq++; // whatever read is in flight is now stale
    _reloadOnChange.dispose(); // and no window stays open
    try {
      return await action();
    } catch (_) {
      if (mounted) {
        _closing = false;
        _load(quiet: true);
      }
      rethrow;
    }
  }

  Widget _stateScaffold(Widget body) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: body,
  );

  @override
  Widget build(BuildContext context) {
    // Depend on the scope so a change to the masters redraws the screen.
    RepositoryScope.of(context);

    switch (_phase) {
      case _Phase.loading:
        return _stateScaffold(const Center(child: CircularProgressIndicator()));
      case _Phase.error:
        return _stateScaffold(
          Center(
            child: EmptyState(
              icon: Icons.error_outline,
              title: 'Could not load',
              message: friendlyErrorMessage(_error!),
              action: ElevatedButton(
                onPressed: () => _load(quiet: false),
                child: const Text('Retry'),
              ),
            ),
          ),
        );
      case _Phase.notFound:
        return _stateScaffold(
          Center(
            child: EmptyState(
              icon: Icons.search_off,
              title: widget.notFoundMessage,
              message: widget.notFoundDetail,
              action: ElevatedButton(
                onPressed: () => Navigator.maybePop(context),
                child: const Text('Back'),
              ),
            ),
          ),
        );
      case _Phase.data:
        return widget.builder(context, _value as T, this);
    }
  }
}
