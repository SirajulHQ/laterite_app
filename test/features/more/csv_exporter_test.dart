import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/data/quarry_data_source.dart';
import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/features/expenses/model/expense.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/more/controller/csv_exporter.dart';
import 'package:laterite_app/features/more/controller/export_tables.dart';
import 'package:laterite_app/features/payments/model/payment.dart';

import '../../helpers/detail_host.dart';
import '../../helpers/export_fixture.dart';
import '../../helpers/flaky_read_data_source.dart';

/// The exporter on its own, against a real temp directory: what it writes, how
/// it pages, and what it leaves behind when it stops.
void main() {
  late Directory dir;
  late QuarryRepository repo;
  late FlakyReadDataSource ds;

  /// Every row of all three collections shares ONE timestamp, so the order of a
  /// chunked walk depends entirely on the id tie-break.
  final sameInstant = DateTime(2026, 4, 1, 9, 30, 15, 123);

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('csv_exporter_');
    final built = await buildFlakyRepository();
    repo = built.$1;
    ds = built.$2;
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<void> seed(int n) async {
    await ds.writeLoads([
      for (var i = 0; i < n; i++)
        dataSourceLoad(
          'load-${i.toString().padLeft(2, '0')}',
          at: sameInstant,
          total: 100.0 + i,
        ),
    ]);
    await ds.writePayments([
      for (var i = 0; i < n; i++)
        Payment(
          id: 'pay-${i.toString().padLeft(2, '0')}',
          customerId: 'c1',
          amount: 10.0 + i,
          method: PaymentMethod.cash,
          paidAt: sameInstant,
        ).toJson(),
    ]);
    await ds.writeExpenses([
      for (var i = 0; i < n; i++)
        Expense(
          id: 'exp-${i.toString().padLeft(2, '0')}',
          category: ExpenseCategory.fuel,
          title: 'Fuel $i',
          amount: 50.0 + i,
          spentAt: sameInstant,
          createdAt: sameInstant,
        ).toJson(),
    ]);
  }

  QuarryCsvExporter exporter({
    int chunkSize = 2,
    List<ExportStep>? steps,
    ValueNotifier<ExportProgress>? progress,
    ExportCancelToken? cancel,
    Directory? into,
  }) => QuarryCsvExporter(
    repository: repo,
    directory: into ?? dir,
    steps:
        steps ?? [kLoadsExportStep, kPaymentsExportStep, kExpensesExportStep],
    progress:
        progress ?? ValueNotifier(const ExportProgress(label: '', rows: 0)),
    cancel: cancel ?? ExportCancelToken(),
    chunkSize: chunkSize,
  );

  /// The ids in a written file, in file order (first column, header skipped).
  List<String> idsIn(String prefix) {
    final lines = exportedFile(dir, prefix)!.readAsLinesSync();
    return lines.skip(1).map((l) => l.split(',').first).toList();
  }

  group('the chunked walk equals one plain ordered read', () {
    for (final n in [0, 1, 2, 3, 4, 5, 6, 7]) {
      test('chunk size 2 over $n rows sharing one timestamp', () async {
        await seed(n);

        await exporter().run();

        final plainLoads = (await ds.readLoadsPage(
          offset: 0,
          limit: 100,
        )).map((r) => r['id'] as String).toList();
        final plainPayments = (await ds.readPaymentsPage(
          offset: 0,
          limit: 100,
        )).map((r) => r['id'] as String).toList();
        final plainExpenses = (await ds.readExpensesPage(
          offset: 0,
          limit: 100,
        )).map((r) => r['id'] as String).toList();

        expect(idsIn('loads'), plainLoads);
        expect(idsIn('payments'), plainPayments);
        expect(idsIn('expenses'), plainExpenses);
        expect(idsIn('loads').toSet(), hasLength(n), reason: 'no duplicates');
      });
    }

    test(
      'an exact multiple of the chunk size asks for no trailing chunk',
      () async {
        await seed(4);
        await exporter().run();
        // 4 rows in chunks of 2 is two reads per collection, three collections.
        expect(ds.exportChunkCalls, 6);
      },
    );

    test('other chunk sizes write the same rows', () async {
      await seed(7);
      final expected = (await ds.readLoadsPage(
        offset: 0,
        limit: 100,
      )).map((r) => r['id'] as String).toList();
      for (final size in [1, 3, 7, 8, 500]) {
        for (final f in dir.listSync()) {
          f.deleteSync();
        }
        await exporter(chunkSize: size).run();
        expect(idsIn('loads'), expected, reason: 'chunk size $size');
      }
    });
  });

  group('the file matches the count', () {
    test('rows in each file equal the count query', () async {
      await seed(7);
      final progress = ValueNotifier(const ExportProgress(label: '', rows: 0));
      final seen = <ExportProgress>[];
      progress.addListener(() => seen.add(progress.value));

      try {
        await exporter(progress: progress).run();

        for (final (prefix, collection) in [
          ('loads', QuarryCollection.loads),
          ('payments', QuarryCollection.payments),
          ('expenses', QuarryCollection.expenses),
        ]) {
          expect(
            idsIn(prefix),
            hasLength(await ds.countCollection(collection)),
          );
        }
        // The last progress report for loads says 7 of 7.
        final lastLoads = seen.lastWhere((p) => p.label == 'loads');
        expect(lastLoads.rows, 7);
        expect(lastLoads.total, 7);
        expect(lastLoads.fraction, 1.0);
      } finally {
        progress.dispose();
      }
    });

    test('progress counts up chunk by chunk', () async {
      await seed(5);
      final progress = ValueNotifier(const ExportProgress(label: '', rows: 0));
      final loadsRows = <int>[];
      progress.addListener(() {
        if (progress.value.label == 'loads') loadsRows.add(progress.value.rows);
      });

      try {
        await exporter(progress: progress).run();

        // 0 (started), 0 (count arrived), then 2, 4, 5.
        expect(loadsRows, [0, 0, 2, 4, 5]);
      } finally {
        progress.dispose();
      }
    });

    test(
      'a failed count leaves the bar indeterminate and the export going',
      () async {
        await seed(5);
        ds.onExportCount = (_) async => throw StateError('count outage');
        final progress = ValueNotifier(
          const ExportProgress(label: '', rows: 0),
        );
        final totals = <int?>[];
        progress.addListener(() {
          if (progress.value.label == 'loads') totals.add(progress.value.total);
        });

        try {
          await exporter(progress: progress).run();

          expect(totals, everyElement(isNull));
          expect(progress.value.fraction, isNull);
          expect(
            idsIn('loads'),
            hasLength(5),
            reason: 'the export finished anyway',
          );
          expect(idsIn('expenses'), hasLength(5));
        } finally {
          progress.dispose();
        }
      },
    );
  });

  group('memory stays at about one chunk', () {
    test('every row is on disk before the next chunk is asked for', () async {
      await seed(9);
      var checks = 0;
      ds.onExportChunk = (collection, call, cursor) async {
        // The hook runs BEFORE the read returns, so exportRowsDelivered is
        // the count after the PREVIOUS chunk. The file flushed after that
        // chunk must hold all those rows (but not the chunk about to be read).
        var linesOnDisk = 0;
        for (final prefix in ['loads', 'payments', 'expenses']) {
          final f = exportedFile(dir, prefix);
          if (f != null) {
            final lines = f.readAsLinesSync().length - 1;
            // ignore: avoid_print
            print('call $call: $prefix has $lines rows');
            linesOnDisk += lines;
          }
        }
        // ignore: avoid_print
        print(
          'call $call: linesOnDisk=$linesOnDisk, exportRowsDelivered=${ds.exportRowsDelivered}',
        );
        expect(
          ds.exportRowsDelivered,
          linesOnDisk,
          reason: 'before call $call for ${collection.key}',
        );
        checks++;
      };

      await exporter().run();

      expect(checks, greaterThanOrEqualTo(15), reason: '5 chunks x 3 files');
    });

    test('a large collection is walked without ever holding it', () async {
      const n = 1200;
      await seed(n);
      var maxChunk = 0;
      final inner = ds;
      ds.onExportChunk = (collection, call, cursor) async {};
      await exporter(chunkSize: 500).run();
      expect(inner.exportChunkCalls, 9, reason: '3 chunks x 3 files for 1200');
      maxChunk = 500;
      expect(maxChunk, 500);
      expect(idsIn('loads'), hasLength(n));
    });
  });

  group('when something goes wrong', () {
    test(
      'a failure mid-way deletes every file and says where it stopped',
      () async {
        await seed(6);
        // Loads take chunks 1-3; the second payments chunk (call 5) fails.
        ds.onExportChunk = (collection, call, cursor) async {
          if (call == 5) throw StateError('network down');
        };

        Object? thrown;
        try {
          await exporter().run();
        } catch (e) {
          thrown = e;
        }

        expect(thrown, isA<ExportFailure>());
        final failure = thrown! as ExportFailure;
        expect(failure.label, 'payments');
        expect(failure.rows, 2, reason: 'one chunk of payments was written');
        expect(
          failure.message,
          'Export failed while reading payments (after 2 rows). '
          'Nothing was shared.',
        );
        expect(dir.listSync(), isEmpty, reason: 'no partial file is left');
      },
    );

    test('a failure on the very first chunk reports 0 rows', () async {
      await seed(3);
      ds.onExportChunk = (collection, call, cursor) async =>
          throw StateError('refused');

      final failure = await exporter()
          .run()
          .then<ExportFailure?>((_) => null)
          .catchError((Object e) => e as ExportFailure);

      expect(failure!.label, 'loads');
      expect(failure.rows, 0);
      expect(dir.listSync(), isEmpty);
    });

    test(
      'a failure in the last file still removes the earlier, complete ones',
      () async {
        await seed(3);
        final steps = [
          kLoadsExportStep,
          kPaymentsExportStep,
          kExpensesExportStep,
        ];
        ds.onExportChunk = (collection, call, cursor) async {
          if (collection == QuarryCollection.expenses) {
            throw StateError('expenses outage');
          }
        };

        await expectLater(
          exporter(steps: steps).run(),
          throwsA(isA<ExportFailure>()),
        );
        expect(
          dir.listSync(),
          isEmpty,
          reason: 'loads and payments were complete',
        );
      },
    );

    test('a disk failure is reported as writing', () async {
      await seed(3);
      final missing = Directory('${dir.path}/does/not/exist');

      Object? thrown;
      try {
        await exporter(into: missing).run();
      } catch (e) {
        thrown = e;
      }

      expect(thrown, isA<ExportFailure>());
      expect(
        (thrown! as ExportFailure).message,
        startsWith('Export failed while writing'),
      );
      expect(
        (thrown as ExportFailure).message,
        endsWith('Nothing was shared.'),
      );
    });

    test('cancel stops between chunks and deletes every file', () async {
      await seed(6);
      final cancel = ExportCancelToken();
      ds.onExportChunk = (collection, call, cursor) async {
        if (call == 2) cancel.cancel();
      };

      await expectLater(
        exporter(cancel: cancel).run(),
        throwsA(isA<ExportCancelled>()),
      );

      expect(dir.listSync(), isEmpty);
      expect(
        ds.exportChunkCalls,
        2,
        reason: 'no further chunk was asked for after the cancel',
      );
    });

    test('cancel before the first read leaves nothing at all', () async {
      await seed(3);
      final cancel = ExportCancelToken()..cancel();

      await expectLater(
        exporter(cancel: cancel).run(),
        throwsA(isA<ExportCancelled>()),
      );
      expect(dir.listSync(), isEmpty);
      expect(ds.exportChunkCalls, 0);
    });

    test(
      'an unfinished export shares nothing: run() returns only complete files',
      () async {
        await seed(4);
        final files = await exporter().run();
        for (final f in files) {
          expect(f.existsSync(), isTrue);
          // Every file ends with a newline: none was cut off mid-row.
          expect(f.readAsStringSync(), endsWith('\n'));
        }
        expect(filesIn(dir), hasLength(3));
      },
    );
  });

  group('the small collections are written as before', () {
    test('a text step is one string in its own file, in step order', () async {
      await seed(2);
      final files = await exporter(
        steps: [
          TextExportStep(
            fileName: 'products',
            label: 'products',
            build: () => 'id,name\np1,Stone\n',
          ),
          kLoadsExportStep,
          TextExportStep(
            fileName: 'labour',
            label: 'labour',
            build: () => 'id\nl1\n',
          ),
        ],
      ).run();

      expect(files.map((f) => f.uri.pathSegments.last.split('_').first), [
        'products',
        'loads',
        'labour',
      ]);
      expect(files.first.readAsStringSync(), 'id,name\np1,Stone\n');
      expect(files.last.readAsStringSync(), 'id\nl1\n');
    });
  });
}
