import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:laterite_app/core/data/local_data_source.dart';
import 'package:laterite_app/core/data/local_store.dart';
import 'package:laterite_app/core/utils/csv_writer.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/more/controller/csv_exporter.dart';
import 'package:laterite_app/features/more/controller/export_tables.dart';

import '../../helpers/export_fixture.dart';

/// The streamed export must write the same bytes `toCsv` always wrote: the same
/// header, the same cells, the same quoting. Compared against a copy of the old
/// column code (see export_fixture.dart) on rows with commas, quotes, newlines,
/// empty and null columns, a Padhaar row and a salary row.
void main() {
  late Directory dir;
  late LocalDataSource ds;
  late QuarryRepository repo;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('csv_format_');
    SharedPreferences.setMockInitialValues({});
    ds = LocalDataSource(await LocalStore.create());
    repo = QuarryRepository(ds, canWrite: true);
    await repo.init();
    await ds.writeLoads([for (final l in fixtureLoads) l.toJson()]);
    await ds.writePayments([for (final p in fixturePayments) p.toJson()]);
    await ds.writeExpenses([for (final e in fixtureExpenses) e.toJson()]);
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  /// Runs the three streamed steps with [chunkSize] and returns the file texts.
  Future<Map<String, String>> export({int chunkSize = 500}) async {
    final progress = ValueNotifier(const ExportProgress(label: '', rows: 0));
    try {
      final files = await QuarryCsvExporter(
        repository: repo,
        directory: dir,
        steps: [kLoadsExportStep, kPaymentsExportStep, kExpensesExportStep],
        progress: progress,
        cancel: ExportCancelToken(),
        chunkSize: chunkSize,
      ).run();
      return {
        for (final f in files)
          f.uri.pathSegments.last.split('_').first: f.readAsStringSync(),
      };
    } finally {
      progress.dispose();
    }
  }

  group('byte for byte', () {
    for (final chunkSize in [1, 2, 3, 500]) {
      test('loads, payments and expenses equal the old toCsv output '
          '(chunk size $chunkSize)', () async {
        final out = await export(chunkSize: chunkSize);

        // The fixtures are written newest first, which is the export's order.
        expect(out['loads'], oldLoadsCsv(fixtureLoads));
        expect(out['payments'], oldPaymentsCsv(fixturePayments));
        expect(out['expenses'], oldExpensesCsv(fixtureExpenses));
      });
    }

    test('the header lines are the old ones, written out', () async {
      final out = await export();

      expect(
        out['loads']!.split('\n').first,
        'id,challan_number,customer_id,truck_id,product_id,quantity,unit,rate,'
        'total_amount,payment_status,payment_method,paid_amount,loaded_at',
      );
      expect(
        out['payments']!.split('\n').first,
        'id,customer_id,load_id,amount,method,reference,notes,paid_at',
      );
      expect(
        out['expenses']!.split('\n').first,
        'id,category,title,amount,hours,hourly_rate,notes,spent_at,labour_id,'
        'ot_hours,quantity,rate',
      );
    });

    test('quoting, empty cells, Padhaar and salary rows, spelled out', () async {
      final out = await export();

      // A payment with a comma and quotes in the reference and a newline and
      // comma in the notes: quoted, quotes doubled, newline kept.
      expect(
        out['payments'],
        contains(
          'pay-3,c1,load-3,400.25,upi,"UPI, ref ""88213""",'
          '"first line\nsecond line, with comma",2026-04-03T09:31:00.000\n',
        ),
      );
      // A payment with no load and no text: empty cells, nothing quoted.
      expect(
        out['payments'],
        contains('pay-2,c2,,100.0,cash,,,2026-04-02T12:00:00.000\n'),
      );

      // The salary row carries the labour and the overtime.
      expect(
        out['expenses'],
        contains(
          'exp-3,salary,Ramesh Kumar,12300.0,0.0,120.0,"April, incl. OT",'
          '2026-04-03T18:00:00.000,lab1,2.5,,\n',
        ),
      );
      // The Padhaar row carries quantity and rate.
      expect(
        out['expenses'],
        contains(
          'exp-2,padhaar,Laterite blocks,1000.0,0.0,0.0,,'
          '2026-04-02T11:00:00.000,,0.0,5.0,200.0\n',
        ),
      );
      // A fuel row with null quantity and rate: two empty trailing cells.
      expect(
        out['expenses'],
        contains(
          'exp-1,fuel,"Diesel, ""premium""",750.5,0.0,0.0,"line one\nline two",'
          '2026-04-01T08:00:00.000,,0.0,,\n',
        ),
      );
      // A load whose challan number needs quoting.
      expect(
        out['loads'],
        contains('load-3,"LQ-2026-0003, ""rev""\nB",c1,t1,p1,12.5,cubicFeet,'),
      );
    });

    test('an empty collection is just the header line', () async {
      await ds.writeLoads(const []);
      final out = await export();
      expect(out['loads'], '${oldLoadsHeaders.join(',')}\n');
    });
  });

  group('csvHeaderLine and csvRowLine', () {
    test('together they write exactly what toCsv writes', () {
      const headers = ['id', 'notes', 'amount'];
      final rows = [
        ['1', 'plain', 5],
        ['2', 'with, comma', 6.5],
        ['3', 'with "quote"', null],
        ['4', 'line\nbreak', true],
      ];
      final streamed = StringBuffer(csvHeaderLine(headers));
      for (final r in rows) {
        streamed.write(csvRowLine(r, columns: headers.length));
      }
      expect(streamed.toString(), toCsv(headers, rows));
    });

    test('a row of the wrong width is refused in debug builds', () {
      expect(
        () => csvRowLine(['only one'], columns: 2),
        throwsA(isA<AssertionError>()),
      );
    });
  });
}
