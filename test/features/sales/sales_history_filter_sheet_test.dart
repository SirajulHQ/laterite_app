import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/formatters.dart';
import 'package:quarry_manager/core/utils/quarry_time.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/products/model/product.dart';
import 'package:quarry_manager/features/sales/model/loads_filters.dart';
import 'package:quarry_manager/features/sales/view/sales_history_page.dart';
import 'package:quarry_manager/features/sales/widgets/load_list_tile.dart';
import 'package:quarry_manager/features/sales/widgets/sales_filter_sheet.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/load_seed.dart';

/// The Sales History "Date & Filters" sheet: its sections hold real data, the
/// Apply button counts the loads the draft matches, and the date presets,
/// calendar, Reset, Clear All and Close behave as the list expects.
void main() {
  // The sheet works in quarry (IST) days, so the test does too.
  final now = QuarryTime.today();
  final today = DateTime(now.year, now.month, now.day, 9);
  final previousMonth = DateTime(now.year, now.month - 1);
  DateTime previous(int day) =>
      DateTime(previousMonth.year, previousMonth.month, day, 9);

  String isoDay(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  /// Four loads: two today (one per product) and two last month, on the 11th
  /// and the 20th.
  Future<void> seed() async {
    final repo = await buildTestRepository(canWrite: true);
    await seedMasters(repo);
    await repo.saveProduct(
      Product(
        id: 'p2',
        name: 'Crusher Dust',
        unit: MeasurementUnit.truckLoad,
        defaultRate: 50,
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    Future<void> load(String productId, DateTime at) => repo.createLoad(
      customerId: 'c1',
      truckId: 't1',
      productId: productId,
      driverName: '',
      driverPhone: '',
      quantity: 1,
      unit: 'truckLoad',
      rate: 100,
      totalAmount: 100,
      paymentStatus: PaymentStatus.credit,
      paymentMethod: PaymentMethod.cash,
      paidAmount: 0,
      loadedAt: at,
    );
    await load('p1', today);
    await load('p2', today);
    await load('p1', previous(11));
    await load('p1', previous(20));
  }

  Future<QuarryRepository> pumpPage(
    WidgetTester tester, {
    AppRole role = AppRole.superuser,
  }) async {
    tester.view.physicalSize = const Size(430, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await seed();
    final repo = await buildTestRepository(
      canWrite: role == AppRole.superuser,
      resetPrefs: false,
    );
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: role,
        child: const SalesHistoryPage(),
      ),
    );
    await tester.pumpAndSettle();
    return repo;
  }

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    // Past the count's debounce, then let the count arrive.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  }

  Finder sheetText(String text) =>
      find.descendant(of: find.byType(BottomSheet), matching: find.text(text));

  for (final role in [AppRole.superuser, AppRole.user]) {
    testWidgets('opens with the reference sections and real data '
        '(${role.name})', (tester) async {
      await pumpPage(tester, role: role);
      await openSheet(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('Date & Filters'), findsOneWidget);
      expect(find.text('Reset'), findsOneWidget);
      for (final label in [
        'Date Range',
        'Today',
        'Custom',
        'This Week',
        'This Month',
        'From Date',
        'To Date',
        'Payment Status',
        'All Status',
        'Paid',
        'Partial',
        'Due',
        'Product',
        'All Products',
        'Laterite',
        'Crusher Dust',
        'Quarry Site',
        'Test Quarry',
        'Clear All',
      ]) {
        expect(sheetText(label), findsWidgets, reason: label);
      }
      expect(sheetText(Fmt.monthYear(now)), findsOneWidget);
      // Every load matches an empty draft: the count is the server's.
      expect(find.text('Apply Filters (4)'), findsOneWidget);
    });
  }

  testWidgets('at the 390×844 baseline the four date pills share one row '
      'and nothing overflows', (tester) async {
    await pumpPage(tester);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    await openSheet(tester);

    expect(tester.takeException(), isNull);
    final rowY = tester
        .getTopLeft(find.byKey(const ValueKey('sales-filter-date-today')))
        .dy;
    for (final key in [
      'sales-filter-date-custom',
      'sales-filter-date-week',
      'sales-filter-date-month',
    ]) {
      expect(
        tester.getTopLeft(find.byKey(ValueKey(key))).dy,
        rowY,
        reason: key,
      );
    }

    // A custom range label is wider than "Custom"; the row still holds.
    await tapKey(tester, 'sales-calendar-prev');
    await tapKey(tester, 'sales-calendar-day-${isoDay(previous(15))}');
    await tapKey(tester, 'sales-calendar-day-${isoDay(previous(16))}');
    expect(tester.takeException(), isNull);
    expect(
      tester
          .getTopLeft(find.byKey(const ValueKey('sales-filter-date-month')))
          .dy,
      rowY,
    );
  });

  testWidgets('a product pill recounts, and Apply narrows the list', (
    tester,
  ) async {
    await pumpPage(tester);
    expect(find.byType(LoadListTile), findsNWidgets(4));
    await openSheet(tester);

    await tapKey(tester, 'sales-filter-product-p2');
    expect(find.text('Apply Filters (1)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('sales-filter-apply')));
    await tester.pumpAndSettle();

    expect(find.text('Date & Filters'), findsNothing, reason: 'sheet closed');
    expect(find.byType(LoadListTile), findsOneWidget);
  });

  testWidgets('Today, then a calendar range in the previous month', (
    tester,
  ) async {
    await pumpPage(tester);
    await openSheet(tester);

    await tapKey(tester, 'sales-filter-date-today');
    expect(find.text('Apply Filters (2)'), findsOneWidget);
    expect(sheetText(Fmt.date(today)), findsNWidgets(2), reason: 'From = To');

    await tapKey(tester, 'sales-calendar-prev');
    expect(sheetText(Fmt.monthYear(previousMonth)), findsOneWidget);
    await tapKey(tester, 'sales-calendar-day-${isoDay(previous(10))}');
    await tapKey(tester, 'sales-calendar-day-${isoDay(previous(12))}');

    final picked = DateTimeRange(start: previous(10), end: previous(12));
    expect(sheetText(Fmt.date(previous(10))), findsOneWidget);
    expect(sheetText(Fmt.date(previous(12))), findsOneWidget);
    expect(
      sheetText(LoadsDateRanges.compactLabel(picked)),
      findsOneWidget,
      reason: 'the custom chip names the range',
    );
    expect(find.text('Apply Filters (1)'), findsOneWidget, reason: 'the 11th');

    await tester.tap(find.byKey(const ValueKey('sales-filter-apply')));
    await tester.pumpAndSettle();

    expect(find.byType(LoadListTile), findsOneWidget);
    expect(
      find.text(LoadsDateRanges.compactLabel(picked)),
      findsOneWidget,
      reason: 'the page date chip shows the applied range',
    );
  });

  testWidgets('tapping a lit preset again clears the date', (tester) async {
    await pumpPage(tester);
    await openSheet(tester);

    await tapKey(tester, 'sales-filter-date-today');
    expect(find.text('Apply Filters (2)'), findsOneWidget);
    await tapKey(tester, 'sales-filter-date-today');

    expect(find.text('Apply Filters (4)'), findsOneWidget);
    expect(sheetText('Select date'), findsNWidgets(2));
  });

  testWidgets('future days cannot be picked and there is no next month', (
    tester,
  ) async {
    await pumpPage(tester);
    await openSheet(tester);

    final next = tester.widget<IconButton>(
      find.byKey(const ValueKey('sales-calendar-next')),
    );
    expect(next.onPressed, isNull);

    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final tomorrowCell = find.byKey(
      ValueKey('sales-calendar-day-${isoDay(tomorrow)}'),
    );
    if (tomorrowCell.evaluate().isNotEmpty) {
      expect(tester.widget<InkWell>(tomorrowCell).onTap, isNull);
    }
  });

  testWidgets('Reset and Clear All clear the draft in place; Apply commits', (
    tester,
  ) async {
    await pumpPage(tester);
    await openSheet(tester);
    await tapKey(tester, 'sales-filter-product-p2');
    await tester.tap(find.byKey(const ValueKey('sales-filter-apply')));
    await tester.pumpAndSettle();
    expect(find.byType(LoadListTile), findsOneWidget);

    await openSheet(tester);
    expect(find.text('Apply Filters (1)'), findsOneWidget);
    await tapKey(tester, 'sales-filter-reset');
    expect(find.text('Date & Filters'), findsOneWidget, reason: 'still open');
    expect(find.text('Apply Filters (4)'), findsOneWidget);

    await tapKey(tester, 'sales-filter-product-p2');
    expect(find.text('Apply Filters (1)'), findsOneWidget);
    await tapKey(tester, 'sales-filter-clear-all');
    expect(find.text('Date & Filters'), findsOneWidget, reason: 'still open');
    expect(find.text('Apply Filters (4)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('sales-filter-apply')));
    await tester.pumpAndSettle();
    expect(find.text('Date & Filters'), findsNothing);
    expect(find.byType(LoadListTile), findsNWidgets(4));
  });

  testWidgets('a pending page search survives Reset, Clear All and Apply', (
    tester,
  ) async {
    await pumpPage(tester);
    await tester.enterText(find.byType(TextField), 'Crusher Dust');
    // Open before the page's 300 ms search debounce fires.
    await openSheet(tester);

    expect(find.text('Apply Filters (1)'), findsOneWidget);
    await tapKey(tester, 'sales-filter-reset');
    expect(find.text('Apply Filters (1)'), findsOneWidget);
    await tapKey(tester, 'sales-filter-clear-all');
    expect(find.text('Apply Filters (1)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('sales-filter-apply')));
    await tester.pumpAndSettle();

    expect(find.byType(LoadListTile), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Crusher Dust',
    );
  });

  testWidgets('an older count cannot overwrite a newer draft', (tester) async {
    final repo = await pumpPage(tester);
    final pending = <Completer<int?>>[];

    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.superuser,
        child: Scaffold(
          body: SalesFilterSheet(
            current: const LoadsFilters(),
            products: repo.products,
            countMatching: (_) {
              final answer = Completer<int?>();
              pending.add(answer);
              return answer.future;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(pending, hasLength(1));

    await tester.tap(find.byKey(const ValueKey('sales-filter-product-p2')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(pending, hasLength(2));

    pending[0].complete(99);
    await tester.pump();
    expect(find.text('Apply Filters (99)'), findsNothing);

    pending[1].complete(1);
    await tester.pumpAndSettle();
    expect(find.text('Apply Filters (1)'), findsOneWidget);
  });

  testWidgets('Close keeps the applied filters unchanged', (tester) async {
    await pumpPage(tester);
    await openSheet(tester);
    await tapKey(tester, 'sales-filter-product-p2');

    await tester.tap(find.byKey(const ValueKey('sales-filter-close')));
    await tester.pumpAndSettle();

    expect(find.text('Date & Filters'), findsNothing);
    expect(find.byType(LoadListTile), findsNWidgets(4));
  });
}
