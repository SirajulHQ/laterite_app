import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/formatters.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/expenses/model/expense.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/trucks/model/truck.dart';
import 'package:quarry_manager/features/trucks/view/truck_detail_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// The truck detail redesigned to the reference. Everything on it is read
/// from the data source: the month cards from `truck_stats_range` (0048), the
/// trips from the paged loads read, and the vehicle expenses from the paged
/// expenses read filtered by truck (0047).
///
/// "Now" is 15 April 2026; [seedTruckLoads] puts loads on 1 April.
void main() {
  DateTime clock() => DateTime(2026, 4, 15, 12);
  const pageSize = 5;
  const moreTrips = ValueKey('truck-trips-more');
  const moreExpenses = ValueKey('truck-expenses-more');

  Future<(QuarryRepository, FlakyReadDataSource)> seeded({
    int t1 = 3,
    int t2 = 2,
  }) async {
    final (repo, ds) = await buildFlakyRepository();
    await seedMasters(repo);
    await repo.saveTruck(
      Truck(
        id: 't1',
        number: 'KL-01-AA-1111',
        driverName: 'Ashraf K.',
        driverPhone: '9847155210',
        ownerName: 'Quarry Fleet',
        truckType: '10-Wheeler Tipper',
        capacity: 28,
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    await seedTruckLoads(repo, truckId: 't1', count: t1);
    await seedTruckLoads(repo, truckId: 't2', count: t2, base: 5000);
    return (repo, ds);
  }

  Future<void> addExpense(
    QuarryRepository repo, {
    required String id,
    required double amount,
    String truckId = 't1',
    DateTime? at,
    String title = 'Diesel Refill (120 L)',
    String notes = 'Manjeri HP Pump',
  }) => repo.createExpense(
    Expense(
      id: id,
      category: ExpenseCategory.fuel,
      title: title,
      amount: amount,
      notes: notes,
      truckId: truckId,
      spentAt: at ?? DateTime(2026, 4, 10, 12),
      createdAt: DateTime(2026, 4, 10, 12),
    ),
  );

  Future<void> pumpDetail(
    WidgetTester tester,
    QuarryRepository repo, {
    String truckId = 't1',
    AppRole role = AppRole.superuser,
  }) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: role,
        child: TruckDetailPage(truckId: truckId, clock: clock),
      ),
    );
  }

  /// The test view is tall (2400), so the drag must pass a quarter of it for
  /// the RefreshIndicator to fire.
  Future<void> pull(WidgetTester tester) async {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 1000));
    await tester.pumpAndSettle();
  }

  Finder inCard(String key, Finder finder) =>
      find.descendant(of: find.byKey(ValueKey(key)), matching: finder);

  String earnings(WidgetTester tester) => tester
      .widgetList<Text>(inCard('truck-month-earnings', find.byType(Text)))
      .elementAt(1)
      .data!;

  String earningsDetail(WidgetTester tester) => tester
      .widgetList<Text>(inCard('truck-month-earnings', find.byType(Text)))
      .elementAt(2)
      .data!;

  String expenses(WidgetTester tester) => tester
      .widgetList<Text>(inCard('truck-month-expenses', find.byType(Text)))
      .elementAt(1)
      .data!;

  /// Trip amounts in the Recent Trips card, top to bottom.
  List<String> tripAmounts(WidgetTester tester) {
    final texts = tester
        .widgetList<Text>(inCard('truck-recent-trips', find.byType(Text)))
        .map((t) => t.data ?? '')
        .where((s) => s.startsWith('₹ '))
        .toList();
    return texts;
  }

  List<String> newestFirst(int n, {double base = 1000}) => [
    for (var i = n - 1; i >= 0; i--) Fmt.rupees(base + i),
  ];

  group('summary', () {
    testWidgets('the plate is the title; the card has status, type, '
        'capacity, driver with phone and owner', (tester) async {
      final (repo, _) = await seeded();
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(find.text('KL-01-AA-1111'), findsNWidgets(2));
      final summary = find.byKey(const ValueKey('truck-detail-summary'));
      Finder inSummary(String text) =>
          find.descendant(of: summary, matching: find.text(text));
      expect(inSummary('Active'), findsOneWidget);
      expect(inSummary('10-Wheeler Tipper · Capacity 28 tons'), findsOneWidget);
      expect(
        inSummary('Driver: Ashraf K. (+91 98471 55210) · Owner: Quarry Fleet'),
        findsOneWidget,
      );
    });
  });

  group('month cards', () {
    testWidgets('come from the month stats: earnings, trips and quantity', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(earnings(tester), Fmt.rupees(1000 + 1001 + 1002));
      expect(earningsDetail(tester), '3 trips · 3 loads');
      expect(ds.truckRangeCalls, 1);
      expect(ds.truckStatsCalls, 0);
    });

    testWidgets('loads outside the IST month are not counted', (tester) async {
      final (repo, _) = await seeded(t1: 2);
      await seedTruckLoads(
        repo,
        truckId: 't1',
        count: 1,
        base: 7000,
        start: DateTime(2026, 3, 20, 9),
      );
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(earnings(tester), Fmt.rupees(1000 + 1001));
      expect(earningsDetail(tester), '2 trips · 2 loads');
      // The trip history itself is all-time.
      expect(tripAmounts(tester), contains(Fmt.rupees(7000)));
    });

    testWidgets('are the data source\'s, not the in-memory loads\'', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      await ds.createLoad({
        'id': 'sneaky',
        'customerId': 'c1',
        'truckId': 't1',
        'productId': 'p1',
        'driverName': '',
        'driverPhone': '',
        'quantity': 1,
        'unit': 'truckLoad',
        'rate': 500,
        'totalAmount': 500,
        'paymentStatus': 'credit',
        'paymentMethod': 'cash',
        'paidAmount': 0,
        'notes': '',
        'loadedAt': DateTime(2026, 4, 5).toIso8601String(),
      });

      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(earnings(tester), Fmt.rupees(1000 + 1001 + 1002 + 500));
      expect(earningsDetail(tester), '4 trips · 4 loads');
    });

    testWidgets('a truck with nothing this month reads 0 trips and ₹ 0, with '
        'no expenses this month', (tester) async {
      final (repo, _) = await seeded(t1: 3, t2: 0);
      await pumpDetail(tester, repo, truckId: 't2');
      await tester.pumpAndSettle();

      expect(earnings(tester), '₹ 0');
      expect(earningsDetail(tester), '0 trips');
      expect(expenses(tester), '₹ 0');
      expect(find.text('Diesel & service'), findsOneWidget);
      expect(find.text('No expenses this month'), findsOneWidget);
      expect(
        find.text('No trips recorded for this truck yet.'),
        findsOneWidget,
      );
    });

    testWidgets('show … while loading, with the trips already listed', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      ds.statsGate = Completer<void>();
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(earnings(tester), '…');
      expect(expenses(tester), '…');
      expect(tripAmounts(tester), newestFirst(3));

      ds.statsGate!.complete();
      await tester.pumpAndSettle();
      expect(earnings(tester), Fmt.rupees(3003));
    });

    testWidgets('show — when they cannot be read, and a pull recovers', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      ds.failStatsReads = true;
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(earnings(tester), '—');
      expect(expenses(tester), '—');
      expect(tripAmounts(tester), newestFirst(3), reason: 'rows intact');

      ds.failStatsReads = false;
      await pull(tester);
      expect(earnings(tester), Fmt.rupees(3003));
    });
  });

  group('vehicle expenses', () {
    testWidgets('only this truck\'s expenses this month, newest first, with '
        'the month total in red', (tester) async {
      final (repo, _) = await seeded();
      await addExpense(repo, id: 'e1', amount: 11400);
      await addExpense(
        repo,
        id: 'e2',
        amount: 3200,
        title: 'Rear Tyre Puncture & Alignment',
        notes: '',
        at: DateTime(2026, 4, 12, 12),
      );
      // Another truck, no truck, and last month: all excluded.
      await addExpense(repo, id: 'e3', amount: 999, truckId: 't2');
      await addExpense(repo, id: 'e4', amount: 888, truckId: '');
      await addExpense(
        repo,
        id: 'e5',
        amount: 777,
        at: DateTime(2026, 3, 28, 12),
      );

      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(expenses(tester), Fmt.rupees(11400 + 3200));
      final card = find.byKey(const ValueKey('truck-vehicle-expenses'));
      Finder inExpenses(String text) =>
          find.descendant(of: card, matching: find.text(text));
      expect(inExpenses('Diesel Refill (120 L)'), findsOneWidget);
      expect(
        inExpenses(
          '${Fmt.quarryDate(DateTime(2026, 4, 10, 12))} · '
          'Manjeri HP Pump',
        ),
        findsOneWidget,
      );
      expect(inExpenses('- ₹ 11,400'), findsOneWidget);
      expect(inExpenses('Rear Tyre Puncture & Alignment'), findsOneWidget);
      expect(inExpenses('- ₹ 3,200'), findsOneWidget);
      expect(inExpenses('- ₹ 999'), findsNothing);
      expect(inExpenses('- ₹ 888'), findsNothing);
      expect(inExpenses('- ₹ 777'), findsNothing);
      expect(find.text('No expenses this month'), findsNothing);

      // Newest (12 April) first.
      expect(
        tester.getTopLeft(inExpenses('- ₹ 3,200')).dy,
        lessThan(tester.getTopLeft(inExpenses('- ₹ 11,400')).dy),
      );
    });

    testWidgets('more than a card\'s worth pages with Show more expenses', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      for (var i = 0; i < pageSize + 2; i++) {
        await addExpense(
          repo,
          id: 'e$i',
          amount: 100 + i.toDouble(),
          at: DateTime(2026, 4, 1 + i, 12),
        );
      }
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(find.textContaining('- ₹ 10'), findsNWidgets(pageSize));
      await tester.tap(find.byKey(moreExpenses));
      await tester.pumpAndSettle();
      expect(find.textContaining('- ₹ 10'), findsNWidgets(pageSize + 2));
      expect(find.byKey(moreExpenses), findsNothing);
    });
  });

  group('recent trips', () {
    testWidgets('lists only this truck\'s loads, newest first, with customer, '
        'challan, date and quantity', (tester) async {
      final (repo, _) = await seeded(t1: 3, t2: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(tripAmounts(tester), newestFirst(3));
      final card = find.byKey(const ValueKey('truck-recent-trips'));
      expect(
        find.descendant(
          of: card,
          matching: find.textContaining('Alpha Traders · #'),
        ),
        findsNWidgets(3),
      );
      expect(
        find.descendant(
          of: card,
          matching: find.text(
            '${Fmt.quarryDate(DateTime(2026, 4, 1))} · 1 load',
          ),
        ),
        findsNWidgets(3),
      );
    });

    for (final total in [5, 6, 12]) {
      testWidgets('pages $total loads $pageSize at a time, each once', (
        tester,
      ) async {
        final (repo, ds) = await seeded(t1: total, t2: 2);
        await pumpDetail(tester, repo);
        await tester.pumpAndSettle();

        var taps = 0;
        while (find.byKey(moreTrips).evaluate().isNotEmpty) {
          await tester.tap(find.byKey(moreTrips));
          await tester.pumpAndSettle();
          taps++;
        }

        final shown = tripAmounts(tester);
        expect(shown, newestFirst(total));
        expect(shown.toSet(), hasLength(total), reason: 'no duplicates');
        expect(taps, ((total - 1) ~/ pageSize));
        expect(ds.loadsPageCalls, taps + 1);
      });
    }

    testWidgets('a background refresh keeps the rows already shown', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 12);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(moreTrips));
      await tester.pumpAndSettle();
      expect(tripAmounts(tester), hasLength(2 * pageSize));

      // Any repository change, e.g. coming back from an edited load.
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(tripAmounts(tester), newestFirst(12).take(2 * pageSize));
      expect(find.byKey(moreTrips), findsOneWidget);

      // A pull keeps them too.
      await pull(tester);
      expect(tripAmounts(tester), hasLength(2 * pageSize));
      expect(ds.failPagedReads, isFalse);
    });

    testWidgets('a failed next page offers Retry; Retry finishes the list', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 7);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      ds.failPagedReads = true;
      await tester.tap(find.byKey(moreTrips));
      await tester.pumpAndSettle();
      expect(find.text('Could not load more'), findsOneWidget);

      ds.failPagedReads = false;
      await tester.tap(find.widgetWithText(TextButton, 'Retry'));
      await tester.pumpAndSettle();
      expect(tripAmounts(tester), newestFirst(7));
      expect(find.byKey(moreTrips), findsNothing);
    });

    testWidgets('a failed first page says so with Retry', (tester) async {
      final (repo, ds) = await seeded(t1: 3);
      ds.failPagedReads = true;
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(find.text('Could not load trips'), findsOneWidget);
      // The month cards are their own read and still arrive.
      expect(earnings(tester), Fmt.rupees(3003));

      ds.failPagedReads = false;
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('truck-recent-trips')),
          matching: find.widgetWithText(TextButton, 'Retry'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Could not load trips'), findsNothing);
      expect(tripAmounts(tester), newestFirst(3));
    });

    testWidgets('mixed units this month show "mixed units", not a false sum', (
      tester,
    ) async {
      final (repo, _) = await seeded(t1: 1);
      await repo.createLoad(
        customerId: 'c1',
        truckId: 't1',
        productId: 'p1',
        driverName: '',
        driverPhone: '',
        quantity: 26.4,
        unit: 'tonnes',
        rate: 900,
        totalAmount: 23760,
        paymentStatus: PaymentStatus.credit,
        paymentMethod: PaymentMethod.cash,
        paidAmount: 0,
        loadedAt: DateTime(2026, 4, 12, 9),
      );
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(earningsDetail(tester), '2 trips · mixed units');
      expect(
        find.text('${Fmt.quarryDate(DateTime(2026, 4, 12, 9))} · 26.4 tons'),
        findsOneWidget,
      );
      expect(find.text('₹ 23,760'), findsOneWidget);
    });
  });

  group('staying current', () {
    testWidgets('a load added elsewhere updates the cards and the trips', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();
      final reads = ds.truckRangeCalls;

      await seedTruckLoads(
        repo,
        truckId: 't1',
        count: 1,
        base: 9000,
        start: DateTime(2026, 4, 14),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(earnings(tester), Fmt.rupees(3003), reason: 'inside the window');

      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(earnings(tester), Fmt.rupees(3003 + 9000));
      expect(tripAmounts(tester).first, Fmt.rupees(9000));
      expect(ds.truckRangeCalls, reads + 1);
    });

    testWidgets('a burst of notifications causes ONE reload of each', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();
      final stats = ds.truckRangeCalls;
      final pages = ds.loadsPageCalls;
      final costs = ds.expensesPageCalls;

      for (var i = 0; i < 5; i++) {
        await repo.refresh();
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect(ds.truckRangeCalls, stats, reason: 'still inside the window');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      expect(ds.truckRangeCalls, stats + 1);
      expect(ds.loadsPageCalls, pages + 1);
      expect(ds.expensesPageCalls, costs + 1);
      await tester.pump(const Duration(seconds: 5));
      expect(ds.truckRangeCalls, stats + 1);
    });

    testWidgets('a failed background reload keeps everything, silently', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      ds.failStatsReads = true;
      ds.failPagedReads = true;
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(earnings(tester), Fmt.rupees(3003));
      expect(tripAmounts(tester), newestFirst(3));
      expect(find.text('simulated stats outage'), findsNothing);
      expect(find.text('simulated outage'), findsNothing);
    });

    testWidgets('leaving the page cancels a pending reload', (tester) async {
      final (repo, ds) = await seeded(t1: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();
      final stats = ds.truckRangeCalls;

      await repo.refresh();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));

      expect(ds.truckRangeCalls, stats);
      expect(tester.takeException(), isNull);
    });
  });

  group('pull-to-refresh', () {
    testWidgets('reads the month once more, not twice', (tester) async {
      final (repo, ds) = await seeded(t1: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();
      final stats = ds.truckRangeCalls;

      await pull(tester);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(ds.truckRangeCalls, stats + 1);
    });

    testWidgets('a failed list read toasts ONCE and keeps everything', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      ds.failPagedReads = true;
      ds.failStatsReads = true;
      await pull(tester);

      expect(find.text('simulated outage'), findsOneWidget);
      expect(find.text('simulated stats outage'), findsNothing);
      expect(earnings(tester), Fmt.rupees(3003));
      expect(tripAmounts(tester), newestFirst(3));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a failed stats read toasts once and keeps the cards', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      ds.failStatsReads = true;
      await pull(tester);

      expect(find.text('simulated stats outage'), findsOneWidget);
      expect(earnings(tester), Fmt.rupees(3003));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a failed reload of the repository is the one toast', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(earnings(tester), Fmt.rupees(3003));
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('read-only', () {
    testWidgets('can page and pull, with no write controls', (tester) async {
      final (_, ds) = await seeded(t1: 7);
      final readOnly = QuarryRepository(ds, canWrite: false);
      await readOnly.init();

      await pumpDetail(tester, readOnly, role: AppRole.user);
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      expect(find.byIcon(Icons.delete_outline), findsNothing);

      await tester.tap(find.byKey(moreTrips));
      await tester.pumpAndSettle();
      expect(tripAmounts(tester), newestFirst(7));

      ds.failStatsReads = true;
      await pull(tester);
      expect(find.text('simulated stats outage'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
