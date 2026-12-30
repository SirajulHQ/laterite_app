import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/reports/model/daily_report.dart';
import 'package:quarry_manager/features/reports/model/product_report.dart';
import 'package:quarry_manager/features/reports/model/report_range.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Counts the report calls the repository makes, and can hold them in flight
/// behind a [gate] so two overlapping calls can be observed before either ends.
class _CountingDataSource extends LocalDataSource {
  _CountingDataSource(super.store);

  int dailyCalls = 0;
  int productCalls = 0;
  Completer<void>? gate;

  @override
  Future<DailyReport> readDailyReportRange(ReportRange range) async {
    dailyCalls++;
    if (gate != null) await gate!.future;
    return super.readDailyReportRange(range);
  }

  @override
  Future<ProductReport> readProductReportRange(ReportRange range) async {
    productCalls++;
    if (gate != null) await gate!.future;
    return super.readProductReportRange(range);
  }
}

void main() {
  late _CountingDataSource ds;
  late QuarryRepository repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ds = _CountingDataSource(await LocalStore.create());
    repo = QuarryRepository(ds, canWrite: true);
    await repo.init();
  });

  tearDown(() => repo.dispose());

  DateTime d(int y, int m, int day) => DateTime.utc(y, m, day);
  final validRange = ReportRange.custom(d(2026, 12, 1), d(2026, 12, 18));

  group('client-side validation', () {
    test('a reversed range throws without touching the data source', () async {
      final bad = ReportRange.custom(d(2026, 12, 31), d(2026, 12, 1));
      await expectLater(
        repo.fetchDailyReport(bad),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'The end date is before the start date',
          ),
        ),
      );
      expect(ds.dailyCalls, 0);
    });

    test('a too-long range throws without touching the data source', () async {
      final bad = ReportRange.custom(d(2026, 1, 1), d(2026, 2, 1));
      await expectLater(
        repo.fetchProductReport(bad),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'A report can cover at most 31 days',
          ),
        ),
      );
      expect(ds.productCalls, 0);
    });
  });

  group('in-flight de-duplication', () {
    test(
      'two identical concurrent daily calls make one data-source call',
      () async {
        final gate = Completer<void>();
        ds.gate = gate;

        final f1 = repo.fetchDailyReport(validRange);
        final f2 = repo.fetchDailyReport(validRange);
        expect(ds.dailyCalls, 1, reason: 'the second call joined the first');

        gate.complete();
        final results = await Future.wait([f1, f2]);
        expect(ds.dailyCalls, 1);
        expect(
          identical(results[0], results[1]),
          isTrue,
          reason: 'both callers get the one shared result',
        );
      },
    );

    test('different ranges make two data-source calls', () async {
      final gate = Completer<void>();
      ds.gate = gate;

      final f1 = repo.fetchDailyReport(validRange);
      final f2 = repo.fetchDailyReport(
        ReportRange.custom(d(2026, 11, 1), d(2026, 11, 18)),
      );
      expect(ds.dailyCalls, 2);

      gate.complete();
      await Future.wait([f1, f2]);
      expect(ds.dailyCalls, 2);
    });

    test('a completed call is not reused by a later identical call', () async {
      await repo.fetchDailyReport(validRange);
      expect(ds.dailyCalls, 1);
      await repo.fetchDailyReport(validRange);
      expect(ds.dailyCalls, 2, reason: 'reads are never cached');
    });

    test('product reads coalesce the same way', () async {
      final gate = Completer<void>();
      ds.gate = gate;

      final f1 = repo.fetchProductReport(validRange);
      final f2 = repo.fetchProductReport(validRange);
      expect(ds.productCalls, 1);

      gate.complete();
      await Future.wait([f1, f2]);
      expect(ds.productCalls, 1);
    });
  });
}
