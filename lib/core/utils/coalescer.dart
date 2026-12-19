import 'dart:async';
import 'dart:ui' show VoidCallback;

/// Coalesces a burst of triggers into a single call after [window].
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

  /// Cancels a scheduled fire without preventing future [trigger] calls.
  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  /// Cancels a scheduled fire. Safe to call more than once.
  void dispose() => cancel();
}
