import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/utils/formatters.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/trucks/view/truck_detail_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// The truck screen's header numbers come from the server's per-truck stats and
/// its load history is a server-paged list filtered to this truck.
///
/// Load `i` of a truck is worth `1000 + i` and is newer than load `i - 1`, so
/// the amounts on screen identify the loads and their order.
void main() {
  const end = '— end of list —';
  const moreFailed = 'Could not load more';

  Future<(QuarryRepository, FlakyReadDataSource)> seeded({
    int t1 = 3,
    int t2 = 2,
  }) async {
    final (repo, ds) = await buildFlakyRepository();
    await seedMasters(repo);
    await seedTruckLoads(repo, truckId: 't1', count: t1);
    await seedTruckLoads(repo, truckId: 't2', count: t2, base: 5000);
    return (repo, ds);
  }

  Future<void> pumpDetail(
    WidgetTester tester,
    QuarryRepository repo, {
    String truckId = 't1',
    AppRole role = AppRole.superuser,
  }) async {
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: role,
        child: TruckDetailPage(truckId: truckId),
      ),
    );
  }

  Future<void> pull(WidgetTester tester) async {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 400));
    await tester.pumpAndSettle();
  }

  /// Scrolls down, a screen at a time, until the bottom row shows the end of
  /// the list or a failure.
  Future<void> scrollToBottom(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      if (find.text(end).evaluate().isNotEmpty ||
          find.text(moreFailed).evaluate().isNotEmpty) {
        return;
      }
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
      await tester.pumpAndSettle();
    }
  }

  /// The amounts of the load tiles from the top to the bottom of the page, in
  /// order, each once. The page is a lazy list and scales with the screen, so
  /// this walks it in half-screen steps and collects what it meets.
  Future<List<String>> shownAmounts(
    WidgetTester tester,
    Iterable<double> known,
  ) async {
    final wanted = {for (final a in known) Fmt.money(a)};
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final seen = <String>[];
    var offset = 0.0;
    while (true) {
      position.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
      await tester.pump();
      final texts =
          tester
              .widgetList<Text>(find.byType(Text))
              .where((t) => wanted.contains(t.data))
              .toList()
            ..sort(
              (a, b) => tester
                  .getTopLeft(find.byWidget(a))
                  .dy
                  .compareTo(tester.getTopLeft(find.byWidget(b)).dy),
            );
      for (final t in texts) {
        if (!seen.contains(t.data)) seen.add(t.data!);
      }
      if (offset >= position.maxScrollExtent) break;
      offset += position.viewportDimension * 0.5;
    }
    position.jumpTo(0);
    await tester.pump();
    return seen;
  }

  List<double> amounts(int n, {double base = 1000}) => [
    for (var i = 0; i < n; i++) base + i,
  ];

  /// What the page should list for [n] loads: newest (highest) first.
  List<String> newestFirst(int n, {double base = 1000}) => [
    for (var i = n - 1; i >= 0; i--) Fmt.money(base + i),
  ];

  group('header', () {
    testWidgets('equals the server stats, not the rows on screen', (
      tester,
    ) async {
      // 25 loads: the first page holds 20, so a header summed from loaded
      // rows would say 20 loads and a smaller total.
      final (repo, ds) = await seeded(t1: 25);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(find.text('Total loads'), findsOneWidget);
      expect(find.text('25'), findsOneWidget);
      expect(find.text(Fmt.money(25300)), findsOneWidget);
      expect(find.text('20'), findsNothing);
      // The list itself has only reached its first page.
      expect(find.text(end), findsNothing);
      expect(ds.loadsPageCalls, 1);
      expect(ds.truckStatsCalls, 1);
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
        'loadedAt': DateTime(2026, 5, 1).toIso8601String(),
      });
      expect(repo.loadsForTruck('t1'), hasLength(3), reason: 'memory is stale');

      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(find.text('4'), findsOneWidget);
      expect(find.text(Fmt.money(1000 + 1001 + 1002 + 500)), findsOneWidget);
    });

    testWidgets('a truck with no loads reads 0 and 0', (tester) async {
      final (repo, _) = await seeded(t1: 3, t2: 0);
      await pumpDetail(tester, repo, truckId: 't2');
      await tester.pumpAndSettle();

      expect(find.text('0'), findsOneWidget);
      expect(find.text(Fmt.money(0)), findsOneWidget);
      expect(
        find.text('No loads recorded for this truck yet.'),
        findsOneWidget,
      );
    });

    testWidgets('show … while loading, with the rows already listed', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      ds.statsGate = Completer<void>();
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(find.text('…'), findsNWidgets(2));
      expect(find.text('0'), findsNothing, reason: 'no premature zero');
      expect(
        find.text(Fmt.money(1002)),
        findsOneWidget,
        reason: 'rows are there',
      );

      ds.statsGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('…'), findsNothing);
      expect(find.text('3'), findsOneWidget);
    });

    testWidgets('show — when they cannot be read, and a pull recovers', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      ds.failStatsReads = true;
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(find.text('—'), findsNWidgets(2));
      expect(find.text('0'), findsNothing);
      expect(find.text('3'), findsNothing);
      expect(find.text(Fmt.money(1002)), findsOneWidget, reason: 'rows intact');

      ds.failStatsReads = false;
      await pull(tester);
      expect(find.text('—'), findsNothing);
      expect(find.text('3'), findsOneWidget);
    });
  });

  group('load history', () {
    testWidgets('lists only this truck\'s loads, newest first', (tester) async {
      final (repo, _) = await seeded(t1: 4, t2: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      final shown = await shownAmounts(tester, [
        ...amounts(4),
        ...amounts(3, base: 5000),
      ]);
      expect(shown, newestFirst(4));
      expect(find.text(end), findsOneWidget);

      // And the other truck shows its own.
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpDetail(tester, repo, truckId: 't2');
      await tester.pumpAndSettle();
      final other = await shownAmounts(tester, [
        ...amounts(4),
        ...amounts(3, base: 5000),
      ]);
      expect(other, newestFirst(3, base: 5000));
    });

    for (final total in [20, 21, 22]) {
      testWidgets('pages $total loads in order, each once', (tester) async {
        final (repo, ds) = await seeded(t1: total, t2: 2);
        await pumpDetail(tester, repo);
        await tester.pumpAndSettle();
        await scrollToBottom(tester);

        expect(find.text(end), findsOneWidget);
        final shown = await shownAmounts(tester, amounts(total));
        expect(shown, newestFirst(total));
        expect(shown.toSet(), hasLength(total), reason: 'no duplicates');
        // Exactly 20 needs one read (the 21st row never arrives); 21 and 22
        // need a second page.
        expect(ds.loadsPageCalls, total == 20 ? 1 : 2);
      });
    }

    testWidgets(
      'a failed next page shows the retry row; retry finishes the list',
      (tester) async {
        final (repo, ds) = await seeded(t1: 25);
        await pumpDetail(tester, repo);
        await tester.pumpAndSettle();

        ds.failPagedReads = true;
        await scrollToBottom(tester);

        expect(find.text(moreFailed), findsOneWidget);
        expect(find.widgetWithText(TextButton, 'Retry'), findsOneWidget);
        expect(find.text(end), findsNothing);

        ds.failPagedReads = false;
        await tester.tap(find.widgetWithText(TextButton, 'Retry'));
        await tester.pumpAndSettle();
        await scrollToBottom(tester);

        expect(find.text(end), findsOneWidget);
        expect(await shownAmounts(tester, amounts(25)), newestFirst(25));
      },
    );

    testWidgets('a failed first page shows Could not load with Retry', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      ds.failPagedReads = true;
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      expect(find.text('Could not load'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Retry'), findsOneWidget);
      // The header is its own read and still arrives.
      expect(find.text('3'), findsOneWidget);

      ds.failPagedReads = false;
      await tester.tap(find.widgetWithText(ElevatedButton, 'Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Could not load'), findsNothing);
      expect(find.text(Fmt.money(1002)), findsOneWidget);
    });

    testWidgets('the first page shows a spinner while it loads', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      ds.laterPageLatency = null;
      ds.loadsLatency = (_) => const Duration(seconds: 2);
      await pumpDetail(tester, repo);
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text(Fmt.money(1002)), findsOneWidget);
    });
  });

  group('delete confirmation', () {
    Future<void> tapDelete(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();
    }

    testWidgets('uses the stats count', (tester) async {
      final (repo, _) = await seeded(t1: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      await tapDelete(tester);

      expect(
        find.textContaining('Its 3 load(s) will show no truck until restored.'),
        findsOneWidget,
      );
    });

    testWidgets('a truck with no loads gets the short sentence', (
      tester,
    ) async {
      final (repo, _) = await seeded(t1: 3, t2: 0);
      await pumpDetail(tester, repo, truckId: 't2');
      await tester.pumpAndSettle();

      await tapDelete(tester);

      expect(
        find.text(
          'Delete "KL-02-BB-2222"? You can restore it from Recently deleted for 30 days.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('load(s)'), findsNothing);
    });

    testWidgets('drops the count when the stats failed, never claiming 0', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      ds.failStatsReads = true;
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      await tapDelete(tester);

      expect(
        find.textContaining('Its loads will show no truck until restored.'),
        findsOneWidget,
      );
      expect(find.textContaining('load(s)'), findsNothing);
      expect(find.textContaining('Its 0'), findsNothing);
    });

    testWidgets('drops the count while the stats are still loading', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      ds.statsGate = Completer<void>();
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      await tapDelete(tester);

      expect(
        find.textContaining('Its loads will show no truck until restored.'),
        findsOneWidget,
      );
      expect(find.textContaining('load(s)'), findsNothing);
      await tester.tap(find.text('Cancel'));
      ds.statsGate!.complete();
      await tester.pumpAndSettle();
    });
  });

  group('staying current', () {
    testWidgets('a load added elsewhere updates the header and the list', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();
      expect(find.text('3'), findsOneWidget);

      await seedTruckLoads(
        repo,
        truckId: 't1',
        count: 1,
        base: 9000,
        start: DateTime(2026, 6, 1),
      );
      // Not yet: the reload waits for the one-second window to close.
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('3'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(find.text('4'), findsOneWidget);
      expect(find.text(Fmt.money(3003 + 9000)), findsOneWidget);
      expect(
        await shownAmounts(tester, [
          1000,
          1001,
          1002,
          9000,
        ]).then((s) => s.first),
        Fmt.money(9000),
      );
      expect(ds.truckStatsCalls, 2);
    });

    testWidgets('a load deleted elsewhere leaves the header and the list', (
      tester,
    ) async {
      final (repo, _) = await seeded(t1: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();
      final loadId = repo.loads
          .firstWhere((l) => l.truckId == 't1' && l.totalAmount == 1002)
          .id;

      await repo.deleteLoad(loadId);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(find.text('2'), findsOneWidget);
      expect(find.text(Fmt.money(1000 + 1001)), findsOneWidget);
      expect(find.text(Fmt.money(1002)), findsNothing);
    });

    testWidgets('a burst of notifications causes ONE reload of each', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();
      final stats = ds.truckStatsCalls;
      final pages = ds.loadsPageCalls;

      for (var i = 0; i < 5; i++) {
        await repo.refresh();
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect(ds.truckStatsCalls, stats, reason: 'still inside the window');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      expect(ds.truckStatsCalls, stats + 1);
      expect(ds.loadsPageCalls, pages + 1);
      await tester.pump(const Duration(seconds: 5));
      expect(ds.truckStatsCalls, stats + 1);
      expect(ds.loadsPageCalls, pages + 1);
    });

    testWidgets('a failed background reload keeps header and rows, silently', (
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

      expect(find.text('3'), findsOneWidget);
      expect(find.text('—'), findsNothing);
      expect(find.text(Fmt.money(1002)), findsOneWidget);
      expect(find.text('simulated stats outage'), findsNothing);
      expect(find.text('simulated outage'), findsNothing);
    });

    testWidgets('leaving the page cancels a pending reload', (tester) async {
      final (repo, ds) = await seeded(t1: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();
      final stats = ds.truckStatsCalls;

      await repo.refresh();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));

      expect(ds.truckStatsCalls, stats);
      expect(tester.takeException(), isNull);
    });
  });

  group('pull-to-refresh', () {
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
      expect(find.text('3'), findsOneWidget);
      expect(find.text(Fmt.money(1002)), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a failed stats read toasts once and keeps the header', (
      tester,
    ) async {
      final (repo, ds) = await seeded(t1: 3);
      await pumpDetail(tester, repo);
      await tester.pumpAndSettle();

      ds.failStatsReads = true;
      await pull(tester);

      expect(find.text('simulated stats outage'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text(Fmt.money(1002)), findsOneWidget);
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
      expect(find.text('3'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('read-only', () {
    testWidgets('can scroll, page and pull, with no write controls', (
      tester,
    ) async {
      final (_, ds) = await seeded(t1: 22);
      final readOnly = QuarryRepository(ds, canWrite: false);
      await readOnly.init();

      await pumpDetail(tester, readOnly, role: AppRole.user);
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      expect(find.byIcon(Icons.delete_outline), findsNothing);
      expect(find.text('22'), findsOneWidget);

      await scrollToBottom(tester);
      expect(find.text(end), findsOneWidget);
      expect(await shownAmounts(tester, amounts(22)), newestFirst(22));

      ds.failStatsReads = true;
      await pull(tester);
      expect(find.text('simulated stats outage'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
