import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/expenses/model/expense.dart';
import 'package:laterite_app/features/expenses/view/expenses_page.dart';

import '../../helpers/fake_data_source.dart';

void main() {
  Expense expense(
    String id, {
    String title = '',
    double amount = 100,
    required DateTime spentAt,
    ExpenseCategory category = ExpenseCategory.fuel,
  }) => Expense(
    id: id,
    category: category,
    title: title,
    amount: amount,
    spentAt: spentAt,
    createdAt: DateTime(2026, 1, 1),
  );

  Future<void> seed(List<Expense> expenses) async {
    final seeder = await buildTestRepository(canWrite: true);
    for (final e in expenses) {
      await seeder.saveExpense(e);
    }
  }

  Future<void> pumpPage(
    WidgetTester tester, {
    required bool canWrite,
    required AppRole role,
  }) async {
    final repo = await buildTestRepository(
      canWrite: canWrite,
      resetPrefs: false,
    );
    await tester.pumpWidget(
      wrapWithScopes(repository: repo, role: role, child: const ExpensesPage()),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a read-only session has no FAB and no add button, but can read '
      'and filter', (tester) async {
    await seed([
      expense('e1', title: 'Diesel - 40L', spentAt: DateTime(2026, 1, 2)),
    ]);
    await pumpPage(tester, canWrite: false, role: AppRole.user);

    expect(find.text('Diesel - 40L'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
    // The filter entry point and the search field are both available.
    expect(find.byIcon(Icons.filter_list_outlined), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    // One page, fully loaded: the end-of-list row is showing.
    expect(find.text('— end of list —'), findsOneWidget);
  });

  testWidgets('a read-only session with no expenses sees no add button', (
    tester,
  ) async {
    await seed(const []);
    await pumpPage(tester, canWrite: false, role: AppRole.user);

    expect(find.text('No expenses yet'), findsOneWidget);
    expect(find.text('Add Expense'), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  testWidgets('a superuser sees the FAB once there are expenses', (
    tester,
  ) async {
    await seed([expense('e1', title: 'Diesel', spentAt: DateTime(2026, 1, 2))]);
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);

    expect(find.byType(FloatingActionButton), findsOneWidget);
    expect(find.text('Add Expense'), findsNothing);
  });

  testWidgets('a superuser with no expenses gets the centred Add Expense '
      'button instead of the FAB', (tester) async {
    await seed(const []);
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);

    expect(find.text('No expenses yet'), findsOneWidget);
    expect(find.text('Add Expense'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  testWidgets('the total expenses card counts every expense, not the loaded '
      'page', (tester) async {
    // 25 expenses: the first page holds 20, so a card that summed the loaded
    // rows would say 20 entries.
    await seed([
      for (var i = 0; i < 25; i++)
        expense(
          'e-$i',
          title: 'Row $i',
          amount: 100,
          spentAt: DateTime(2026, 1, 2).add(Duration(hours: i)),
        ),
    ]);
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);

    expect(find.text('Total expenses'), findsOneWidget);
    expect(find.text('25 entries'), findsOneWidget);

    // The list itself is still on its first page: no end-of-list row yet.
    expect(find.text('— end of list —'), findsNothing);
  });

  testWidgets('search is debounced, then narrows the list server-side', (
    tester,
  ) async {
    await seed([
      expense('e1', title: 'Diesel - 40L', spentAt: DateTime(2026, 1, 2)),
      expense(
        'e2',
        title: 'Lunch',
        category: ExpenseCategory.food,
        spentAt: DateTime(2026, 1, 3),
      ),
    ]);
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);
    expect(find.text('Diesel - 40L'), findsOneWidget);
    expect(find.text('Lunch'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'diesel');

    // Inside the 300 ms window nothing has been requested yet.
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Lunch'), findsOneWidget);

    // After it, the list reloads with the filter applied.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('Diesel - 40L'), findsOneWidget);
    expect(find.text('Lunch'), findsNothing);
    expect(find.text('1 entry'), findsOneWidget);
  });

  testWidgets('a search that matches nothing says so, and keeps the FAB', (
    tester,
  ) async {
    await seed([expense('e1', title: 'Diesel', spentAt: DateTime(2026, 1, 2))]);
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);

    await tester.enterText(find.byType(TextField), 'zzzz');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('No matching expenses'), findsOneWidget);
    expect(find.text('No expenses yet'), findsNothing);
    // A filter that matches nothing is not an empty list: no centred button,
    // the FAB stays.
    expect(find.text('Add Expense'), findsNothing);
    expect(find.byType(FloatingActionButton), findsOneWidget);
    expect(find.text('0 entries'), findsOneWidget);
  });

  testWidgets('the category filter sheet offers every category, Padhaar '
      'included', (tester) async {
    await seed([expense('e1', title: 'Diesel', spentAt: DateTime(2026, 1, 2))]);
    await pumpPage(tester, canWrite: true, role: AppRole.superuser);

    await tester.tap(find.byIcon(Icons.filter_list_outlined));
    await tester.pumpAndSettle();

    for (final category in ExpenseCategory.values) {
      expect(
        find.widgetWithText(FilterChip, category.label),
        findsOneWidget,
        reason: '${category.label} chip',
      );
    }
    expect(find.widgetWithText(FilterChip, 'Padhaar'), findsOneWidget);
  });
}
