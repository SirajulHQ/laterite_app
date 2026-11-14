import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import '../model/expense.dart';
import 'expense_detail_page.dart';
import 'expense_form_page.dart';

/// Lists all recorded operating expenses with a running total, grouped under
/// the "More" tab. Tap the FAB to add a new expense.
class ExpensesPage extends StatelessWidget {
  const ExpensesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final expenses = repo.expenses;
    final total = repo.totalExpenses;
    final colors = context.colors;

    return Scaffold(
      appBar: AppBar(title: const Text('Expenses')),
      // Only show the bottom-right FAB once there are expenses to add more to;
      // when the list is empty the centered EmptyState button is the single
      // call to action.
      floatingActionButton: (!canWrite || expenses.isEmpty)
          ? null
          : FloatingActionButton.extended(
              heroTag: 'fab_add_expense',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ExpenseFormPage()),
              ),
              icon: const Icon(Icons.add),
              label: const Text('Expense'),
            ),
      body: expenses.isEmpty
          ? RefreshIndicator(
              onRefresh: () async {
                try {
                  await RepositoryScope.read(context).refresh();
                } catch (error) {
                  if (context.mounted) {
                    ToastificationHelper.showError(
                      context,
                      friendlyErrorMessage(error),
                    );
                  }
                }
              },
              child: ListView(
                // AlwaysScrollableScrollPhysics lets the user pull even when
                // the list is empty so the RefreshIndicator is reachable.
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  EmptyState(
                    icon: Icons.account_balance_wallet_outlined,
                    title: 'No expenses yet',
                    message: canWrite
                        ? 'Record fuel, spares, food, tipper, JCB and other costs here.'
                        : null,
                    action: canWrite
                        ? ElevatedButton.icon(
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const ExpenseFormPage(),
                              ),
                            ),
                            icon: const Icon(Icons.add),
                            label: const Text('Add Expense'),
                          )
                        : null,
                  ),
                ],
              ),
            )
          : Column(
              children: [
                Container(
                  width: double.infinity,
                  margin: EdgeInsets.fromLTRB(
                    (Dimensions.width10 * 1.6),
                    (Dimensions.height10 * 0.8),
                    (Dimensions.width10 * 1.6),
                    0,
                  ),
                  padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [AppColors.primary, AppColors.primaryLight],
                    ),
                    borderRadius: BorderRadius.circular(Dimensions.radius20),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Total expenses',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
                          fontSize: (Dimensions.font16 * 0.82),
                        ),
                      ),
                      SizedBox(height: (Dimensions.height10 * 0.3)),
                      Text(
                        Fmt.money(total),
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: (Dimensions.font26 * 0.95),
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        '${expenses.length} ${expenses.length == 1 ? 'entry' : 'entries'}',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
                          fontSize: (Dimensions.font16 * 0.75),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () async {
                      try {
                        await RepositoryScope.read(context).refresh();
                      } catch (error) {
                        if (context.mounted) {
                          ToastificationHelper.showError(
                            context,
                            friendlyErrorMessage(error),
                          );
                        }
                      }
                    },
                    child: ListView.separated(
                      padding: EdgeInsets.fromLTRB(
                        (Dimensions.width10 * 1.6),
                        (Dimensions.height10 * 1.2),
                        (Dimensions.width10 * 1.6),
                        (Dimensions.height10 * 9.6),
                      ),
                      itemCount: expenses.length,
                      separatorBuilder: (_, _) =>
                          SizedBox(height: Dimensions.height10),
                      itemBuilder: (context, i) =>
                          _ExpenseTile(expense: expenses[i], colors: colors),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _ExpenseTile extends StatelessWidget {
  const _ExpenseTile({required this.expense, required this.colors});

  final Expense expense;
  final AppThemeColors colors;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ExpenseDetailPage(expenseId: expense.id),
        ),
      ),
      child: SectionCard(
        padding: EdgeInsets.symmetric(
          horizontal: (Dimensions.width10 * 1.4),
          vertical: (Dimensions.height10 * 1.2),
        ),
        child: Row(
          children: [
            Container(
              width: (Dimensions.radius15 * 2.933333),
              height: (Dimensions.radius15 * 2.933333),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: expense.category.color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(
                  (Dimensions.radius15 * 0.8),
                ),
              ),
              child: Icon(expense.category.icon, color: expense.category.color),
            ),
            SizedBox(width: (Dimensions.width10 * 1.2)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        expense.category.label,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                      if (expense.hasBillImage) ...[
                        SizedBox(width: (Dimensions.width10 * 0.5)),
                        Icon(
                          Icons.attachment,
                          size: (Dimensions.iconSize16 * 0.9),
                          color: colors.textTertiary,
                        ),
                      ],
                    ],
                  ),
                  SizedBox(height: (Dimensions.height10 * 0.2)),
                  Text(
                    _subtitleFor(expense),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.78125),
                    ),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  Fmt.money(expense.amount),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
                SizedBox(height: (Dimensions.height10 * 0.2)),
                Text(
                  Fmt.shortDay(expense.spentAt),
                  style: TextStyle(
                    color: colors.textTertiary,
                    fontSize: (Dimensions.font16 * 0.72),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _subtitleFor(Expense expense) {
  if (expense.title.isNotEmpty) return expense.title;
  if (expense.category.hourlyRated) {
    return '${Fmt.qty(expense.hours)} hr × ${Fmt.money(expense.hourlyRate)}/hr';
  }
  return Fmt.dayLabel(expense.spentAt);
}
