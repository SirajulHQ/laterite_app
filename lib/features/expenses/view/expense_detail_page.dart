import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/image_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/by_id_loader.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_repository.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/expense.dart';
import 'expense_form_page.dart';

/// Detail view for a single expense.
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
    final d = context.dimensions;

    return Scaffold(
      backgroundColor: context.colors.background,
      appBar: SlateAppBar(
        title: 'Expense',
        titleFontSize: 17,
        titleSpacing: 0,
        toolbarHeight: d.touchHeight(56),
        actions: [
          Center(
            child: Padding(
              padding: EdgeInsets.only(right: d.width(16)),
              child: Text(
                Fmt.quarryDate(expense.spentAt),
                style: TextStyle(
                  color: AppColors.onPrimaryMuted,
                  fontSize: d.font(12.5),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: handle.refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: d.insets(left: 16, top: 16, right: 16, bottom: 24),
          children: [
            _AmountCard(expense: expense),
            SizedBox(height: d.height(12)),
            _DetailsCard(expense: expense, repo: repo),
            if (expense.hasBillImage) ...[
              SizedBox(height: d.height(16)),
              Text(
                'Attached Receipt',
                style: TextStyle(
                  fontSize: d.font(15),
                  fontWeight: FontWeight.w800,
                ),
              ),
              SizedBox(height: d.height(8)),
              _ReceiptCard(path: expense.billImagePath),
            ],
          ],
        ),
      ),
      bottomNavigationBar: canWrite
          ? _ActionBar(
              onEdit: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ExpenseFormPage(expense: expense),
                ),
              ),
              onDelete: () => _delete(context, handle),
            )
          : null,
    );
  }

  Future<void> _delete(BuildContext context, ByIdHandle handle) async {
    final ok = await confirmActionDialog(
      context,
      title: 'Delete expense?',
      message:
          'This expense will be moved to Recently Deleted. '
          'You can restore it within 30 days.',
      confirmLabel: 'Delete Expense',
    );
    if (!ok || !context.mounted) return;
    try {
      final repository = RepositoryScope.read(context);
      await handle.closeAfter(() => repository.deleteExpense(expenseId));
      if (context.mounted) Navigator.pop(context);
    } catch (error) {
      if (context.mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
    }
  }
}

// ── Amount card ──────────────────────────────────────────────────────────────

class _AmountCard extends StatelessWidget {
  const _AmountCard({required this.expense});

  final Expense expense;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final category = expense.category;

    return AppOutlinedCard(
      key: const ValueKey('expense-detail-amount'),
      child: Stack(
        children: [
          Positioned(
            top: 0,
            right: 0,
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: d.width(10),
                vertical: d.height(4),
              ),
              decoration: BoxDecoration(
                color: category.color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(d.scale(99)),
              ),
              child: Text(
                category.label,
                style: TextStyle(
                  color: category.color,
                  fontSize: d.font(12),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(top: d.height(4)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(height: d.height(20)),
                Text(
                  'Amount Paid',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: d.font(12.5),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: d.height(4)),
                Text(
                  Fmt.money(expense.amount),
                  key: const ValueKey('expense-detail-total'),
                  style: TextStyle(
                    color: AppColors.warn,
                    fontSize: d.font(26),
                    fontWeight: FontWeight.w800,
                  ),
                ),
                SizedBox(height: d.height(6)),
                Text(
                  _subtitle(expense),
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: d.font(13),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// One muted line under the amount: the date plus how the total was built.
  String _subtitle(Expense expense) {
    final parts = <String>[Fmt.quarryDate(expense.spentAt)];
    if (expense.category.hourlyRated) {
      parts
        ..add('${Fmt.qty(expense.hours)} hr')
        ..add('${Fmt.money(expense.hourlyRate)} / hr');
    } else if (expense.isPadhaar) {
      parts
        ..add('${Fmt.qty(expense.quantity ?? 0)} units')
        ..add('${Fmt.money(expense.rate ?? 0)} / unit');
    }
    return parts.join(' · ');
  }
}

// ── Paid to / breakdown / notes card ─────────────────────────────────────────

class _DetailsCard extends StatelessWidget {
  const _DetailsCard({required this.expense, required this.repo});

  final Expense expense;
  final QuarryRepository repo;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;

    final rows = <_DetailRowData>[
      _DetailRowData(
        label: 'Paid To',
        value: expense.title.isNotEmpty
            ? expense.title
            : expense.category.label,
        emphasized: true,
      ),
      if (expense.truckId.isNotEmpty)
        _DetailRowData(
          label: 'Truck',
          value: repo.truckById(expense.truckId)?.number ?? 'Removed truck',
        ),
      if (expense.category.hourlyRated) ...[
        _DetailRowData(label: 'Hours', value: '${Fmt.qty(expense.hours)} hr'),
        _DetailRowData(
          label: 'Rate / hr',
          value: Fmt.money(expense.hourlyRate),
        ),
      ],
      if (expense.isPadhaar) ...[
        _DetailRowData(
          label: 'Quantity',
          value: Fmt.qty(expense.quantity ?? 0),
        ),
        _DetailRowData(
          label: 'Rate / unit',
          value: Fmt.money(expense.rate ?? 0),
        ),
      ],
      if (expense.isSalary) ...[
        _DetailRowData(label: 'Labour', value: _labourName(repo, expense)),
        _DetailRowData(
          label: 'Base salary',
          value: Fmt.money(expense.amount - _otPay(expense)),
        ),
        if (expense.otHours > 0) ...[
          _DetailRowData(
            label: 'OT hours',
            value: '${Fmt.qty(expense.otHours)} hr',
          ),
          _DetailRowData(
            label: 'OT rate / hr',
            value: Fmt.money(expense.hourlyRate),
          ),
          _DetailRowData(label: 'OT pay', value: Fmt.money(_otPay(expense))),
        ],
      ],
    ];

    return AppOutlinedCard(
      key: const ValueKey('expense-detail-details'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var index = 0; index < rows.length; index++) ...[
            if (index > 0) const AppOutlinedDivider(),
            _DetailRow(row: rows[index]),
          ],
          if (expense.notes.isNotEmpty) ...[
            const AppOutlinedDivider(),
            SizedBox(height: d.height(12)),
            Text(
              'Notes',
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: d.font(12.5),
                fontWeight: FontWeight.w600,
              ),
            ),
            SizedBox(height: d.height(4)),
            Text(
              expense.notes,
              style: TextStyle(fontSize: d.font(14), height: 1.4),
            ),
          ],
        ],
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
}

class _DetailRowData {
  const _DetailRowData({
    required this.label,
    required this.value,
    this.emphasized = false,
  });

  final String label;
  final String value;
  final bool emphasized;
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.row});

  final _DetailRowData row;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: d.height(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            row.label,
            style: TextStyle(
              color: AppColors.textMuted,
              fontSize: d.font(12.5),
              fontWeight: FontWeight.w600,
            ),
          ),
          SizedBox(height: d.height(4)),
          Text(
            row.value,
            style: TextStyle(
              fontSize: row.emphasized ? d.font(16) : d.font(14),
              fontWeight: row.emphasized ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Receipt ──────────────────────────────────────────────────────────────────

class _ReceiptCard extends StatelessWidget {
  const _ReceiptCard({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return AppOutlinedCard(
      padding: EdgeInsets.all(d.scale(6)),
      child: InkWell(
        borderRadius: BorderRadius.circular(d.scale(10)),
        onTap: () => _openFullImage(context, path),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(d.scale(10)),
          child: ImageHelper.buildImage(
            path,
            width: double.infinity,
            height: d.height(220),
            fit: BoxFit.cover,
          ),
        ),
      ),
    );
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

// ── Bottom Edit / Delete bar ────────────────────────────────────────────────

class _ActionBar extends StatelessWidget {
  const _ActionBar({required this.onEdit, required this.onDelete});

  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: colors.background,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: SafeArea(
        minimum: d.insets(left: 16, top: 12, right: 16, bottom: 12),
        child: Row(
          children: [
            Expanded(
              child: SizedBox(
                height: d.touchHeight(48),
                child: OutlinedButton.icon(
                  key: const ValueKey('expense-detail-edit'),
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('Edit'),
                  style: OutlinedButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(d.scale(12)),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(width: d.width(12)),
            Expanded(
              child: SizedBox(
                height: d.touchHeight(48),
                child: OutlinedButton.icon(
                  key: const ValueKey('expense-detail-delete'),
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('Delete'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.warn,
                    side: const BorderSide(color: AppColors.warn),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(d.scale(12)),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
