import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:laterite_app/core/data/local_data_source.dart';
import 'package:laterite_app/core/data/local_store.dart';
import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/core/utils/formatters.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/loading/controller/quarry_repository.dart';
import 'package:laterite_app/features/products/model/product.dart';
import 'package:laterite_app/features/reports/model/daily_report.dart';
import 'package:laterite_app/features/reports/model/product_report.dart';
import 'package:laterite_app/features/reports/model/report_range.dart';
import 'package:laterite_app/features/reports/view/reports_page.dart';
import 'package:laterite_app/features/reports/widgets/report_day_tile.dart';

import '../../../helpers/fake_data_source.dart';

/// A [LocalDataSource] that records the ranges the Reports screen fetches and
/// can fail, gate or delay the daily read for state/stale tests.
class _RecordingDataSource extends LocalDataSource {
  _RecordingDataSource(super.store);

  final List<ReportRange> dailyRanges = [];
  final List<ReportRange> productRanges = [];
  int dailyCalls = 0;

  bool fail = false;
  String failError = 'boom';
  Completer<void>? gate;
  Duration? Function(int call)? dailyLatency;

  @override
  Future<DailyReport> readDailyReportRange(ReportRange range) async {
    final call = ++dailyCalls;
    if (fail) throw StateError(failError);
    dailyRanges.add(range);
    if (gate != null) await gate!.future;
    final delay = dailyLatency?.call(call);
    if (delay != null) await Future<void>.delayed(delay);
    return super.readDailyReportRange(range);
  }

  @override
  Future<ProductReport> readProductReportRange(ReportRange range) async {
    if (fail) throw StateError(failError);
    productRanges.add(range);
    if (gate != null) await gate!.future;
    return super.readProductReportRange(range);
  }
}

