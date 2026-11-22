import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:laterite_app/core/data/local_store.dart';
import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/customers/model/customer.dart';
import 'package:laterite_app/features/dashboard/view/dashboard_page.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/products/model/product.dart';
import 'package:laterite_app/features/sales/view/sales_history_page.dart';
import 'package:laterite_app/features/trucks/model/truck.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

/// A data source that can lie about `overdue_customers`, so a test can tell the
/// server's number from one the page worked out itself.
class _TotalsSource extends FlakyReadDataSource {
  _TotalsSource(super.store);

  int? overdueOverride;
  bool dropOverdue = false;

  @override
  Future<Map<String, dynamic>> readDashboardTotals() async {
    final totals = await super.readDashboardTotals();
    if (dropOverdue) totals.remove('overdue_customers');
    if (overdueOverride != null) {
      totals['overdue_customers'] = overdueOverride;
    }
    return totals;
  }
}

/// The dashboard reads every figure and its six recent loads from the data
/// source in one go. Nothing on it comes from the repository's in-memory lists.
void main() {
  final now = DateTime.now();

  Future<(QuarryRepository, _TotalsSource)> buildRepo() async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.create();
    final ds = _TotalsSource(store);
    final repo = QuarryRepository(ds, canWrite: true);
    await repo.init();
    return (repo, ds);
  }

  /// A customer, a product and a truck, plus [loads] credit loads at distinct,
  /// increasing times (the last one created is the newest).
  Future<List<String>> seed(QuarryRepository repo, {int loads = 8}) async {
    await repo.saveProduct(
      Product(
        id: 'p1',
        name: 'Laterite',
        unit: MeasurementUnit.truckLoad,
        defaultRate: 100,
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    await repo.saveTruck(
      Truck(id: 't1', number: 'KL-01', createdAt: DateTime(2026, 1, 1)),
    );
    await repo.saveCustomer(
      Customer(
        id: 'c1',
        name: 'Alpha Traders',
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    final ids = <String>[];
    for (var i = 0; i < loads; i++) {
      final load = await repo.createLoad(
        customerId: 'c1',
        truckId: 't1',
        productId: 'p1',
        driverName: '',
        driverPhone: '',
        quantity: 1,
        unit: 'truckLoad',
        rate: 1000,
        totalAmount: 1000.0 + i,
        paymentStatus: PaymentStatus.credit,
        paymentMethod: PaymentMethod.cash,
        paidAmount: 0,
        // Oldest first, so load i is newer than load i - 1.
        loadedAt: now.subtract(Duration(hours: loads - i)),
      );
      ids.add(load.id);
    }
    return ids;
  }

  Future<void> pumpDashboard(WidgetTester tester, QuarryRepository repo) async {
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.superuser,
        child: const DashboardPage(),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The ids of the recent-load tiles, top to bottom.
  ///
  /// The page is a lazy list and everything on it scales with the screen
  /// height, so at any test size only some of the tiles are built at a time.
  /// This scrolls from the top to the bottom in half-screen steps, collecting
  /// the tiles it meets in order, then scrolls back to the top.
  Future<List<String>> shownLoadIds(WidgetTester tester) async {
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final ids = <String>[];
    var offset = 0.0;
    while (true) {
      position.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
      await tester.pump();
      final tiles =
          tester.widgetList<LoadListTile>(find.byType(LoadListTile)).toList()
            ..sort(
              (a, b) => tester
                  .getTopLeft(find.byWidget(a))
                  .dy
                  .compareTo(tester.getTopLeft(find.byWidget(b)).dy),
            );
      for (final t in tiles) {
        if (!ids.contains(t.load.id)) ids.add(t.load.id);
      }
      if (offset >= position.maxScrollExtent) break;
      offset += position.viewportDimension * 0.5;
    }
    position.jumpTo(0);
    await tester.pump();
    return ids;
  }

  Future<void> pull(WidgetTester tester) async {
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pumpAndSettle();
  }

  group('recent loads', () {
    testWidgets('are the six newest, newest first, from one page read', (
      tester,
    ) async {
      final (repo, ds) = await buildRepo();
      final ids = await seed(repo, loads: 8); // oldest .. newest
      await pumpDashboard(tester, repo);

      expect(
        await shownLoadIds(tester),
        ids.reversed.take(6).toList(),
        reason: 'the six newest, newest first',
      );
      expect(ds.loadsPageCalls, 1, reason: 'one page read on first load');
    });

    testWidgets('come from the data source, not from memory', (tester) async {
      final (repo, ds) = await buildRepo();
      final ids = await seed(repo, loads: 3);
      await pumpDashboard(tester, repo);
      expect(await shownLoadIds(tester), ids.reversed.toList());

      // A newer load saved straight to the data source: the repository's
      // memory has never heard of it.
      await ds.createLoad({
        'id': 'behind-the-back',
        'customerId': 'c1',
        'truckId': 't1',
        'productId': 'p1',
        'driverName': '',
        'driverPhone': '',
        'quantity': 1,
        'unit': 'truckLoad',
        'rate': 777,
        'totalAmount': 777,
        'paymentStatus': 'credit',
        'paymentMethod': 'cash',
        'paidAmount': 0,
        'notes': '',
        'loadedAt': now.add(const Duration(minutes: 5)).toIso8601String(),
      });
      expect(repo.loads.map((l) => l.id), isNot(contains('behind-the-back')));

      await pull(tester);

      expect((await shownLoadIds(tester)).first, 'behind-the-back');
    });

    testWidgets('with no loads the empty message shows', (tester) async {
      final (repo, _) = await buildRepo();
      await pumpDashboard(tester, repo);
      expect(find.byType(LoadListTile), findsNothing);
      expect(find.textContaining('No loads recorded yet'), findsOneWidget);
    });
  });

  group('overdue customers', () {
    testWidgets('are counted by the server (overdue_customers)', (
      tester,
    ) async {
      final (repo, ds) = await buildRepo();
      await seed(repo, loads: 2); // Alpha owes 2001: one customer by memory
      ds.overdueOverride = 7; // ...but the server says seven
      await pumpDashboard(tester, repo);

      expect(find.textContaining('across 7 customers'), findsOneWidget);
      expect(find.textContaining('across 1 customers'), findsNothing);
    });

    testWidgets('the real count flows through when nothing is overridden', (
      tester,
    ) async {
      final (repo, _) = await buildRepo();
      await seed(repo, loads: 2);
      await repo.saveCustomer(
        Customer(
          id: 'c2',
          name: 'Beta Movers',
          openingBalance: 40,
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      await repo.saveCustomer(
        Customer(
          id: 'c3',
          name: 'Gamma Paid',
          openingBalance: 0.5, // exactly the threshold: not overdue
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      await pumpDashboard(tester, repo);

      expect(find.textContaining('across 2 customers'), findsOneWidget);
    });

    testWidgets(
      'a reply without overdue_customers fails the load; figures stay',
      (tester) async {
        final (repo, ds) = await buildRepo();
        await seed(repo, loads: 2);
        await pumpDashboard(tester, repo);
        expect(find.textContaining('across 1 customers'), findsOneWidget);

        ds.dropOverdue = true;
        await repo.refresh(); // notifies
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        // Not "0 customers", and not the error screen: what was there stays.
        expect(find.textContaining('across 1 customers'), findsOneWidget);
        expect(find.text('Could not load'), findsNothing);
      },
    );
  });

  group('reloading', () {
    testWidgets('a failed reload keeps the figures and the rows, silently', (
      tester,
    ) async {
      final (repo, ds) = await buildRepo();
      final ids = await seed(repo, loads: 4);
      await pumpDashboard(tester, repo);
      expect(await shownLoadIds(tester), hasLength(4));
      final callsBefore = ds.dailySummaryCalls;

      ds.failSummaryReads = true;
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(ds.dailySummaryCalls, greaterThan(callsBefore), reason: 'tried');
      expect(
        await shownLoadIds(tester),
        ids.reversed.toList(),
        reason: 'rows kept',
      );
      expect(find.textContaining('across 1 customers'), findsOneWidget);
      expect(find.text('Could not load'), findsNothing);
      expect(
        find.text('simulated total outage'),
        findsNothing,
        reason: 'a background reload never toasts',
      );
    });

    testWidgets('a failed recent-loads read keeps all figures too', (
      tester,
    ) async {
      final (repo, ds) = await buildRepo();
      final ids = await seed(repo, loads: 4);
      await pumpDashboard(tester, repo);

      ds.failPagedReads = true;
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(await shownLoadIds(tester), ids.reversed.toList());
      expect(find.text('Could not load'), findsNothing);
    });

    testWidgets('a failed pull shows exactly ONE toast and keeps the page', (
      tester,
    ) async {
      final (repo, ds) = await buildRepo();
      final ids = await seed(repo, loads: 4);
      await pumpDashboard(tester, repo);

      ds.failPagedReads = true;
      await pull(tester);

      expect(find.text('simulated outage'), findsOneWidget);
      expect(await shownLoadIds(tester), ids.reversed.toList());
      await tester.pump(const Duration(seconds: 4)); // let the toast leave
    });

    testWidgets('the first load is immediate, not delayed by the window', (
      tester,
    ) async {
      final (repo, ds) = await buildRepo();
      await seed(repo, loads: 1);
      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.superuser,
          child: const DashboardPage(),
        ),
      );
      await tester.pump();

      expect(ds.dailySummaryCalls, 1, reason: 'asked straight away');
      await tester.pumpAndSettle();
      expect(ds.dailySummaryCalls, 1, reason: 'and only once');
    });

    testWidgets('a burst of notifications causes ONE fetch', (tester) async {
      final (repo, ds) = await buildRepo();
      await seed(repo, loads: 2);
      await pumpDashboard(tester, repo);
      final summaries = ds.dailySummaryCalls;
      final pages = ds.loadsPageCalls;

      // Five notifications in a row, as one user action can produce.
      for (var i = 0; i < 5; i++) {
        await repo.refresh();
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        ds.dailySummaryCalls,
        summaries,
        reason: 'still inside the window',
      );

      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(ds.dailySummaryCalls, summaries + 1, reason: 'one fetch');
      expect(ds.loadsPageCalls, pages + 1, reason: 'one recent-loads read');

      // And nothing more is pending.
      await tester.pump(const Duration(seconds: 5));
      expect(ds.dailySummaryCalls, summaries + 1);
    });

    testWidgets('a notification after the window opens a new one', (
      tester,
    ) async {
      final (repo, ds) = await buildRepo();
      await seed(repo, loads: 1);
      await pumpDashboard(tester, repo);
      final summaries = ds.dailySummaryCalls;

      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(ds.dailySummaryCalls, summaries + 2);
    });

    testWidgets('a new load shows up in the recent loads after the window', (
      tester,
    ) async {
      final (repo, _) = await buildRepo();
      final ids = await seed(repo, loads: 2);
      await pumpDashboard(tester, repo);
      expect(await shownLoadIds(tester), ids.reversed.toList());

      final created = await repo.createLoad(
        customerId: 'c1',
        truckId: 't1',
        productId: 'p1',
        driverName: '',
        driverPhone: '',
        quantity: 1,
        unit: 'truckLoad',
        rate: 5,
        totalAmount: 5,
        paymentStatus: PaymentStatus.credit,
        paymentMethod: PaymentMethod.cash,
        paidAmount: 0,
        loadedAt: now.add(const Duration(minutes: 1)),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect((await shownLoadIds(tester)).first, created.id);
      expect(await shownLoadIds(tester), hasLength(3));
    });

    testWidgets('leaving the page cancels a pending reload', (tester) async {
      final (repo, ds) = await buildRepo();
      await seed(repo, loads: 1);
      await pumpDashboard(tester, repo);
      final summaries = ds.dailySummaryCalls;

      await repo.refresh(); // opens the window
      await tester.pumpWidget(const SizedBox.shrink()); // page disposed
      await tester.pump(const Duration(seconds: 3));

      expect(ds.dailySummaryCalls, summaries, reason: 'no fetch after dispose');
      expect(tester.takeException(), isNull);
    });
  });
}
