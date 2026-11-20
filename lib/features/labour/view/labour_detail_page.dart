import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/refresh_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import '../model/labour.dart';
import 'labour_form_page.dart';

/// Read-only detail view for a single labour: pay summary plus salary history.
///
/// Reached by tapping a labour tile. Editing the labour's details and
/// recording a salary payment are both launched from here.
class LabourDetailPage extends StatelessWidget {
  const LabourDetailPage({super.key, required this.labourId});

  final String labourId;

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final labour = repo.labourById(labourId);

    // The labour may have been deleted (e.g. from the edit page). Pop back
    // gracefully instead of rendering a broken screen.
    if (labour == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Labour')),
        body: const EmptyState(
          icon: Icons.person_off_outlined,
          title: 'Labour not found',
          message: 'This record may have been deleted.',
        ),
      );
    }

    final colors = context.colors;
    final payments = labour.payments;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Labour Details'),
        actions: canWrite
            ? [
                IconButton(
                  tooltip: 'Edit',
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => LabourFormPage(labour: labour),
                    ),
                  ),
                  icon: const Icon(Icons.edit_outlined),
                ),
              ]
            : null,
      ),
      body: RefreshIndicator(
        onRefresh: () => refreshRepository(context),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
          children: [
            // ── Header: avatar + name + phone ──
            Row(
              children: [
                InitialsAvatar(
                  name: labour.name,
                  size: (Dimensions.radius15 * 3.6),
                ),
                SizedBox(width: (Dimensions.width10 * 1.4)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        labour.name,
                        style: TextStyle(
                          fontSize: (Dimensions.font20 * 1.0),
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                      if (labour.phone.isNotEmpty) ...[
                        SizedBox(height: (Dimensions.height10 * 0.3)),
                        Text(
                          labour.phone,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: (Dimensions.font16 * 0.85),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            SizedBox(height: (Dimensions.height10 * 1.6)),

            // ── Pay summary ──
            SectionCard(
              title: 'Pay',
              child: Column(
                children: [
                  DetailRow(label: 'Salary', value: Fmt.money(labour.salary)),
                  DetailRow(
                    label: 'OT rate / hr',
                    value: Fmt.money(labour.otRate),
                  ),
                  DetailRow(
                    label: 'Overtime',
                    value: Fmt.money(labour.overtime),
                  ),
                  const Divider(height: 1),
                  DetailRow(
                    label: 'Total pay',
                    value: Fmt.money(labour.totalPay),
                    bold: true,
                    valueColor: AppColors.primary,
                  ),
                ],
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 1.6)),

            // ── Salary history ──
            SectionCard(
              title: 'Salary history',
              trailing: Text(
                'Paid ${Fmt.money(labour.totalPaid)}',
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: (Dimensions.font16 * 0.8),
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: payments.isEmpty
                  ? Padding(
                      padding: EdgeInsets.symmetric(
                        vertical: (Dimensions.height10 * 1.6),
                      ),
                      child: Center(
                        child: Text(
                          'No payments recorded yet.',
                          style: TextStyle(color: colors.textSecondary),
                        ),
                      ),
                    )
                  : Column(
                      children: [
                        for (final p in payments)
                          _PaymentRow(
                            labourId: labour.id,
                            payment: p,
                            canWrite: canWrite,
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      floatingActionButton: canWrite
          ? FloatingActionButton.extended(
              heroTag: 'fab_record_salary',
              onPressed: () => _recordPayment(context, labour),
              icon: const Icon(Icons.add),
              label: const Text('Record payment'),
            )
          : null,
    );
  }

  Future<void> _recordPayment(BuildContext context, Labour labour) async {
    final repo = RepositoryScope.read(context);
    final result = await showDialog<_PaymentInput>(
      context: context,
      builder: (_) => _RecordPaymentDialog(suggested: labour.totalPay),
    );
    if (result == null) return;
    try {
      await repo.recordLabourPayment(
        labour.id,
        SalaryPayment(
          id: repo.newId(),
          amount: result.amount,
          paidAt: result.paidAt,
          note: result.note,
        ),
      );
      if (context.mounted) {
        ToastificationHelper.showSuccess(context, 'Payment recorded');
      }
    } catch (error) {
      if (context.mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
    }
  }
}

/// A single salary payment entry with a swipe/long-press delete.
class _PaymentRow extends StatelessWidget {
  const _PaymentRow({
    required this.labourId,
    required this.payment,
    required this.canWrite,
  });

  final String labourId;
  final SalaryPayment payment;
  final bool canWrite;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onLongPress: !canWrite
          ? null
          : () async {
              final ok = await confirmDialog(
                context,
                title: 'Delete payment?',
                message:
                    'Delete the ${Fmt.money(payment.amount)} payment from '
                    'history? $recentlyDeletedNote',
              );
              if (!ok || !context.mounted) return;
              try {
                await RepositoryScope.read(
                  context,
                ).deleteLabourPayment(labourId, payment.id);
              } catch (error) {
                // A mirrored (expense-derived) salary payment is refused
                // here by design — the server's message tells the owner to
                // delete the expense instead, and this is the only place
                // that message can reach them, since this delete has no
                // form to keep open on failure.
                if (context.mounted) {
                  ToastificationHelper.showError(
                    context,
                    friendlyErrorMessage(error),
                  );
                }
              }
            },
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: (Dimensions.height10 * 0.8)),
        child: Row(
          children: [
            Icon(
              Icons.payments_outlined,
              color: AppColors.primary,
              size: (Dimensions.iconSize16 * 1.2),
            ),
            SizedBox(width: (Dimensions.width10 * 1.2)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    Fmt.date(payment.paidAt),
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: (Dimensions.font16 * 0.85),
                    ),
                  ),
                  if (payment.note.isNotEmpty) ...[
                    SizedBox(height: (Dimensions.height10 * 0.2)),
                    Text(
                      payment.note,
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: (Dimensions.font16 * 0.78),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Text(
              Fmt.money(payment.amount),
              style: TextStyle(
                color: colors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Value object returned by [_RecordPaymentDialog].
class _PaymentInput {
  const _PaymentInput({
    required this.amount,
    required this.paidAt,
    required this.note,
  });

  final double amount;
  final DateTime paidAt;
  final String note;
}

/// Dialog to capture a salary payment (amount, date, optional note).
class _RecordPaymentDialog extends StatefulWidget {
  const _RecordPaymentDialog({required this.suggested});

  final double suggested;

  @override
  State<_RecordPaymentDialog> createState() => _RecordPaymentDialogState();
}

class _RecordPaymentDialogState extends State<_RecordPaymentDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amount;
  late final TextEditingController _note;
  DateTime _paidAt = DateTime.now();

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController(
      text: widget.suggested > 0 ? widget.suggested.toStringAsFixed(0) : '',
    );
    _note = TextEditingController();
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _paidAt,
      firstDate: DateTime(now.year - 5),
      lastDate: now,
    );
    if (picked != null) setState(() => _paidAt = picked);
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(
      context,
      _PaymentInput(
        amount: double.tryParse(_amount.text.trim()) ?? 0,
        paidAt: _paidAt,
        note: _note.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final onlyDigits = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))];
    return AlertDialog(
      title: const Text('Record payment'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: onlyDigits,
              decoration: const InputDecoration(
                labelText: 'Amount',
                prefixText: '₹ ',
              ),
              validator: (v) {
                final n = double.tryParse((v ?? '').trim()) ?? 0;
                return n <= 0 ? 'Enter an amount' : null;
              },
            ),
            SizedBox(height: (Dimensions.height10 * 1.2)),
            InkWell(
              onTap: _pickDate,
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Date',
                  prefixIcon: Icon(Icons.calendar_today_outlined),
                ),
                child: Text(Fmt.date(_paidAt)),
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 1.2)),
            TextFormField(
              controller: _note,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}
