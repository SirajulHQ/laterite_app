import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../core/data/quarry_data_source.dart';
import '../../../core/utils/csv_writer.dart';
import '../../loading/controller/quarry_controller.dart';
import 'export_tables.dart';

/// Rows asked of the server per request during an export.
const int kExportChunkSize = 500;

/// Where an export is up to, for the progress dialog.
class ExportProgress {
  const ExportProgress({
    required this.label,
    required this.rows,
    this.total,
    this.stepIndex = 0,
    this.stepCount = 0,
    this.countsRows = true,
  });

  /// The collection being written, as named to the user ("loads").
  final String label;

  /// Rows of that collection written so far.
  final int rows;

  /// How many rows that collection has, from a head-only count; null when the
  /// count is not (yet) known or could not be read, which makes the bar
  /// indeterminate.
  final int? total;

  /// Which file this is (0-based) of [stepCount].
  final int stepIndex;
  final int stepCount;

  /// False for a small collection written in one go, where a row count would
  /// only ever read "0 rows".
  final bool countsRows;

  /// 0..1 when [total] is known and positive, otherwise null.
  double? get fraction {
    final t = total;
    if (t == null || t <= 0) return null;
    return (rows / t).clamp(0.0, 1.0);
  }
}

/// A flag the progress dialog's Cancel button sets and the exporter checks
/// between chunks.
class ExportCancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

/// Thrown by [QuarryCsvExporter.run] when the user cancelled. The partial files
/// have already been deleted.
class ExportCancelled implements Exception {
  const ExportCancelled();
  @override
  String toString() => 'Export cancelled';
}

/// Thrown by [QuarryCsvExporter.run] when the export could not finish. The
/// partial files have already been deleted.
class ExportFailure implements Exception {
  const ExportFailure({
    required this.label,
    required this.rows,
    required this.cause,
  });

  /// The collection that was being read or written.
  final String label;

  /// Rows of that collection written before it failed.
  final int rows;

  final Object cause;

  /// What the user is told. One sentence that says what was being done, how far
  /// it got, and that nothing left the device.
  String get message {
    final verb = cause is FileSystemException ? 'writing' : 'reading';
    return 'Export failed while $verb $label (after $rows rows). '
        'Nothing was shared.';
  }

  @override
  String toString() => '$message ($cause)';
}

/// Writes the export's CSV files into [directory], one per step, and either
/// returns all of them complete or leaves no file behind.
///
/// Small collections (the [TextExportStep]s) are written as one string, as
/// before. Loads, payments and expenses (the [StreamExportStep]s) are read from
/// the server [chunkSize] rows at a time with keyset paging and written through
/// [File.openWrite]: the header, then each chunk, then close. A chunk is
/// flushed to disk before the next one is asked for, so at most one chunk is
/// in memory however large the collection is.
///
/// Any failure (network, auth, disk) and a cancel both close the open sink and
/// delete every file this run created before the exception leaves [run], so a
/// partial file can never reach the share sheet.
class QuarryCsvExporter {
  QuarryCsvExporter({
    required this.repository,
    required this.directory,
    required this.steps,
    required this.progress,
    required this.cancel,
    this.chunkSize = kExportChunkSize,
    String? stamp,
  }) : stamp = stamp ?? DateTime.now().millisecondsSinceEpoch.toString();

  final QuarryRepository repository;
  final Directory directory;
  final List<ExportStep> steps;
  final ValueNotifier<ExportProgress> progress;
  final ExportCancelToken cancel;
  final int chunkSize;
  final String stamp;

  /// Files created so far, partial or complete, so a failure can remove them.
  final List<File> _created = [];

  /// Writes every step in order. Returns the complete files, in step order.
  /// Throws [ExportCancelled] or [ExportFailure], with nothing left on disk.
  Future<List<File>> run() async {
    var current = steps.isEmpty ? '' : steps.first.label;
    var rows = 0;
    try {
      for (var i = 0; i < steps.length; i++) {
        _checkCancelled();
        final step = steps[i];
        current = step.label;
        rows = 0;
        final file = File('${directory.path}/${step.fileName}_$stamp.csv');
        _created.add(file);
        switch (step) {
          case TextExportStep():
            progress.value = ExportProgress(
              label: step.label,
              rows: 0,
              stepIndex: i,
              stepCount: steps.length,
              countsRows: false,
            );
            await file.writeAsString(step.build());
          case StreamExportStep():
            await _stream(step, file, i, (n) => rows = n);
        }
      }
      return List.unmodifiable(_created);
    } on ExportCancelled {
      await _deleteCreated();
      rethrow;
    } catch (error) {
      await _deleteCreated();
      throw ExportFailure(label: current, rows: rows, cause: error);
    }
  }

  void _checkCancelled() {
    if (cancel.isCancelled) throw const ExportCancelled();
  }

  Future<void> _stream(
    StreamExportStep step,
    File file,
    int index,
    void Function(int rowsWritten) onRows,
  ) async {
    int? total;
    void report(int rows) {
      onRows(rows);
      progress.value = ExportProgress(
        label: step.label,
        rows: rows,
        total: total,
        stepIndex: index,
        stepCount: steps.length,
      );
    }

    report(0);
    // The count only feeds the progress bar. If it cannot be read the bar is
    // indeterminate and the export carries on.
    try {
      total = await repository.countExportRows(step.collection);
      report(0);
    } catch (_) {
      total = null;
    }

    final sink = file.openWrite();
    try {
      sink.write(csvHeaderLine(step.headers));
      await sink.flush(); // Header on disk before the first chunk is asked for.
      var written = 0;
      ExportCursor? cursor;
      do {
        _checkCancelled();
        final chunk = await repository.fetchExportChunk(
          step.collection,
          cursor: cursor,
          limit: chunkSize,
        );
        for (final row in chunk.rows) {
          sink.write(csvRowLine(step.cells(row), columns: step.headers.length));
        }
        // On disk before the next chunk is requested: this is what keeps the
        // export at one chunk in memory.
        await sink.flush();
        written += chunk.rows.length;
        report(written);
        cursor = chunk.next;
      } while (cursor != null);
      await sink.close();
    } catch (_) {
      // Close quietly; the real error is the one to report.
      try {
        await sink.close();
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> _deleteCreated() async {
    for (final file in _created) {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {
        // Best effort, as the share cleanup is: a leftover temp file is never
        // worth a second error on top of the one being reported.
      }
    }
    _created.clear();
  }
}