void main() {
  // A fixed instant: 06:00 UTC on 18 Dec 2026 = 11:30 IST the same day.
  DateTime clockNow() => DateTime.utc(2026, 12, 18, 6, 0);
  DateTime nowClock() => clockNow();

  Future<(QuarryRepository, _RecordingDataSource)> build() async {
    SharedPreferences.setMockInitialValues({});
    final ds = _RecordingDataSource(await LocalStore.create());
    final repo = QuarryRepository(ds, canWrite: true);
    await repo.init();
    return (repo, ds);
  }

  Future<void> addProduct(QuarryRepository repo, String id, String name) =>
      repo.saveProduct(
        Product(
          id: id,
          name: name,
          unit: MeasurementUnit.truckLoad,
          defaultRate: 100,
          createdAt: DateTime(2026, 1, 1),
        ),
      );

  Future<void> addLoad(
    QuarryRepository repo, {
    required String productId,
    required double total,
    required DateTime at,
    String unit = 'truckLoad',
  }) => repo.createLoad(
    customerId: 'c1',
    truckId: 't1',
    productId: productId,
    driverName: '',
    driverPhone: '',
    quantity: 1,
    unit: unit,
    rate: total,
    totalAmount: total,
    paymentStatus: PaymentStatus.credit,
    paymentMethod: PaymentMethod.cash,
    paidAmount: 0,
    loadedAt: at,
  );

  Future<void> pump(
    WidgetTester tester,
    QuarryRepository repo, {
    AppRole role = AppRole.superuser,
    ReportRangePick? picker,
  }) async {
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: role,
        child: ReportsPage(clock: nowClock, rangePicker: picker),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('default and preset fetches', () {
    testWidgets('defaults to today in IST', (tester) async {
      final (repo, ds) = await build();
      await pump(tester, repo);
      expect(
        ds.dailyRanges.single,
        ReportRange.preset(ReportPreset.today, now: clockNow()),
      );
      expect(
        ds.productRanges.single,
        ReportRange.preset(ReportPreset.today, now: clockNow()),
      );
    });

    testWidgets('each chip fetches the matching range', (tester) async {
      final (repo, ds) = await build();
      await pump(tester, repo);

      for (final (label, preset) in [
        ('Yesterday', ReportPreset.yesterday),
        ('Last 7 days', ReportPreset.last7Days),
        ('This month', ReportPreset.thisMonth),
        ('Today', ReportPreset.today),
      ]) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(
          ds.dailyRanges.last,
          ReportRange.preset(preset, now: clockNow()),
        );
      }
    });
  });

  group('custom range', () {
    testWidgets('a valid pick fetches and the chip shows the dates', (
      tester,
    ) async {
      final (repo, ds) = await build();
      await pump(
        tester,
        repo,
        picker: (_, _) async => (DateTime(2026, 12, 1), DateTime(2026, 12, 5)),
      );

      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();

      expect(
        ds.dailyRanges.last,
        ReportRange.custom(DateTime(2026, 12, 1), DateTime(2026, 12, 5)),
      );
      expect(find.text('1 Dec – 5 Dec'), findsOneWidget);
    });

    testWidgets('a 32-day range shows the server message and does not fetch', (
      tester,
    ) async {
      final (repo, ds) = await build();
      await addProduct(repo, 'p1', 'Laterite');
      await addLoad(repo, productId: 'p1', total: 1000, at: clockNow());
      await pump(
        tester,
        repo,
        picker: (_, _) async =>
            (DateTime(2026, 12, 1), DateTime(2027, 1, 1)), // 32 days
      );
      expect(ds.dailyCalls, 1, reason: 'only the initial Today fetch so far');

      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();

      expect(find.text('A report can cover at most 31 days'), findsOneWidget);
      expect(ds.dailyCalls, 1, reason: 'the invalid range was not fetched');
      // The previous (Today) report stays on screen.
      expect(find.text('Unpaid on these sales (as of now)'), findsOneWidget);
    });

    testWidgets(
      'a reversed range shows the server message and does not fetch',
      (tester) async {
        final (repo, ds) = await build();
        await addLoad(repo, productId: 'p1', total: 1000, at: clockNow());
        await pump(
          tester,
          repo,
          picker: (_, _) async =>
              (DateTime(2026, 12, 5), DateTime(2026, 12, 1)), // reversed
        );

        await tester.tap(find.text('Custom'));
        await tester.pumpAndSettle();

        expect(
          find.text('The end date is before the start date'),
          findsOneWidget,
        );
        expect(ds.dailyCalls, 1);
      },
    );
  });

  group('content', () {
    testWidgets('totals card carries the unpaid label', (tester) async {
      final (repo, _) = await build();
      await addLoad(repo, productId: 'p1', total: 1000, at: clockNow());
      await pump(tester, repo);
      expect(find.text('Unpaid on these sales (as of now)'), findsOneWidget);
      expect(find.text(Fmt.money(1000)), findsWidgets);
    });

    testWidgets('days are newest first and a quiet day is shown, not hidden', (
      tester,
    ) async {
      final (repo, _) = await build();
      await addProduct(repo, 'p1', 'Laterite');
      // Activity on the 18th only; the 17th is a quiet day inside the range.
      await addLoad(repo, productId: 'p1', total: 1000, at: clockNow());
      await pump(
        tester,
        repo,
        picker: (_, _) async =>
            (DateTime(2026, 12, 17), DateTime(2026, 12, 18)),
      );
      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();

      final tiles = find.byType(ReportDayTile);
      expect(tiles, findsNWidgets(2));
      // Newest day first: the active 18th sits above the quiet 17th.
      expect(
        tester.getTopLeft(tiles.at(0)).dy,
        lessThan(tester.getTopLeft(tiles.at(1)).dy),
      );
      final quiet = find.descendant(
        of: tiles.at(1),
        matching: find.text('No activity'),
      );
      expect(quiet, findsOneWidget, reason: 'the lower (older) day is quiet');
    });

    testWidgets('product names join the master; a deleted one is "Removed '
        'product"', (tester) async {
      final (repo, _) = await build();
      await addProduct(repo, 'p1', 'Laterite');
      await addLoad(repo, productId: 'p1', total: 5000, at: clockNow());
      await addLoad(repo, productId: 'ghost', total: 1000, at: clockNow());
      await pump(tester, repo);

      expect(find.text('Laterite'), findsOneWidget);
      expect(find.text('Removed product'), findsOneWidget);
    });

    testWidgets('mixed product units show one truthful subtitle', (
      tester,
    ) async {
      final (repo, _) = await build();
      await addProduct(repo, 'p1', 'Laterite');
      await addLoad(repo, productId: 'p1', total: 1000, at: clockNow());
      await addLoad(
        repo,
        productId: 'p1',
        total: 500,
        at: clockNow(),
        unit: 'tonnes',
      );
      await pump(tester, repo);

      expect(find.text('2 loads · mixed units'), findsOneWidget);
      expect(find.text('2 loads · 2 loads · mixed units'), findsNothing);
    });

    testWidgets('an all-zero range is the empty state', (tester) async {
      final (repo, _) = await build();
      await pump(tester, repo);
      expect(find.text('No sales in this period'), findsOneWidget);
    });
  });

  group('states', () {
    testWidgets('shows a progress indicator while loading', (tester) async {
      final (repo, ds) = await build();
      ds.gate = Completer<void>();
      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.superuser,
          child: ReportsPage(clock: nowClock),
        ),
      );
      await tester.pump(); // fetch is in flight, gated
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      ds.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('error state offers Retry and recovers', (tester) async {
      final (repo, ds) = await build();
      await addLoad(repo, productId: 'p1', total: 1000, at: clockNow());
      ds.fail = true;
      ds.failError = 'report outage';
      await pump(tester, repo);

      expect(find.text('Could not load'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Retry'), findsOneWidget);

      ds.fail = false;
      await tester.tap(find.widgetWithText(ElevatedButton, 'Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Could not load'), findsNothing);
      expect(find.text(Fmt.money(1000)), findsWidgets);
    });

    testWidgets('pull-to-refresh re-fetches the current range', (tester) async {
      final (repo, ds) = await build();
      await addLoad(repo, productId: 'p1', total: 1000, at: clockNow());
      await pump(tester, repo);
      expect(ds.dailyCalls, 1);

      await tester.drag(find.byType(ListView).first, const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(ds.dailyCalls, 2, reason: 'reads are never cached');
    });
  });

  group('stale answers', () {
    testWidgets('a late answer for an abandoned range is ignored', (
      tester,
    ) async {
      final (repo, ds) = await build();
      await addLoad(repo, productId: 'p1', total: 1000, at: clockNow());
      await addLoad(
        repo,
        productId: 'p1',
        total: 2000,
        at: DateTime.utc(2026, 12, 17, 6, 0), // yesterday in IST
      );
      // The first (Today) daily read is slow; later reads are fast.
      ds.dailyLatency = (call) => call == 1 ? const Duration(seconds: 2) : null;

      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.superuser,
          child: ReportsPage(clock: nowClock),
        ),
      );
      await tester.pump(); // Today request in flight (slow)

      await tester.tap(find.text('Yesterday'));
      await tester.pump(const Duration(milliseconds: 100)); // fast reply
      expect(find.text(Fmt.money(2000)), findsWidgets);
      expect(find.text(Fmt.money(1000)), findsNothing);

      // The stale Today answer lands late; it must not replace Yesterday.
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text(Fmt.money(2000)), findsWidgets);
      expect(find.text(Fmt.money(1000)), findsNothing);
    });
  });

  group('access and layout', () {
    testWidgets('a read-only session can open it with no write action', (
      tester,
    ) async {
      final repo = await buildTestRepository(canWrite: false);
      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.user,
          child: ReportsPage(clock: nowClock),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Reports'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
    });

    testWidgets('survives a narrow phone width without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final (repo, _) = await build();
      await addProduct(repo, 'p1', 'Laterite');
      await addLoad(repo, productId: 'p1', total: 1000, at: clockNow());
      await pump(tester, repo);

      expect(tester.takeException(), isNull);
      expect(find.text('Reports'), findsOneWidget);
    });
  });
}
