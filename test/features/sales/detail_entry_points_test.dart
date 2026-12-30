import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quarry_manager/core/utils/formatters.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/customers/view/customer_detail_page.dart';
import 'package:quarry_manager/features/dashboard/view/dashboard_page.dart';
import 'package:quarry_manager/features/expenses/view/expenses_page.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/sales/view/load_form_page.dart';
import 'package:quarry_manager/features/sales/view/load_detail_page.dart';
import 'package:quarry_manager/features/sales/view/sales_history_page.dart';
import 'package:quarry_manager/features/sales/widgets/load_list_tile.dart';
import 'package:quarry_manager/features/trucks/view/truck_detail_page.dart';

import '../../helpers/detail_host.dart';
import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// Verifies detail entry points read directly by id rather than from memory.
void main() {
  Future<(QuarryRepository, FlakyReadDataSource)> seededWithServerLoad() async {
    final (repo, ds) = await buildFlakyRepository();
    await seedMasters(repo);
    await ds.createLoad(dataSourceLoad('server-only', total: 777));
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
    expect(find.textContaining('Load #'), findsOneWidget);
    expect(find.text('This load no longer exists'), findsNothing);
    expect(find.text('Could not load'), findsNothing);
    expect(find.text('#LQ-2026-0001'), findsOneWidget);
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

    // The merged Ledger tab lists a load as a tappable statement row; its
    // product name sits in the row subtitle.
    await tester.tap(find.text('Ledger'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Laterite'));
    await tester.pumpAndSettle();

    expectLoadDetailOpen(tester);
  });

  testWidgets('the truck screen opens a load', (tester) async {
    final (repo, _) = await seededWithServerLoad();
    await pumpScreen(tester, repo, const TruckDetailPage(truckId: 't1'));

    // A Recent Trips row is titled by its customer and challan.
    await tester.tap(find.textContaining('Alpha Traders'));
    await tester.pumpAndSettle();

    expectLoadDetailOpen(tester);
  });

  testWidgets('the dashboard\'s recent loads open a load', (tester) async {
    final (repo, _) = await seededWithServerLoad();
    await pumpScreen(tester, repo, const DashboardPage());

    await tester.ensureVisible(find.byType(LoadListTile));
    await tester.pumpAndSettle();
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
    expect(find.byKey(const ValueKey('challan-document')), findsOneWidget);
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
    await pumpOpened(tester, repo, LoadFormPage.duplicate(template));
    await tester.pumpAndSettle();
    final readsBefore = ds.loadByIdCalls;
    ds.byIdGate = Completer<void>();

    await tester.tap(find.text('Save & Generate Challan'));
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(find.text('Delivery Challan'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('challan-document')),
      findsOneWidget,
      reason: 'up before the read',
    );
    expect(ds.loadByIdCalls, readsBefore + 1, reason: 're-read by id started');

    ds.byIdGate!.complete();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byKey(const ValueKey('challan-document')), findsOneWidget);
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
    await pumpScreen(tester, repo, const ExpensesPage());

    await tester.tap(find.text('Diesel - 40L'));
    await tester.pumpAndSettle();

    expect(find.text('Expense'), findsOneWidget);
    expect(find.text('This expense no longer exists'), findsNothing);
    expect(find.text('Amount Paid'), findsOneWidget);
    expect(find.text('Paid To'), findsOneWidget);
    expect(find.text('Diesel - 40L'), findsOneWidget);
  });
}
