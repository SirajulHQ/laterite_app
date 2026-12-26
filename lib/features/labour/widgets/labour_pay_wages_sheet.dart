import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/quarry_time.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_form_widgets.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/labour.dart';
import '../model/payroll_summary.dart';
import 'labour_sheet_widgets.dart';

Future<bool> showLabourPayWagesSheet(
  BuildContext context, {
  required Labour labour,
  required PayrollSummary summary,
  DateTime? today,
}) async =>
    (await showLabourSheet<bool>(
      context,
      isDismissible: false,
      enableDrag: false,
      builder: (_) =>
          LabourPayWagesSheet(labour: labour, summary: summary, today: today),
    )) ??
    false;

class LabourPayWagesSheet extends StatefulWidget {
  const LabourPayWagesSheet({
    super.key,
    required this.labour,
    required this.summary,
    this.today,
  });

  final Labour labour;
  final PayrollSummary summary;
  final DateTime? today;

  @override
  State<LabourPayWagesSheet> createState() => _LabourPayWagesSheetState();
}

class _LabourPayWagesSheetState extends State<LabourPayWagesSheet> {
  late final TextEditingController _amount;
  late final TextEditingController _note;
  LabourRelativeDate _relativeDate = LabourRelativeDate.today;
  double? _pending;
  bool _loadingPending = false;
  bool _submitting = false;
  int _summarySequence = 0;
  String? _operationId;

  double get _value => double.tryParse(_amount.text.trim()) ?? 0;
  bool get _valid {
    final pending = _pending;
    return !_loadingPending &&
        pending != null &&
        _value > 0 &&
        _value <= pending;
  }

  @override
  void initState() {
    super.initState();
    _pending = widget.summary.pending;
    _amount = TextEditingController(text: _number(widget.summary.pending))
      ..addListener(_changed);
    _note = TextEditingController();
  }

  @override
  void dispose() {
    _amount
      ..removeListener(_changed)
      ..dispose();
    _note.dispose();
    super.dispose();
  }

  static String _number(double value) =>
      value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  void _changed() => setState(() {});

  void _setAmount(double value) {
    final text = _number(value);
    _amount.text = text;
    _amount.selection = TextSelection.collapsed(offset: text.length);
  }

  Future<void> _chooseDate(LabourRelativeDate value) async {
    if (_submitting || value == _relativeDate) return;
    final sequence = ++_summarySequence;
    setState(() {
      _relativeDate = value;
      _loadingPending = value == LabourRelativeDate.yesterday;
      _pending = value == LabourRelativeDate.today
          ? widget.summary.pending
          : null;
    });

    if (value == LabourRelativeDate.today) {
      _setAmount(widget.summary.pending);
      return;
    }

    try {
      final rows = await RepositoryScope.read(
        context,
      ).fetchLabourPayrollSummary(value.resolve(widget.today));
      if (!mounted || sequence != _summarySequence) return;
      PayrollSummary? selected;
      for (final row in rows) {
        if (row.labourId == widget.labour.id) {
          selected = row;
          break;
        }
      }
      if (selected == null) {
        throw StateError('Payroll summary is unavailable for this worker');
      }
      setState(() {
        _pending = selected!.pending;
        _loadingPending = false;
      });
      _setAmount(selected.pending);
    } catch (error) {
      if (!mounted || sequence != _summarySequence) return;
      setState(() {
        _pending = null;
        _loadingPending = false;
      });
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<void> _submit() async {
    if (_submitting || !_valid) return;
    setState(() => _submitting = true);
    final repository = RepositoryScope.read(context);
    // Use the pending at the chosen date so the detail page can show the
    // correct OT breakdown. The _pending is reloaded for Yesterday.
    final resolvedSummary = _relativeDate == LabourRelativeDate.today
        ? widget.summary
        : null; // yesterday: use the reloaded _pending without OT details
    final otHours = resolvedSummary?.overtimeHours ?? 0;
    final otRate = widget.labour.otRate;
    try {
      await repository.payLabourWages(
        widget.labour.id,
        SalaryPayment(
          id: _operationId ??= repository.newId(),
          labourId: widget.labour.id,
          amount: _value,
          paidAt: QuarryTime.noonUtc(_relativeDate.resolve(widget.today)),
          note: _note.text.trim(),
          otHours: otHours,
          otRate: otHours > 0 ? otRate : 0,
        ),
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final pending = _pending;
    final remaining = pending == null
        ? 0.0
        : (pending - _value).clamp(0, double.infinity).toDouble();
    final tooHigh = pending != null && _value > pending;
    final controlsEnabled =
        !_submitting &&
        _loadingPending == false &&
        pending != null &&
        pending > 0;
    final subtitle = _loadingPending
        ? '${widget.labour.name} · Loading pending…'
        : '${widget.labour.name} · Pending ${Fmt.rupees(pending ?? 0)}';

    return LabourSheetShell(
      submitting: _submitting,
      title: 'Pay Wages',
      subtitle: subtitle,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_loadingPending) ...[
            const LinearProgressIndicator(),
            SizedBox(height: dimensions.height(14)),
          ],
          const AppFormLabel('Payment Amount (₹)'),
          TextField(
            key: const ValueKey('labour-pay-amount'),
            controller: _amount,
            enabled: controlsEnabled,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
            style: TextStyle(
              color: AppColors.primary,
              fontSize: dimensions.font(20),
              fontWeight: FontWeight.w800,
            ),
            decoration: InputDecoration(
              hintText: '0',
              prefixText: '₹ ',
              errorText: tooHigh ? 'Amount cannot exceed pending wages' : null,
            ),
          ),
          SizedBox(height: dimensions.height(10)),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('labour-pay-half'),
                  onPressed: controlsEnabled
                      ? () => _setAmount(pending / 2)
                      : null,
                  child: const Text('Half'),
                ),
              ),
              SizedBox(width: dimensions.width(8)),
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('labour-pay-full'),
                  onPressed: controlsEnabled ? () => _setAmount(pending) : null,
                  child: const Text('Full pending'),
                ),
              ),
            ],
          ),
          SizedBox(height: dimensions.height(18)),
          const AppFormLabel('Date'),
          LabourDateSelector(
            value: _relativeDate,
            today: widget.today,
            periodStart: widget.summary.periodStart,
            onChanged: _submitting ? null : _chooseDate,
          ),
          SizedBox(height: dimensions.height(18)),
          const AppFormLabel('Note (optional)'),
          TextField(
            key: const ValueKey('labour-pay-note'),
            controller: _note,
            enabled: controlsEnabled,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Payment details'),
          ),
          SizedBox(height: dimensions.height(16)),
          LabourDarkSummary(
            label: 'Remaining Pending',
            value: Fmt.rupees(remaining),
            secondary: '${Fmt.rupees(pending ?? 0)} – ${Fmt.rupees(_value)}',
          ),
        ],
      ),
      footer: LabourSheetFooter(
        actionKey: const ValueKey('labour-pay-submit'),
        label: _value > 0 ? 'Pay Wages (${Fmt.rupees(_value)})' : 'Pay Wages',
        onSubmit: _submit,
        enabled: _valid,
        submitting: _submitting || _loadingPending,
      ),
    );
  }
}
