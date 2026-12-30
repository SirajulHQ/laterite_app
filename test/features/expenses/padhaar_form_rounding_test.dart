import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/expenses/model/expense.dart';
import 'package:quarry_manager/features/expenses/view/expense_form_page.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';

import '../../helpers/fake_data_source.dart';

/// The Padhaar form stores quantity x rate to the paisa, worked out in decimal
/// arithmetic, and previews exactly what it stores.
void main() {
  Future<void> openForm(
    WidgetTester tester,
    QuarryRepository repo, {
    Expense? expense,
  }) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.superuser,
        child: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ExpenseFormPage(expense: expense),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> choosePadhaar(WidgetTester tester) async {
    // The redesigned form picks the category from a dropdown.
    await tester.tap(find.byKey(const ValueKey('expense-form-category')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Padhaar').last);
    await tester.pumpAndSettle();
  }

  Future<void> typeQtyRate(WidgetTester tester, String qty, String rate) async {
    await tester.enterText(find.byKey(const ValueKey('expense-form-qty')), qty);
    await tester.enterText(
      find.byKey(const ValueKey('expense-form-unit-rate')),
      rate,
    );
    await tester.pumpAndSettle();
  }

  Future<void> drainToasts(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  Future<Expense> savedExpense(QuarryRepository repo) async {
    final rows = await repo.fetchExpensesPage(offset: 0, limit: 10);
    expect(rows, hasLength(1));
    return rows.single;
  }

  testWidgets('26.375 previews and stores 26.38', (tester) async {
    final repo = await buildTestRepository(canWrite: true);
    await openForm(tester, repo);
    await choosePadhaar(tester);

    await typeQtyRate(tester, '2.5', '10.55'); // exactly 26.375

    expect(find.text('₹26.38'), findsOneWidget, reason: 'preview, with paise');

    await tester.tap(find.byKey(const ValueKey('expense-form-submit')));
    await tester.pumpAndSettle();

    final saved = await savedExpense(repo);
    expect(saved.amount, 26.38, reason: 'stored equals the preview');
    expect(saved.quantity, 2.5);
    expect(saved.rate, 10.55);
    await drainToasts(tester);
  });

  testWidgets('a product double math leaves just below the half still rounds '
      'up (0.009 x 15 = 0.135 -> 0.14)', (tester) async {
    expect(0.009 * 15 < 0.135, isTrue, reason: 'raw double math is 0.13499..');
    final repo = await buildTestRepository(canWrite: true);
    await openForm(tester, repo);
    await choosePadhaar(tester);

    await typeQtyRate(tester, '0.009', '15');

    expect(find.text('₹0.14'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('expense-form-submit')));
    await tester.pumpAndSettle();

    final saved = await savedExpense(repo);
    expect(saved.amount, 0.14);
    expect(saved.quantity, 0.009);
    await drainToasts(tester);
  });

  testWidgets('quantity is stored at 4 decimals and the amount uses that '
      'rounded quantity', (tester) async {
    final repo = await buildTestRepository(canWrite: true);
    await openForm(tester, repo);
    await choosePadhaar(tester);

    // 1.00004 rounds to 1.0000 at 4 decimals, so x 500 = 500.00. Worked out
    // from the unrounded quantity it would be 500.02, which the database
    // (holding 1.0000) would disagree with.
    await typeQtyRate(tester, '1.00004', '500');
    expect(find.text('₹500.00'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('expense-form-submit')));
    await tester.pumpAndSettle();

    final saved = await savedExpense(repo);
    expect(saved.quantity, 1);
    expect(saved.amount, 500);
    await drainToasts(tester);
  });

  testWidgets('opening and saving an existing Padhaar leaves quantity, rate '
      'and amount unchanged', (tester) async {
    final repo = await buildTestRepository(canWrite: true);
    await repo.createExpense(
      Expense(
        id: 'p1',
        category: ExpenseCategory.padhaar,
        amount: 26.38,
        quantity: 2.5,
        rate: 10.55,
        spentAt: DateTime(2026, 4, 1),
        createdAt: DateTime(2026, 4, 1),
      ),
    );
    await openForm(tester, repo, expense: await repo.fetchExpense('p1'));

    // The fields show the stored precision, not 2 decimals or whole rupees.
    expect(
      tester
          .widget<TextFormField>(find.byKey(const ValueKey('expense-form-qty')))
          .controller!
          .text,
      '2.5',
    );
    expect(
      tester
          .widget<TextFormField>(
            find.byKey(const ValueKey('expense-form-unit-rate')),
          )
          .controller!
          .text,
      '10.55',
    );
    expect(find.text('₹26.38'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('expense-form-submit')));
    await tester.pumpAndSettle();

    final saved = await savedExpense(repo);
    expect(saved.quantity, 2.5);
    expect(saved.rate, 10.55);
    expect(saved.amount, 26.38);
    await drainToasts(tester);
  });
}
