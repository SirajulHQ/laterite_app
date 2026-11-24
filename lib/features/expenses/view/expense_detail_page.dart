import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/image_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/by_id_loader.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_controller.dart';
import '../../loading/controller/repository_provider.dart';
import '../model/expense.dart';
import 'expense_form_page.dart';

/// Read-only detail view for a single expense. Opened by tapping an entry on
/// the expenses list; the amount breakdown, date, notes and the bill photo
/// (if any) are shown here, with edit/delete in the app bar.
///
/// The expense is read by id from the server ([ByIdLoader]), so the screen
/// works whether or not the repository happens to hold the row in memory. Pass
/// [initial] when the caller already has the row (the tile that was tapped):
/// it is shown at once and re-read straight away.
class ExpenseDetailPage extends StatelessWidget {
  const ExpenseDetailPage({super.key, required this.expenseId, this.initial});

  final String expenseId;
  final Expense? initial;

  @override
  Widget build(BuildContext context) {
    return ByIdLoader<Expense>(
      title: 'Expense',
      notFoundMessage: 'This expense no longer exists',
      initial: initial,
      fetch: (repo) => repo.fetchExpense(expenseId),
      equals: (a, b) => mapEquals(a.toJson(), b.toJson()),
      builder: (context, expense, handle) => _content(context, expense, handle),
    );
  }

  Widget _content(BuildContext context, Expense expense, ByIdHandle handle) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final colors = context.colors;
    final accent = expense.category.color;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Expense'),
        actions: canWrite
            ? [
                IconButton(
                  tooltip: 'Edit',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ExpenseFormPage(expense: expense),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Delete',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final ok = await confirmDialog(
                      context,
                      title: 'Delete expense?',
                      message:
                          'Delete this expense entry? '
                          '$recentlyDeletedNote',
                    );
                    if (!ok || !context.mounted) return;
                    try {
                      // Marks the page as closing BEFORE the repository
                      // notifies, so no reload lands on "no longer exists".
                      final repository = RepositoryScope.read(context);
                      await handle.closeAfter(
                        () => repository.deleteExpense(expenseId),
                      );
                      if (context.mounted) Navigator.pop(context);
                    } catch (error) {
                      if (context.mounted) {
                        ToastificationHelper.showError(
                          context,
                          friendlyErrorMessage(error),
                        );
                      }
                    }
                  },
                ),
              ]
            : null,
      ),
      body: RefreshIndicator(
        onRefresh: handle.refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
          children: [
            // Header: category + total amount.
            SectionCard(
              child: Row(
                children: [
                  Container(
                    width: (Dimensions.radius15 * 3.466667),
                    height: (Dimensions.radius15 * 3.466667),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(
                        (Dimensions.radius15 * 0.933333),
                      ),
                    ),
                    child: Icon(expense.category.icon, color: accent),
                  ),
                  SizedBox(width: (Dimensions.width10 * 1.4)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          expense.category.label,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: (Dimensions.font16 * 1.0625),
                            color: colors.textPrimary,
                          ),
                        ),
                        if (expense.title.isNotEmpty)
                          Text(
                            expense.title,
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: (Dimensions.font16 * 0.8125),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Text(
                    Fmt.money(expense.amount),
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: (Dimensions.font20 * 0.95),
                      color: colors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 1.2)),

            // Breakdown.
            SectionCard(
              title: 'Details',
              child: Column(
                children: [
                  DetailRow(label: 'Category', value: expense.category.label),
                  if (expense.category.hourlyRated) ...[
                    DetailRow(
                      label: 'Hours',
                      value: '${Fmt.qty(expense.hours)} hr',
                    ),
                    DetailRow(
                      label: 'Rate / hr',
                      value: Fmt.money(expense.hourlyRate),
                    ),
                  ],
                  if (expense.isPadhaar && expense.quantity != null) ...[
                    DetailRow(
                      label: 'Quantity',
                      value: Fmt.qty(expense.quantity!),
                    ),
                    DetailRow(
                      label: 'Rate / unit',
                      value: Fmt.money(expense.rate ?? 0),
                    ),
                  ],
                  if (expense.isSalary) ...[
                    DetailRow(
                      label: 'Labour',
                      value: _labourName(repo, expense),
                    ),
                    DetailRow(
                      label: 'Base salary',
                      value: Fmt.money(expense.amount - _otPay(expense)),
                    ),
                    if (expense.otHours > 0) ...[
                      DetailRow(
                        label: 'OT hours',
                        value: '${Fmt.qty(expense.otHours)} hr',
                      ),
                      DetailRow(
                        label: 'OT rate / hr',
                        value: Fmt.money(expense.hourlyRate),
                      ),
                      DetailRow(
                        label: 'OT pay',
                        value: Fmt.money(_otPay(expense)),
                      ),
                    ],
                  ],
                  DetailRow(
                    label: 'Amount',
                    value: Fmt.money(expense.amount),
                    bold: true,
                  ),
                  DetailRow(label: 'Date', value: Fmt.date(expense.spentAt)),
                  if (expense.notes.isNotEmpty)
                    DetailRow(label: 'Notes', value: expense.notes),
                ],
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 1.2)),

            // Bill image.
            SectionCard(
              title: 'Bill photo',
              child: expense.hasBillImage
                  ? InkWell(
                      borderRadius: BorderRadius.circular(
                        (Dimensions.radius15 * 0.8),
                      ),
                      onTap: () =>
                          _openFullImage(context, expense.billImagePath),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                          (Dimensions.radius15 * 0.8),
                        ),
                        child: ImageHelper.buildImage(
                          expense.billImagePath,
                          width: double.infinity,
                          height: (Dimensions.height45 * 4),
                          fit: BoxFit.cover,
                        ),
                      ),
                    )
                  : Row(
                      children: [
                        Icon(
                          Icons.image_not_supported_outlined,
                          color: colors.textTertiary,
                        ),
                        SizedBox(width: (Dimensions.width10 * 1.0)),
                        Text(
                          'No bill photo attached',
                          style: TextStyle(color: colors.textSecondary),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  /// Overtime pay stored on a salary expense (OT hours × stored OT rate).
  double _otPay(Expense expense) => expense.otHours * expense.hourlyRate;

  /// Resolves the labour's current name, falling back to the name captured on
  /// the expense (its title) if the labour was later deleted.
  String _labourName(QuarryRepository repo, Expense expense) {
    final labour = expense.labourId.isEmpty
        ? null
        : repo.labourById(expense.labourId);
    return labour?.name ??
        (expense.title.isNotEmpty ? expense.title : 'Unknown');
  }

  void _openFullImage(BuildContext context, String path) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: const Text('Bill photo'),
          ),
          body: Center(
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 4,
              child: ImageHelper.buildImage(path, fit: BoxFit.contain),
            ),
          ),
        ),
      ),
    );
  }
}
