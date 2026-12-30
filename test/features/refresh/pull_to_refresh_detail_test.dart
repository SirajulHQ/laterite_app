import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/quarry_time.dart';
import 'package:quarry_manager/features/activity_log/view/activity_log_page.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/customers/model/customer.dart';
import 'package:quarry_manager/features/expenses/model/expense.dart';
import 'package:quarry_manager/features/expenses/view/expense_detail_page.dart';
import 'package:quarry_manager/features/labour/model/labour.dart';
import 'package:quarry_manager/features/labour/view/labour_detail_page.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/products/model/product.dart';
import 'package:quarry_manager/features/recently_deleted/view/recently_deleted_page.dart';
import 'package:quarry_manager/features/sales/view/load_detail_page.dart';
import 'package:quarry_manager/features/trucks/model/truck.dart';
import 'package:quarry_manager/features/trucks/view/truck_detail_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

/// Pull-to-refresh tests for Recently Deleted, Activity Log, and detail screens.
void main() {
  Future<void> pull(WidgetTester tester) async {
    await tester.drag(find.byType(ListView).last, const Offset(0, 400));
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

  Map<String, dynamic> deletedRow(String id, String label) => {
    'entity': 'customer',
    'tbl': 'customers',
    'record_id': id,
    'label': label,
    'detail': '',
    'deleted_at': '2026-04-01T06:00:00Z',
    'deleted_by': null,
    'deleted_by_name': null,
  };

  Map<String, dynamic> auditRow(int id, String table, String name) => {
    'id': id,
    'actor_id': 'u1',
    'actor_name': 'Asha',
    'action': 'insert',
    'table_name': table,
    'record_id': 'r$id',
    'old_data': null,
    'new_data': {'name': name},
    'created_at': '2026-04-01T06:00:00Z',
  };

  /// The sentence the Activity Log shows for [row] (an insert by Asha). The
  /// page draws it as one rich-text line, so it is matched on its plain text.
  String sentenceFor(Map<String, dynamic> row) {
    final table = row['table_name'] as String;
    final noun = table == 'customers' ? 'customer' : 'load';
    final name = table == 'customers'
        ? ' ${(row['new_data'] as Map)['name']}'
        : '';
    return 'Asha added $noun$name';
  }

  Finder sentence(Map<String, dynamic> row) {
    final text = sentenceFor(row);
    return find.byWidgetPredicate(
      (w) => w is RichText && w.text.toPlainText() == text,
    );
  }

  group('Recently Deleted', () {
    testWidgets('a failed pull keeps the list and shows ONE toast (it used to '
        'replace the list with an error)', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      ds.deletedRows = [deletedRow('a', 'Old Customer')];
      await pumpScreen(tester, repo, const RecentlyDeletedPage());
      expect(find.textContaining('Old Customer'), findsOneWidget);

      ds.failAdminReads = true;
      await pull(tester);

      expect(
        find.textContaining('Old Customer'),
        findsOneWidget,
        reason: 'list kept',
      );
      expect(find.text('Could not load'), findsNothing);
      expect(find.text('simulated admin outage'), findsOneWidget);
      await flushToast(tester);
    });

    testWidgets('can be pulled out of the error state', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      ds.deletedRows = [deletedRow('a', 'Old Customer')];
      ds.failAdminReads = true;
      await pumpScreen(tester, repo, const RecentlyDeletedPage());
      expect(find.text('Could not load'), findsOneWidget);

      await pull(tester);
      expect(find.text('Could not load'), findsOneWidget);
      expect(find.text('simulated admin outage'), findsNWidgets(2));
      await flushToast(tester);

      ds.failAdminReads = false;
      await pull(tester);
      expect(find.text('Could not load'), findsNothing);
      expect(find.textContaining('Old Customer'), findsOneWidget);
    });

    testWidgets('can be pulled while empty and picks up what was deleted '
        'elsewhere', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await pumpScreen(tester, repo, const RecentlyDeletedPage());
      expect(find.textContaining('Nothing deleted'), findsOneWidget);

      ds.deletedRows = [deletedRow('a', 'Just Deleted')];
      await pull(tester);

      expect(find.textContaining('Nothing deleted'), findsNothing);
      expect(find.textContaining('Just Deleted'), findsOneWidget);
    });
  });

  group('Activity Log', () {
    testWidgets('a failed pull keeps the entries and shows ONE toast (it used '
        'to clear them first and say nothing)', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      final row = auditRow(1, 'customers', 'Alpha Traders');
      ds.auditRows = [row];
      await pumpScreen(tester, repo, const ActivityLogPage());
      expect(sentence(row), findsOneWidget);

      ds.failAdminReads = true;
      await pull(tester);

      expect(sentence(row), findsOneWidget, reason: 'kept');
      expect(find.text('Could not load'), findsNothing);
      expect(find.text('simulated admin outage'), findsOneWidget);
      await flushToast(tester);
    });

    testWidgets('a successful pull shows what was added, and the pull spinner '
        'is gone when it finishes (it used to return before the fetch)', (
      tester,
    ) async {
      final (repo, ds) = await buildFlakyRepository();
      final first = auditRow(1, 'customers', 'Alpha Traders');
      ds.auditRows = [first];
      await pumpScreen(tester, repo, const ActivityLogPage());

      final second = auditRow(2, 'customers', 'Beta Movers');
      ds.auditRows = [second, first];
      await pull(tester);

      expect(sentence(second), findsOneWidget);
      expect(sentence(first), findsOneWidget);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
    });

    testWidgets('can be pulled from the error state', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      final row = auditRow(1, 'customers', 'Alpha Traders');
      ds.auditRows = [row];
      ds.failAdminReads = true;
      await pumpScreen(tester, repo, const ActivityLogPage());
      expect(find.text('Could not load'), findsOneWidget);

      ds.failAdminReads = false;
      await pull(tester);

      expect(find.text('Could not load'), findsNothing);
      expect(sentence(row), findsOneWidget);
    });

    testWidgets('changing the filter while a page is loading ends on the NEW '
        'filter, never on the old one\'s rows', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      final customer = auditRow(1, 'customers', 'Alpha Traders');
      final load = auditRow(2, 'loads', 'Some Load');
      ds.auditRows = [load, customer];
      ds.auditLatency = (call) =>
          call == 1 ? const Duration(milliseconds: 800) : null;
      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.superuser,
          child: const ActivityLogPage(),
        ),
      );
      await tester.pump(); // request 1 is in flight

      await tester.tap(find.text('All Entities'));
      await tester.pump(); // the sheet route starts its slide-in
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Customers'));
      await tester.pump();
      await tester.tap(find.text('Apply Filters'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(ds.auditCalls, 2, reason: 'the filter change really requested');
      expect(sentence(customer), findsOneWidget);

      // Now the stale, unfiltered reply lands.
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(sentence(customer), findsOneWidget);
      expect(
        sentence(load),
        findsNothing,
        reason: 'a load must not appear under the Customers filter',
      );
    });
  });

  group('detail screens', () {
    Customer customer([String name = 'Alpha Traders']) =>
        Customer(id: 'c1', name: name, createdAt: DateTime(2026, 1, 1));

    Truck truck([String number = 'KL-01-AA-1111']) =>
        Truck(id: 't1', number: number, createdAt: DateTime(2026, 1, 1));

    Expense expense([String title = 'Diesel - 40L']) => Expense(
      id: 'e1',
      category: ExpenseCategory.fuel,
      title: title,
      amount: 750,
      spentAt: DateTime(2026, 4, 1),
      createdAt: DateTime(2026, 4, 1),
    );

    Labour labour([String name = 'Ramesh']) => Labour(
      id: 'l1',
      name: name,
      salary: 1000,
      wageRate: 1000,
      wageEffectiveFrom: QuarryTime.today(),
      createdAt: DateTime(2026, 1, 1),
    );

    Future<(QuarryRepository, FlakyReadDataSource, String)> withLoad() async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.saveCustomer(customer());
      await repo.saveTruck(truck());
      await repo.saveProduct(
        Product(
          id: 'p1',
          name: 'Laterite',
          unit: MeasurementUnit.truckLoad,
          defaultRate: 100,
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      final load = await repo.createLoad(
        customerId: 'c1',
        truckId: 't1',
        productId: 'p1',
        driverName: '',
        driverPhone: '',
        quantity: 1,
        unit: 'truckLoad',
        rate: 1000,
        totalAmount: 1000,
        paymentStatus: PaymentStatus.credit,
        paymentMethod: PaymentMethod.cash,
        paidAmount: 0,
        loadedAt: DateTime(2026, 4, 1),
      );
      return (repo, ds, load.id);
    }

    testWidgets('Load detail: a failed pull keeps the page and shows ONE '
        'toast', (tester) async {
      final (repo, ds, id) = await withLoad();
      await pumpScreen(tester, repo, LoadDetailPage(loadId: id));
      expect(find.text('Alpha Traders'), findsOneWidget);

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.text('Alpha Traders'), findsOneWidget);
      await flushToast(tester);
    });

    testWidgets('Load detail: a pull shows a change made elsewhere', (
      tester,
    ) async {
      final (repo, ds, id) = await withLoad();
      await pumpScreen(tester, repo, LoadDetailPage(loadId: id));

      await ds.writeCustomers([customer('Alpha Renamed').toJson()]);
      await pull(tester);

      expect(find.text('Alpha Renamed'), findsOneWidget);
      expect(find.text('Alpha Traders'), findsNothing);
    });

    testWidgets('Expense detail: a failed pull keeps the page with ONE toast, '
        'and a pull shows a change made elsewhere', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.createExpense(expense());
      await pumpScreen(tester, repo, const ExpenseDetailPage(expenseId: 'e1'));
      expect(find.text('Diesel - 40L'), findsOneWidget);

      ds.failMasterReads = true;
      await pull(tester);
      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.text('Diesel - 40L'), findsOneWidget);
      await flushToast(tester);

      ds.failMasterReads = false;
      await ds.writeExpenses([expense('Diesel - 80L').toJson()]);
      await pull(tester);
      expect(find.text('Diesel - 80L'), findsOneWidget);
      expect(find.text('Diesel - 40L'), findsNothing);
    });

    testWidgets('Truck detail: a failed pull keeps the page with ONE toast, '
        'and a pull shows a change made elsewhere', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.saveTruck(truck());
      await pumpScreen(tester, repo, const TruckDetailPage(truckId: 't1'));
      // The plate is both the header title and the summary heading.
      expect(find.text('KL-01-AA-1111'), findsNWidgets(2));

      ds.failMasterReads = true;
      await pull(tester);
      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.text('KL-01-AA-1111'), findsNWidgets(2));
      await flushToast(tester);

      ds.failMasterReads = false;
      await ds.writeTrucks([truck('KL-99-ZZ-9999').toJson()]);
      await pull(tester);
      expect(find.text('KL-99-ZZ-9999'), findsNWidgets(2));
      expect(find.text('KL-01-AA-1111'), findsNothing);
    });

    testWidgets('Labour detail: a failed pull keeps the page with ONE toast, '
        'and a pull shows a change made elsewhere', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.saveLabour(labour());
      await pumpScreen(tester, repo, const LabourDetailPage(labourId: 'l1'));
      expect(find.text('Ramesh'), findsWidgets);

      ds.failMasterReads = true;
      await pull(tester);
      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.text('Ramesh'), findsWidgets);
      await flushToast(tester);

      ds.failMasterReads = false;
      await ds.writeLabour([labour('Ramesh Kumar').toJson()]);
      await pull(tester);
      expect(find.text('Ramesh Kumar'), findsWidgets);
    });
  });
}
