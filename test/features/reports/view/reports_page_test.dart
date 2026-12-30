import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/formatters.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/products/model/product.dart';
import 'package:quarry_manager/features/reports/model/daily_report.dart';
import 'package:quarry_manager/features/reports/model/product_report.dart';
import 'package:quarry_manager/features/reports/model/report_range.dart';
import 'package:quarry_manager/features/reports/view/profit_loss_tab.dart';
import 'package:quarry_manager/features/reports/view/reports_page.dart';
import 'package:quarry_manager/features/reports/view/sales_tab.dart';

import '../../../helpers/fake_data_source.dart';

/// Records the ranges the Reports screen fetches and can fail or gate the
/// daily read for state/stale tests.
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
    testWidgets('defaults to this month in IST', (tester) async {
      final (repo, ds) = await build();
      await pump(tester, repo);
      expect(
        ds.dailyRanges.single,
        ReportRange.preset(ReportPreset.thisMonth, now: clockNow()),
      );
      expect(
        ds.productRanges.single,
        ReportRange.preset(ReportPreset.thisMonth, now: clockNow()),
      );
    });

    testWidgets('the picker callback triggers a fetch for the returned range', (
      tester,
    ) async {
      final (repo, ds) = await build();
      final pickedRange = (DateTime(2026, 12, 1), DateTime(2026, 12, 15));
      await pump(tester, repo, picker: (_, _) async => pickedRange);
      // Tap the date row to open the picker.
      await tester.tap(find.byIcon(Icons.calendar_month_outlined));
      await tester.pumpAndSettle();

      expect(
        ds.dailyRanges.last,
        ReportRange.custom(pickedRange.$1, pickedRange.$2),
      );
    });
  });

  group('custom range', () {
    testWidgets('the range label reflects the picked dates', (tester) async {
      final (repo, ds) = await build();
      await pump(
        tester,
        repo,
        picker: (_, _) async => (DateTime(2026, 12, 1), DateTime(2026, 12, 5)),
      );

      await tester.tap(find.byIcon(Icons.calendar_month_outlined));
      await tester.pumpAndSettle();

      expect(
        ds.dailyRanges.last,
        ReportRange.custom(DateTime(2026, 12, 1), DateTime(2026, 12, 5)),
      );
      // The range label should appear in the date row.
      expect(find.text('01 Dec 2026 – 05 Dec 2026'), findsOneWidget);
    });

    testWidgets('a 32-day range shows a toast and does not fetch', (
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
      final callsBefore = ds.dailyCalls;

      await tester.tap(find.byIcon(Icons.calendar_month_outlined));
      await tester.pumpAndSettle();

      expect(
        ds.dailyCalls,
        callsBefore,
        reason: 'invalid range was not fetched',
      );
      // Let the refusal toast finish so no timer outlives the test.
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a reversed range is refused without fetching', (tester) async {
      final (repo, ds) = await build();
      await pump(
        tester,
        repo,
        picker: (_, _) async =>
            (DateTime(2026, 12, 5), DateTime(2026, 12, 1)), // reversed
      );
      final callsBefore = ds.dailyCalls;

      await tester.tap(find.byIcon(Icons.calendar_month_outlined));
      await tester.pumpAndSettle();

      expect(
        ds.dailyCalls,
        callsBefore,
        reason: 'reversed range was not fetched',
      );
      // Let the refusal toast finish so no timer outlives the test.
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('content', () {
    testWidgets('P&L tab: KPI boxes show Sales, Expenses, Net Profit', (
      tester,
    ) async {
      final (repo, _) = await build();
      await addProduct(repo, 'p1', 'Laterite');
      await addLoad(repo, productId: 'p1', total: 1000, at: clockNow());
      await pump(tester, repo);

      // The page opens on the P&L tab (index 0). 'Sales' and 'Expenses' are
      // also tab labels, so look only inside the tab body.
      Finder inPl(String text) => find.descendant(
        of: find.byType(ProfitLossTab),
        matching: find.text(text),
      );
      expect(inPl('Sales'), findsOneWidget);
      expect(inPl('Expenses'), findsOneWidget);
      expect(inPl('Net Profit'), findsOneWidget);
      expect(find.text(Fmt.moneyCompact(1000)), findsWidgets);
    });

    testWidgets(
      'product names appear on the P&L tab table; deleted → "Removed product"',
      (tester) async {
        final (repo, _) = await build();
        await addProduct(repo, 'p1', 'Laterite');
        await addLoad(repo, productId: 'p1', total: 5000, at: clockNow());
        await addLoad(repo, productId: 'ghost', total: 1000, at: clockNow());
        await pump(tester, repo);

        expect(find.text('Laterite'), findsOneWidget);
        expect(find.text('Removed product'), findsOneWidget);
      },
    );

    testWidgets('an all-zero range shows the empty state', (tester) async {
      final (repo, _) = await build();
      await pump(tester, repo);
      expect(find.text('No loads in this period.'), findsOneWidget);
    });

    testWidgets('Payments tab shows Collected / Pending Due / Recovery KPIs', (
      tester,
    ) async {
      final (repo, _) = await build();
      await addProduct(repo, 'p1', 'Laterite');
      await addLoad(repo, productId: 'p1', total: 1000, at: clockNow());
      await pump(tester, repo);

      // Switch to the Payments tab.
      await tester.tap(find.widgetWithText(Tab, 'Payments'));
      await tester.pumpAndSettle();

      expect(find.text('Collected'), findsOneWidget);
      expect(find.text('Pending Due'), findsOneWidget);
      expect(find.text('Recovery'), findsOneWidget);
    });

    testWidgets('Sales tab shows Total Sales / Loads / Dispatched KPIs', (
      tester,
    ) async {
      final (repo, _) = await build();
      await addProduct(repo, 'p1', 'Laterite');
      await addLoad(repo, productId: 'p1', total: 5000, at: clockNow());
      await pump(tester, repo);

      await tester.tap(find.widgetWithText(Tab, 'Sales'));
      await tester.pumpAndSettle();

      // 'Sales' is also a tab label, so look inside the Sales tab body.
      // 'Loads' is both a KPI label and a table column header there.
      Finder kpi(String text) =>
          find.descendant(of: find.byType(SalesTab), matching: find.text(text));
      expect(kpi('Total Sales'), findsOneWidget);
      expect(kpi('Loads'), findsWidgets);
      expect(kpi('Dispatched'), findsOneWidget);
    });

    testWidgets('Expenses tab shows Total Spent KPI', (tester) async {
      final (repo, _) = await build();
      await addProduct(repo, 'p1', 'Laterite');
      await addLoad(repo, productId: 'p1', total: 1000, at: clockNow());
      await pump(tester, repo);

      await tester.tap(find.widgetWithText(Tab, 'Expenses'));
      await tester.pumpAndSettle();

      expect(find.text('Total Spent'), findsOneWidget);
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
    });

    testWidgets('pull-to-refresh re-fetches the current range', (tester) async {
      final (repo, ds) = await build();
      await addProduct(repo, 'p1', 'Laterite');
      await addLoad(repo, productId: 'p1', total: 1000, at: clockNow());
      await pump(tester, repo);
      final callsBefore = ds.dailyCalls;

      await tester.drag(find.byType(ListView).first, const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(
        ds.dailyCalls,
        greaterThan(callsBefore),
        reason: 'pull-to-refresh re-reads the report',
      );
    });
  });

  group('stale answers', () {
    testWidgets(
      'a late answer for a range the user moved away from is ignored',
      (tester) async {
        final (repo, ds) = await build();
        await addProduct(repo, 'p1', 'Laterite');
        await addLoad(repo, productId: 'p1', total: 1000, at: clockNow());
        await addLoad(
          repo,
          productId: 'p1',
          total: 2000,
          at: DateTime.utc(2026, 12, 17, 6, 0), // earlier date
        );
        // The first (this month) daily read is slow; later reads are fast.
        ds.dailyLatency = (call) =>
            call == 1 ? const Duration(seconds: 2) : null;

        await tester.pumpWidget(
          wrapWithScopes(
            repository: repo,
            role: AppRole.superuser,
            child: ReportsPage(
              clock: nowClock,
              rangePicker: (_, _) async =>
                  (DateTime(2026, 12, 17), DateTime(2026, 12, 17)),
            ),
          ),
        );
        await tester.pump(); // first request in flight (slow)

        // Open the range picker → triggers a second (fast) request.
        await tester.tap(find.byIcon(Icons.calendar_month_outlined));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        // The yesterday-only report is now on screen (₹2,000).
        expect(find.text(Fmt.money(2000)), findsWidgets);
        expect(find.text(Fmt.money(1000)), findsNothing);

        // The slow first (this-month) answer arrives late — must be dropped.
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(find.text(Fmt.money(2000)), findsWidgets);
        expect(find.text(Fmt.money(1000)), findsNothing);
      },
    );
  });

  group('access and layout', () {
    testWidgets('a read-only session can open it with no FAB', (tester) async {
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
