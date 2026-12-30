import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/customers/model/customer.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/products/model/product.dart';
import 'package:quarry_manager/features/sales/view/sales_history_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

/// Widget tests for [SalesHistoryPage] search, refresh, and pull-to-refresh.
void main() {
  Future<void> addCustomer(QuarryRepository repo, String id, String name) =>
      repo.saveCustomer(
        Customer(id: id, name: name, createdAt: DateTime(2026, 1, 1)),
      );

  Future<void> addLoad(
    QuarryRepository repo,
    String customerId, {
    DateTime? at,
    String productId = 'p1',
    double quantity = 1,
    String unit = 'truckLoad',
    double total = 1000,
  }) => repo.createLoad(
    customerId: customerId,
    truckId: 't1',
    productId: productId,
    driverName: '',
    driverPhone: '',
    quantity: quantity,
    unit: unit,
    rate: total,
    totalAmount: total,
    paymentStatus: PaymentStatus.credit,
    paymentMethod: PaymentMethod.cash,
    paidAmount: 0,
    loadedAt: at ?? DateTime(2026, 4, 1),
  );

  /// A repository over a data source whose reads can fail or lag, holding one
  /// product and the given customers (one load each).
  Future<(QuarryRepository, FlakyReadDataSource)> seeded(
    List<String> customerNames,
  ) async {
    final (repo, ds) = await buildFlakyRepository();
    await repo.saveProduct(
      Product(
        id: 'p1',
        name: 'Laterite',
        unit: MeasurementUnit.truckLoad,
        defaultRate: 100,
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    var i = 0;
    for (final name in customerNames) {
      await addCustomer(repo, 'c$i', name);
      await addLoad(repo, 'c$i', at: DateTime(2026, 4, 1 + i));
      i++;
    }
    return (repo, ds);
  }

  Future<void> pumpPage(
    WidgetTester tester,
    QuarryRepository repo, {
    AppRole role = AppRole.superuser,
  }) async {
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: role,
        child: const SalesHistoryPage(),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Drags the list down far enough to trigger the RefreshIndicator.
  Future<void> pull(WidgetTester tester) async {
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pumpAndSettle();
  }

  /// Lets a toast's own 3 s auto-close timer run out before the test ends.
  Future<void> flushToast(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 4));

  group('filtered total quantity unit', () {
    testWidgets('labels a single-unit quantity with that unit', (tester) async {
      final (repo, _) = await seeded(['Alpha Traders']);

      await pumpPage(tester, repo);

      expect(find.text('1 loads · 1 loads'), findsOneWidget);
    });

    testWidgets('labels a mixed-unit quantity as total quantity', (
      tester,
    ) async {
      final (repo, _) = await seeded(['Alpha Traders']);
      await repo.saveProduct(
        Product(
          id: 'p2',
          name: 'Blue Metal',
          unit: MeasurementUnit.tonnes,
          defaultRate: 900,
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      await addLoad(
        repo,
        'c0',
        productId: 'p2',
        quantity: 2,
        unit: 'tonnes',
        total: 1800,
      );

      await pumpPage(tester, repo);

      expect(find.text('2 loads · 3 total quantity'), findsOneWidget);
    });
  });

  group('search', () {
    testWidgets('waits 300 ms after the last keystroke, then makes ONE '
        'request', (tester) async {
      final (repo, ds) = await seeded(['Alpha Traders']);
      await pumpPage(tester, repo);
      final before = ds.loadsPageCalls;

      // Three keystrokes, each well inside the debounce window of the last.
      await tester.enterText(find.byType(TextField), 'q');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(find.byType(TextField), 'qq');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(find.byType(TextField), 'qqq');
      await tester.pump(const Duration(milliseconds: 250));
      expect(ds.loadsPageCalls, before, reason: 'nothing requested yet');

      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(ds.loadsPageCalls, before + 1, reason: 'one request, not three');
      expect(ds.lastLoadsSearch, 'qqq', reason: 'for the FINAL text');
    });

    testWidgets('leaving the page cancels a pending search', (tester) async {
      final (repo, ds) = await seeded(['Alpha Traders']);
      await pumpPage(tester, repo);
      final before = ds.loadsPageCalls;

      await tester.enterText(find.byType(TextField), 'qqq');
      await tester.pump(const Duration(milliseconds: 100));
      // Tear the page down with the timer still pending.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));

      expect(ds.loadsPageCalls, before, reason: 'the timer was cancelled');
    });

    testWidgets('a fast typist ends on the final search even when an earlier '
        'request is still running and replies last', (tester) async {
      final (repo, ds) = await seeded(['Aaa Traders', 'Bbb Movers']);
      ds.loadsLatency = (call) => switch (call) {
        2 => const Duration(milliseconds: 900),
        3 => const Duration(milliseconds: 50),
        _ => null,
      };
      await pumpPage(tester, repo);
      expect(find.text('Aaa Traders'), findsOneWidget);
      expect(find.text('Bbb Movers'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'aaa');
      await tester.pump(const Duration(milliseconds: 350)); // request 2 starts
      await tester.enterText(find.byType(TextField), 'bbb');
      await tester.pump(const Duration(milliseconds: 350)); // request 3 starts
      expect(ds.loadsPageCalls, 3, reason: 'the newer request really ran');

      await tester.pump(const Duration(milliseconds: 200)); // 3 replies
      expect(find.text('Bbb Movers'), findsOneWidget);
      expect(find.text('Aaa Traders'), findsNothing);

      // Now the stale "aaa" reply arrives. It must not replace the list.
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Bbb Movers'), findsOneWidget);
      expect(find.text('Aaa Traders'), findsNothing);
    });
  });

  group('quiet background refresh when the repository changes', () {
    testWidgets('a burst of changes causes exactly ONE refresh, and it never '
        'repeats', (tester) async {
      final (repo, ds) = await seeded(['Alpha Traders']);
      await pumpPage(tester, repo);
      final before = ds.loadsPageCalls;

      await addCustomer(repo, 'cN', 'Newcomer Co');
      await addLoad(repo, 'cN', at: DateTime(2026, 4, 20));
      await addCustomer(repo, 'cM', 'Another Co');

      await tester.pump(const Duration(milliseconds: 900));
      expect(ds.loadsPageCalls, before, reason: 'the 1 s window is still open');

      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(
        ds.loadsPageCalls,
        before + 1,
        reason: 'one refresh for the burst',
      );
      expect(find.text('Newcomer Co'), findsOneWidget);

      await tester.pump(const Duration(seconds: 30));
      expect(ds.loadsPageCalls, before + 1, reason: 'no loop');
    });

    testWidgets('a second burst later causes exactly one more refresh', (
      tester,
    ) async {
      final (repo, ds) = await seeded(['Alpha Traders']);
      await pumpPage(tester, repo);
      final before = ds.loadsPageCalls;

      await addCustomer(repo, 'c1', 'First Co');
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(ds.loadsPageCalls, before + 1);

      await addCustomer(repo, 'c2', 'Second Co');
      await addCustomer(repo, 'c3', 'Third Co');
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(ds.loadsPageCalls, before + 2);
    });

    testWidgets('is skipped when a user-driven load started after the '
        'change (that load already read the new data)', (tester) async {
      final (repo, ds) = await seeded(['Alpha Traders']);
      await pumpPage(tester, repo);
      final before = ds.loadsPageCalls;

      await addCustomer(repo, 'cN', 'Newcomer Co'); // the change, at t = 0
      await tester.enterText(find.byType(TextField), 'qqq');
      await tester.pump(const Duration(milliseconds: 350)); // loadFirst starts
      await tester.pumpAndSettle();
      expect(ds.loadsPageCalls, before + 1, reason: 'the user-driven load');

      // The window closes; the refresh sees a newer loadFirst and stands down.
      await tester.pump(const Duration(seconds: 3));
      expect(ds.loadsPageCalls, before + 1, reason: 'no extra refresh');
    });

    testWidgets('waits for a page load that began before the change, then '
        'refreshes once', (tester) async {
      final (repo, ds) = await seeded([
        for (var i = 0; i < 25; i++) 'Customer ${i.toString().padLeft(2, '0')}',
      ]);
      ds.laterPageLatency = const Duration(milliseconds: 2500);
      await pumpPage(tester, repo);
      final before = ds.loadsPageCalls;

      // Scroll to the end: the next page starts loading (and takes 2.5 s).
      await tester.drag(find.byType(ListView).first, const Offset(0, -4000));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(ds.loadsPageCalls, before + 1, reason: 'the next page is loading');

      // A change arrives while that page is still on its way.
      await addCustomer(repo, 'cN', 'Newcomer Co');
      await tester.pump(const Duration(milliseconds: 1500));
      expect(
        ds.loadsPageCalls,
        before + 1,
        reason: 'the refresh did not knock the running page load aside',
      );

      // The page finishes; the refresh then runs, once.
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(ds.loadsPageCalls, before + 2);
    });

    testWidgets('a failing background refresh is silent and leaves the list '
        'alone', (tester) async {
      final (repo, ds) = await seeded(['Alpha Traders']);
      await pumpPage(tester, repo);
      expect(find.text('Alpha Traders'), findsOneWidget);

      ds.failPagedReads = true;
      await addCustomer(repo, 'cN', 'Newcomer Co');
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(find.text('Alpha Traders'), findsOneWidget);
      expect(find.text('simulated outage'), findsNothing, reason: 'no toast');
      expect(find.text('Could not load'), findsNothing);
    });

    testWidgets('stops listening when the page is gone', (tester) async {
      final (repo, ds) = await seeded(['Alpha Traders']);
      await pumpPage(tester, repo);
      final before = ds.loadsPageCalls;

      await tester.pumpWidget(const SizedBox.shrink());
      await addCustomer(repo, 'cN', 'Newcomer Co');
      await tester.pump(const Duration(seconds: 3));

      expect(ds.loadsPageCalls, before);
    });
  });

  group('pull-to-refresh', () {
    testWidgets('works on an empty list', (tester) async {
      final (repo, ds) = await seeded([]);
      await pumpPage(tester, repo);
      expect(find.text('No matching loads'), findsOneWidget);
      final before = ds.loadsPageCalls;

      await addCustomer(repo, 'c9', 'Arrived Elsewhere');
      await addLoad(repo, 'c9');
      await pull(tester);

      expect(ds.loadsPageCalls, greaterThan(before));
      expect(find.text('Arrived Elsewhere'), findsOneWidget);
      expect(find.text('No matching loads'), findsNothing);
    });

    testWidgets('on an empty list that fails: ONE toast, the empty state '
        'stays', (tester) async {
      final (repo, ds) = await seeded([]);
      await pumpPage(tester, repo);
      ds.failPagedReads = true;

      await pull(tester);

      expect(find.text('simulated outage'), findsOneWidget);
      expect(find.text('No matching loads'), findsOneWidget);
      await flushToast(tester);
    });

    testWidgets('works from the error state and recovers when the network '
        'is back', (tester) async {
      final (repo, ds) = await seeded(['Alpha Traders']);
      ds.failPagedReads = true;
      await pumpPage(tester, repo);
      expect(find.text('Could not load'), findsOneWidget);

      ds.failPagedReads = false;
      await pull(tester);

      expect(find.text('Could not load'), findsNothing);
      expect(find.text('Alpha Traders'), findsOneWidget);
    });

    testWidgets('from the error state while still offline: ONE toast, the '
        'error state stays', (tester) async {
      final (repo, ds) = await seeded(['Alpha Traders']);
      ds.failPagedReads = true;
      await pumpPage(tester, repo);

      await pull(tester);

      expect(find.text('simulated outage'), findsOneWidget);
      expect(find.text('Could not load'), findsOneWidget);
      await flushToast(tester);
    });

    testWidgets('with rows on screen a failed pull keeps every row and shows '
        'ONE toast', (tester) async {
      final (repo, ds) = await seeded(['Alpha Traders', 'Beta Movers']);
      await pumpPage(tester, repo);
      expect(find.text('Alpha Traders'), findsOneWidget);
      expect(find.text('Beta Movers'), findsOneWidget);

      ds.failPagedReads = true;
      await pull(tester);

      expect(find.text('Alpha Traders'), findsOneWidget);
      expect(find.text('Beta Movers'), findsOneWidget);
      expect(find.text('simulated outage'), findsOneWidget);
      expect(find.text('Could not load'), findsNothing);
      await flushToast(tester);
    });

    testWidgets('with rows on screen a successful pull shows what changed', (
      tester,
    ) async {
      final (repo, ds) = await seeded(['Alpha Traders']);
      await pumpPage(tester, repo);

      await addCustomer(repo, 'cN', 'Newcomer Co');
      await addLoad(repo, 'cN', at: DateTime(2026, 4, 25));
      await pull(tester);

      expect(find.text('Newcomer Co'), findsOneWidget);
      expect(ds.loadsPageCalls, greaterThanOrEqualTo(2));
    });

    testWidgets('a read-only session can pull too', (tester) async {
      final (repo, _) = await seeded(['Alpha Traders']);
      await pumpPage(tester, repo, role: AppRole.user);
      await addCustomer(repo, 'cN', 'Newcomer Co');
      await addLoad(repo, 'cN', at: DateTime(2026, 4, 25));

      await pull(tester);

      expect(find.text('Newcomer Co'), findsOneWidget);
    });
  });
}
