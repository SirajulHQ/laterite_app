import 'dart:io';

import 'package:flutter/foundation.dart';

/// Measures what the repository reads at session start: requests, rows, time
/// and process memory. Exists to put numbers on Batch F Step 7 (stop loading
/// every load, payment and expense at startup) before and after.
///
/// Off unless the app is run with `--dart-define=STARTUP_PROBE=true`, and
/// never on in a release build. When off, [LoadProbe.measure] just runs the
/// read, so there is no cost and no log noise (tests included).
///
/// Run it in profile mode on a phone, for example:
/// `flutter run --profile --dart-define=STARTUP_PROBE=true`
/// and read the `[startup:...]` lines from the console.
class StartupProbe {
  StartupProbe._();

  /// Tests flip this to exercise the probe; the app only ever gets it from the
  /// compile-time flag.
  @visibleForTesting
  static bool enabled =
      !kReleaseMode && const bool.fromEnvironment('STARTUP_PROBE');

  /// Where lines go. Tests replace it to capture them.
  @visibleForTesting
  static void Function(String line) sink = debugPrint;

  static final Stopwatch _session = Stopwatch();
  static final Set<String> _marked = {};

  /// Starts the session clock (sign-in has just produced a repository). Marks
  /// reported by [mark] are measured from here.
  static void begin() {
    if (!enabled) return;
    _session
      ..reset()
      ..start(); 
    _marked.clear();
  }

  /// Logs the time since [begin] for [label], the first time only per session.
  /// Used for "first dashboard data on screen".
  static void mark(String label) {
    if (!enabled || !_session.isRunning || !_marked.add(label)) return;
    sink('[startup] $label at ${_session.elapsedMilliseconds} ms since begin');
  }

  /// A probe for one `_load()` run. [title] names it in the log (`init`,
  /// `reload`).
  static LoadProbe startLoad(String title) => LoadProbe._(title, enabled);

  /// Resident set size of this process in MB, or null where unavailable.
  static double? _rssMb() {
    try {
      return ProcessInfo.currentRss / (1024 * 1024);
    } catch (_) {
      return null;
    }
  }
}

/// One timed run of the repository's collection reads.
class LoadProbe {
  LoadProbe._(this._title, this._on) {
    if (_on) _wall.start();
  }

  final String _title;
  final bool _on;
  final Stopwatch _wall = Stopwatch();
  final List<_ReadRecord> _reads = [];

  /// Runs [read]. When the probe is on, records its duration, the row count
  /// from [rows] and how many HTTP requests it stands for ([requests], 2 for
  /// labour, which reads two tables).
  Future<T> measure<T>(
    String label,
    Future<T> Function() read, {
    int Function(T result)? rows,
    int requests = 1,
  }) async {
    if (!_on) return read();
    final watch = Stopwatch()..start();
    final result = await read();
    watch.stop();
    _reads.add(
      _ReadRecord(
        label: label,
        ms: watch.elapsedMilliseconds,
        rows: rows?.call(result) ?? 0,
        requests: requests,
      ),
    );
    return result;
  }

  /// Logs one line per read and a total line, including process memory.
  void finish() {
    if (!_on) return;
    _wall.stop();
    final sink = StartupProbe.sink;
    var requests = 0;
    var rows = 0;
    for (final r in _reads) {
      requests += r.requests;
      rows += r.rows;
      sink(
        '[startup:$_title] ${r.label}: ${r.rows} rows, ${r.ms} ms '
        '(${r.requests} request${r.requests == 1 ? '' : 's'})',
      );
    }
    final rss = StartupProbe._rssMb();
    sink(
      '[startup:$_title] TOTAL: $requests requests, $rows rows, '
      '${_wall.elapsedMilliseconds} ms wall'
      '${rss == null ? '' : ', rss ${rss.toStringAsFixed(1)} MB'}',
    );
  }
}

class _ReadRecord {
  const _ReadRecord({
    required this.label,
    required this.ms,
    required this.rows,
    required this.requests,
  });

  final String label;
  final int ms;
  final int rows;
  final int requests;
}
