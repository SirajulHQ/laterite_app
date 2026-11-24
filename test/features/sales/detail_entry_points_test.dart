import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printing/printing.dart';

import 'package:laterite_app/core/utils/formatters.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/customers/view/customer_detail_page.dart';
import 'package:laterite_app/features/dashboard/view/dashboard_page.dart';
import 'package:laterite_app/features/expenses/view/expenses_page.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/loading/view/load_form_page.dart';
import 'package:laterite_app/features/sales/view/load_detail_page.dart';
import 'package:laterite_app/features/sales/view/sales_history_page.dart';
import 'package:laterite_app/features/trucks/view/truck_detail_page.dart';

import '../../helpers/detail_host.dart';
import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// Every way into the load, challan and expense screens, with a record the
/// repository does NOT hold in memory (it was written straight to the data
/// source), to prove none of them depends on the in-memory list any more:
///
///   Sales History, the customer ledger, the truck screen, the dashboard's
///   recent loads, load detail to challan, the post-save challan, and the
///   expenses list.
///
/// A restore from Recently deleted has no screen of its own to open from; what
/// it does is bring a record back and notify, which the detail screens'
/// "restored afterwards comes back" tests cover.
void main() {
  Future<(QuarryRepository, FlakyReadDataSource)> seededWithServerLoad() async {
    final (repo, ds) = await buildFlakyRepository();
    await seedMasters(repo);
    await ds.createLoad(dataSourceLoad('server-only', total: 777));
    expect(repo.loadById('server-only'), isNull, reason: 'not in memory');
    return (repo, ds);
  }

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

  void expectLoadDetailOpen(WidgetTester tester) {
    expect(find.text('Load Details'), findsOneWidget);
    expect(find.text('This load no longer exists'), findsNothing);
    expect(find.text('Could not load'), findsNothing);
    expect(find.text('Challan LQ-2026-0001'), findsOneWidget);
    expect(find.text(Fmt.money(777)), findsWidgets);
  }

  testWidgets('Sales History tile opens its load', (tester) async {
    final (repo, _) = await seededWithServerLoad();
    await pumpScreen(tester, repo, const SalesHistoryPage());

    await tester.tap(find.byType(LoadListTile));
    await tester.pumpAndSettle();

    expectLoadDetailOpen(tester);
  });

  testWidgets('the customer ledger opens a load row', (tester) async {
    final (repo, _) = await seededWithServerLoad();
    await pumpScreen(tester, repo, const CustomerDetailPage(customerId: 'c1'));

    await tester.tap(find.text('Laterite'));
    await tester.pumpAndSettle();

    expectLoadDetailOpen(tester);
  });

  testWidgets('the truck screen opens a load', (tester) async {
    final (repo, _) = await seededWithServerLoad();
    await pumpScreen(tester, repo, const TruckDetailPage(truckId: 't1'));

    await tester.tap(find.text('Laterite'));
    await tester.pumpAndSettle();

    expectLoadDetailOpen(tester);
  });

  testWidgets('the dashboard\'s recent loads open a load', (tester) async {
    final (repo, _) = await seededWithServerLoad();
    await pumpScreen(tester, repo, const DashboardPage());

    await tester.scrollUntilVisible(
      find.byType(LoadListTile),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(LoadListTile));
    await tester.pumpAndSettle();

    expectLoadDetailOpen(tester);
  });

  testWidgets('load detail opens the challan', (tester) async {
    final (repo, ds) = await seededWithServerLoad();
    await pumpOpened(tester, repo, const LoadDetailPage(loadId: 'server-only'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Challan'));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(find.text('Delivery Challan'), findsOneWidget);
    expect(find.byType(PdfPreview), findsOneWidget);
    expect(find.text('This load no longer exists'), findsNothing);
    expect(
      ds.loadByIdCalls,
      greaterThanOrEqualTo(2),
      reason: 'the challan read it by id as well',
    );
  });

  testWidgets('saving a load opens its challan at once, then re-reads it', (
    tester,
  ) async {
    final (repo, ds) = await buildFlakyRepository();
    await seedMasters(repo);
    final template = (await seedTruckLoads(repo, count: 1)).single;
    // The challan's own read is held, so anything on screen is the row the
    // save handed over.
    await pumpOpened(tester, repo, LoadFormPage.duplicate(template));
    await tester.pumpAndSettle();
    final readsBefore = ds.loadByIdCalls;
    ds.byIdGate = Completer<void>();

    await tester.scrollUntilVisible(
      find.text('Record Load'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Record Load'));
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(find.text('Delivery Challan'), findsOneWidget);
    expect(
      find.byType(PdfPreview),
      findsOneWidget,
      reason: 'up before the read',
    );
    // (The preview draws its own spinner while it renders the PDF, so the
    // proof that the loader is not "loading" is that the preview exists.)
    expect(ds.loadByIdCalls, readsBefore + 1, reason: 're-read by id started');

    ds.byIdGate!.complete();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byType(PdfPreview), findsOneWidget);
    expect(find.text('Could not load'), findsNothing);
    expect(
      (await ds.readLoads()),
      hasLength(2),
      reason: 'a new load was saved',
    );
  });

  testWidgets('the expenses list opens an expense', (tester) async {
    final (repo, ds) = await buildFlakyRepository();
    await ds.writeExpenses([dataSourceExpense('server-only')]);
    expect(repo.expenseById('server-only'), isNull, reason: 'not in memory');
    await pumpScreen(tester, repo, const ExpensesPage());

    await tester.tap(find.text('Diesel - 40L'));
    await tester.pumpAndSettle();

    expect(find.text('Expense'), findsOneWidget);
    expect(find.text('This expense no longer exists'), findsNothing);
    expect(find.text('Details'), findsOneWidget);
  });
}
