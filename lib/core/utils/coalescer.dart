import 'dart:async';
import 'dart:ui' show VoidCallback;

/// Turns a burst of triggers into ONE action.
///
/// The first [trigger] opens a window of length [window]; every further
/// trigger inside it is absorbed; when the window closes [onFire] runs once.
/// A trigger after that opens a new window.
///
/// It is a fixed window rather than a debounce on purpose: a debounce that is
/// pushed back by every new trigger could be starved forever by a steady
/// stream, whereas this fires at most [window] after the first trigger.
///
/// Used to turn the several change notifications one user action can cause
/// (a save notifies, then a payment re-read notifies again, ...) into a single
/// background refresh.
class Coalescer {
  Coalescer({required this.window, required this.onFire});

  final Duration window;
  final VoidCallback onFire;

  Timer? _timer;

  /// True while a window is open (a fire is scheduled).
  bool get isPending => _timer != null;

  void trigger() {
    _timer ??= Timer(window, () {
      _timer = null;
      onFire();
    });
  }

  /// Cancels a scheduled fire. Safe to call more than once.
  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
