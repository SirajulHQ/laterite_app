import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/core/utils/formatters.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/customers/model/customer.dart';
import 'package:laterite_app/features/customers/view/customers_page.dart';
import 'package:laterite_app/features/dashboard/view/dashboard_page.dart';
import 'package:laterite_app/features/labour/model/labour.dart';
import 'package:laterite_app/features/labour/view/labour_page.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/products/model/product.dart';
import 'package:laterite_app/features/products/view/products_page.dart';
import 'package:laterite_app/features/reports/view/reports_page.dart';
import 'package:laterite_app/features/trucks/model/truck.dart';
import 'package:laterite_app/features/trucks/view/trucks_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

/// Pull-to-refresh on the plain list screens and the figures screens.
///
/// The two things that were wrong: a list shorter than the screen could not be
/// pulled at all (no always-scrollable physics), and the dashboard and Daily
/// Report swallowed their own errors, so the pull never showed a toast.
///
/// The way these tests tell whether a pull really ran: they switch the
/// "network" off first, pull, and look for the error toast. A pull that never
/// started shows no toast, so a short list that cannot be pulled fails here.
void main() {
  Future<void> pull(WidgetTester tester) async {
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pumpAndSettle();
  }

  Future<void> flushToast(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 4));

  Future<void> pumpScreen(
    WidgetTester tester,
    QuarryRepository repo,
    Widget screen,
  ) async {
    await tester.pumpWidget(
      wrapWithScopes(repository: repo, role: AppRole.superuser, child: screen),
    );
    await tester.pumpAndSettle();
  }

  Future<void> addCustomer(QuarryRepository repo, String id, String name) =>
      repo.saveCustomer(
        Customer(id: id, name: name, createdAt: DateTime(2026, 1, 1)),
      );

  Future<void> addTodayLoad(QuarryRepository repo, {double total = 1234}) =>
      repo.createLoad(
        customerId: 'c1',
        truckId: 't1',
        productId: 'p1',
        driverName: '',
        driverPhone: '',
        quantity: 1,
        unit: 'truckLoad',
        rate: total,
        totalAmount: total,
        paymentStatus: PaymentStatus.credit,
        paymentMethod: PaymentMethod.cash,
        paidAmount: 0,
        loadedAt: DateTime.now(),
      );

  group('a list shorter than the screen can be pulled', () {
    testWidgets('Trucks', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      for (final n in ['KL-01-AA-1111', 'KL-01-BB-2222']) {
        await repo.saveTruck(
          Truck(id: n, number: n, createdAt: DateTime(2026, 1, 1)),
        );
      }
      await pumpScreen(tester, repo, const TrucksPage());
      expect(find.text('KL-01-AA-1111'), findsOneWidget);

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.text('KL-01-AA-1111'), findsOneWidget, reason: 'list kept');
      expect(find.text('KL-01-BB-2222'), findsOneWidget);
      await flushToast(tester);
    });

    testWidgets('Products', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      for (final n in ['Laterite 6 inch', 'Laterite 8 inch']) {
        await repo.saveProduct(
          Product(
            id: n,
            name: n,
            unit: MeasurementUnit.truckLoad,
            defaultRate: 100,
            createdAt: DateTime(2026, 1, 1),
          ),
        );
      }
      await pumpScreen(tester, repo, const ProductsPage());
      expect(find.text('Laterite 6 inch'), findsOneWidget);

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.text('Laterite 6 inch'), findsOneWidget, reason: 'list kept');
      await flushToast(tester);
    });

    testWidgets('Labour', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      for (final n in ['Ramesh', 'Suresh']) {
        await repo.saveLabour(
          Labour(id: n, name: n, salary: 1000, createdAt: DateTime(2026, 1, 1)),
        );
      }
      await pumpScreen(tester, repo, const LabourPage());
      expect(find.text('Ramesh'), findsOneWidget);

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.text('Ramesh'), findsOneWidget, reason: 'list kept');
      await flushToast(tester);
    });

    testWidgets('Customers: a repository reload failure is the one toast', (
      tester,
    ) async {
      final (repo, ds) = await buildFlakyRepository();
      await addCustomer(repo, 'c1', 'Alpha Traders');
      await addCustomer(repo, 'c2', 'Beta Movers');
      await pumpScreen(tester, repo, const CustomersPage());
      expect(find.text('Alpha Traders'), findsOneWidget);

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.text('Alpha Traders'), findsOneWidget, reason: 'list kept');
      await flushToast(tester);
    });

    testWidgets('Customers: a balance failure is reported (it used to be '
        'swallowed) and the list stays', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await addCustomer(repo, 'c1', 'Alpha Traders');
      await addCustomer(repo, 'c2', 'Beta Movers');
      await pumpScreen(tester, repo, const CustomersPage());

      ds.failSummaryReads = true;
      await pull(tester);

      expect(find.text('simulated total outage'), findsOneWidget);
      expect(find.text('Alpha Traders'), findsOneWidget);
      await flushToast(tester);
    });

    testWidgets('Customers: when both fail there is still ONE toast (the '
        'reload\'s)', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await addCustomer(repo, 'c1', 'Alpha Traders');
      await pumpScreen(tester, repo, const CustomersPage());

      ds.failMasterReads = true;
      ds.failSummaryReads = true;
      await pull(tester);

      // Each new toast replaces the last, so seeing the first and not the
      // second proves the second was never raised.
      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.text('simulated total outage'), findsNothing);
      await flushToast(tester);
    });
  });

  group('empty and no-match states can be pulled', () {
    testWidgets('Labour with a search that matches nobody', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.saveLabour(
        Labour(
          id: 'l1',
          name: 'Ramesh',
          salary: 1000,
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      await pumpScreen(tester, repo, const LabourPage());
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('No matches'), findsOneWidget);

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.text('No matches'), findsOneWidget);
      await flushToast(tester);
    });

    testWidgets('Customers with no customers', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await pumpScreen(tester, repo, const CustomersPage());
      expect(find.text('No customers found'), findsOneWidget);

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      await flushToast(tester);
    });
  });

  group('Dashboard', () {
    testWidgets('a failed pull keeps the figures and shows ONE toast (it used '
        'to show none)', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await addTodayLoad(repo);
      await pumpScreen(tester, repo, const DashboardPage());
      expect(find.text(Fmt.money(1234)), findsWidgets);

      ds.failSummaryReads = true;
      await pull(tester);

      expect(find.text('simulated total outage'), findsOneWidget);
      expect(find.text(Fmt.money(1234)), findsWidgets, reason: 'figures kept');
      await flushToast(tester);
    });

    testWidgets('can be pulled out of the error state', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await addTodayLoad(repo);
      ds.failSummaryReads = true;
      await pumpScreen(tester, repo, const DashboardPage());
      expect(find.text('Could not load'), findsOneWidget);

      ds.failSummaryReads = false;
      await pull(tester);

      expect(find.text('Could not load'), findsNothing);
      expect(find.text(Fmt.money(1234)), findsWidgets);
    });

    testWidgets('a change that lands while the dashboard is loading is not '
        'dropped: the screen ends on the NEW figures', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      // The first read is slow, and it computes its answer when it STARTS, so
      // its late reply describes the world before the load below was saved.
      ds.dailySummaryLatency = (call) =>
          call == 1 ? const Duration(seconds: 2) : null;
      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.superuser,
          child: const DashboardPage(),
        ),
      );
      await tester.pump(); // request 1 is now in flight

      await addTodayLoad(repo); // notifies; the dashboard will ask again (2)
      // The dashboard gathers a burst of notifications into one reload one
      // second later, which is still before the slow first reply (2 s).
      await tester.pump(const Duration(milliseconds: 1100)); // request 2 starts
      expect(ds.dailySummaryCalls, 2, reason: 'the second request really ran');
      await tester.pump(const Duration(milliseconds: 100)); // ...and replies
      expect(find.text(Fmt.money(1234)), findsWidgets);

      // The stale first reply lands. It must not roll the figures back.
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text(Fmt.money(1234)), findsWidgets);
    });
  });

  group('Daily Report', () {
    testWidgets('a failed pull keeps the figures and shows ONE toast (it used '
        'to show none)', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await addTodayLoad(repo);
      await pumpScreen(tester, repo, const ReportsPage());
      expect(find.text(Fmt.money(1234)), findsWidgets);

      ds.failSummaryReads = true;
      await pull(tester);

      expect(find.text('simulated total outage'), findsOneWidget);
      expect(find.text(Fmt.money(1234)), findsWidgets, reason: 'figures kept');
      await flushToast(tester);
    });

    testWidgets('can be pulled out of the error state', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await addTodayLoad(repo);
      ds.failSummaryReads = true;
      await pumpScreen(tester, repo, const ReportsPage());
      expect(find.text('Could not load'), findsOneWidget);

      ds.failSummaryReads = false;
      await pull(tester);

      expect(find.text('Could not load'), findsNothing);
      expect(find.text(Fmt.money(1234)), findsWidgets);
    });
  });
}
