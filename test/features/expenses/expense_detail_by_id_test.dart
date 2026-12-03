import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/data/quarry_data_source.dart';
import 'package:laterite_app/core/utils/formatters.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/expenses/model/expense.dart';
import 'package:laterite_app/features/expenses/view/expense_detail_page.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';

import '../../helpers/detail_host.dart';
import '../../helpers/flaky_read_data_source.dart';

/// Expense detail reads its expense by id from the server. Everything that used
/// to work from the repository's in-memory list has to work without it.
void main() {
  const gone = 'This expense no longer exists';

  Expense expense({
    String id = 'e1',
    String title = 'Diesel - 40L',
    double amount = 750,
    String notes = '',
  }) => Expense(
    id: id,
    category: ExpenseCategory.fuel,
    title: title,
    amount: amount,
    notes: notes,
    spentAt: DateTime(2026, 4, 1),
    createdAt: DateTime(2026, 4, 1),
  );

  group('an expense that exists only in the data source', () {
    testWidgets('opens by id', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await ds.writeExpenses([dataSourceExpense('server-only')]);
      expect(repo.expenseById('server-only'), isNull, reason: 'not in memory');

      await pumpOpened(
        tester,
        repo,
        const ExpenseDetailPage(expenseId: 'server-only'),
      );
      await tester.pumpAndSettle();

      expect(find.text('Diesel - 40L'), findsOneWidget);
      expect(find.text('Fuel'), findsWidgets);
      expect(find.text(Fmt.money(750)), findsWidgets);
      expect(find.text(gone), findsNothing);
      expect(ds.expenseByIdCalls, 1);
    });
  });

  group('states', () {
    testWidgets('loading shows the title and a progress indicator', (
      tester,
    ) async {
      final (repo, ds) = await buildFlakyRepository();
      await ds.writeExpenses([dataSourceExpense('e1')]);
      ds.byIdGate = Completer<void>();

      await pumpOpened(tester, repo, const ExpenseDetailPage(expenseId: 'e1'));

      expect(find.text('Expense'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Diesel - 40L'), findsNothing);

      ds.byIdGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Diesel - 40L'), findsOneWidget);
    });

    testWidgets('a failed first load shows the error with Retry', (
      tester,
    ) async {
      final (repo, ds) = await buildFlakyRepository();
      await ds.writeExpenses([dataSourceExpense('e1')]);
      ds.failByIdReads = true;

      await pumpOpened(tester, repo, const ExpenseDetailPage(expenseId: 'e1'));
      await tester.pumpAndSettle();
      expect(find.text('Could not load'), findsOneWidget);
      expect(find.text('simulated by-id outage'), findsOneWidget);

      ds.failByIdReads = false;
      await tester.tap(find.widgetWithText(ElevatedButton, 'Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Diesel - 40L'), findsOneWidget);
    });

    testWidgets('an id the server does not have shows not found with Back', (
      tester,
    ) async {
      final (repo, _) = await buildFlakyRepository();

      await pumpOpened(
        tester,
        repo,
        const ExpenseDetailPage(expenseId: 'nope'),
      );
      await tester.pumpAndSettle();

      expect(find.text(gone), findsOneWidget);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Back'));
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('a row passed in shows at once and is then re-read', (
      tester,
    ) async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.createExpense(expense());
      ds.byIdGate = Completer<void>();

      await pumpOpened(
        tester,
        repo,
        ExpenseDetailPage(expenseId: 'e1', initial: expense()),
      );

      expect(find.text('Diesel - 40L'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(ds.expenseByIdCalls, 1);

      ds.byIdGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Diesel - 40L'), findsOneWidget);
    });
  });

  group('staying current', () {
    testWidgets('an edit shows after a quiet reload', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await repo.createExpense(expense());
      await pumpOpened(tester, repo, const ExpenseDetailPage(expenseId: 'e1'));
      await tester.pumpAndSettle();
      expect(find.text('Diesel - 40L'), findsOneWidget);

      await repo.updateExpense(expense(title: 'Diesel - 80L', amount: 1500));

      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text('Diesel - 40L'),
        findsOneWidget,
        reason: 'inside window',
      );
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();
      expect(find.text('Diesel - 80L'), findsOneWidget);
      expect(find.text('Diesel - 40L'), findsNothing);
      expect(find.text(Fmt.money(1500)), findsWidgets);
    });

    testWidgets('a failed background reload keeps the page and says nothing', (
      tester,
    ) async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.createExpense(expense());
      await pumpOpened(tester, repo, const ExpenseDetailPage(expenseId: 'e1'));
      await tester.pumpAndSettle();

      ds.failByIdReads = true;
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(find.text('Diesel - 40L'), findsOneWidget);
      expect(find.text('Could not load'), findsNothing);
      expect(find.text('simulated by-id outage'), findsNothing);
    });

    testWidgets('an expense deleted elsewhere switches to not found', (
      tester,
    ) async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.createExpense(expense());
      await pumpOpened(tester, repo, const ExpenseDetailPage(expenseId: 'e1'));
      await tester.pumpAndSettle();

      await ds.softDelete(QuarryCollection.expenses, 'e1'); // another device
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(find.text(gone), findsOneWidget);
      expect(find.text('Diesel - 40L'), findsNothing);
    });

    testWidgets('an expense restored afterwards comes back on the open page', (
      tester,
    ) async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.createExpense(expense());
      await pumpOpened(tester, repo, const ExpenseDetailPage(expenseId: 'e1'));
      await tester.pumpAndSettle();
      await ds.softDelete(QuarryCollection.expenses, 'e1');
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text(gone), findsOneWidget);

      await ds.writeExpenses([expense().toJson()]);
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(find.text(gone), findsNothing);
      expect(find.text('Diesel - 40L'), findsOneWidget);
    });

    testWidgets('a pull shows a change made elsewhere', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.createExpense(expense());
      await pumpOpened(tester, repo, const ExpenseDetailPage(expenseId: 'e1'));
      await tester.pumpAndSettle();

      await ds.writeExpenses([expense(title: 'Diesel - 99L').toJson()]);
      await tester.drag(find.byType(ListView).first, const Offset(0, 400));
      await tester.pumpAndSettle();

      expect(find.text('Diesel - 99L'), findsOneWidget);
    });

    testWidgets('a failed pull keeps the page and shows ONE toast', (
      tester,
    ) async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.createExpense(expense());
      await pumpOpened(tester, repo, const ExpenseDetailPage(expenseId: 'e1'));
      await tester.pumpAndSettle();

      ds.failByIdReads = true;
      await tester.drag(find.byType(ListView).first, const Offset(0, 400));
      await tester.pumpAndSettle();

      expect(find.text('simulated by-id outage'), findsOneWidget);
      expect(find.text('Diesel - 40L'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('deleting from the page', () {
    testWidgets('closes the page and never flashes not found', (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.createExpense(expense());
      await pumpOpened(tester, repo, const ExpenseDetailPage(expenseId: 'e1'));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));

      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text(gone), findsNothing, reason: 'frame $i');
      }
      await tester.pumpAndSettle();

      expect(find.text('open'), findsOneWidget, reason: 'the page closed');
      expect(await ds.readExpenses(), isEmpty);
    });

    testWidgets('a delete the server refuses keeps the page and says so', (
      tester,
    ) async {
      final (repo, ds) = await buildFlakyRepository();
      await repo.createExpense(expense());
      await pumpOpened(tester, repo, const ExpenseDetailPage(expenseId: 'e1'));
      await tester.pumpAndSettle();
      ds.failDeletes = true;

      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.text('simulated delete refusal'), findsOneWidget);
      expect(find.text('Diesel - 40L'), findsOneWidget, reason: 'still open');
      expect(find.text(gone), findsNothing);
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('read-only', () {
    testWidgets('sees the same page without write controls', (tester) async {
      final (_, ds) = await buildFlakyRepository();
      await ds.writeExpenses([dataSourceExpense('e1')]);
      final readOnly = QuarryRepository(ds, canWrite: false);
      await readOnly.init();

      await pumpOpened(
        tester,
        readOnly,
        const ExpenseDetailPage(expenseId: 'e1'),
        role: AppRole.user,
      );
      await tester.pumpAndSettle();

      expect(find.text('Diesel - 40L'), findsOneWidget);
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      expect(find.byIcon(Icons.delete_outline), findsNothing);
    });
  });
}
