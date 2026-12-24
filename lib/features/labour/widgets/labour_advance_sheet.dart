import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_form_widgets.dart';
import '../../../core/widgets/app_segmented_control.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/labour.dart';
import '../model/labour_advance.dart';
import 'labour_sheet_widgets.dart';

Future<bool> showLabourAdvanceSheet(
  BuildContext context, {
  required Labour labour,
  required double pending,
  required DateTime? periodStart,
  DateTime? today,
}) async =>
    (await showLabourSheet<bool>(
      context,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => LabourAdvanceSheet(
        labour: labour,
        pending: pending,
        periodStart: periodStart,
        today: today,
      ),
    )) ??
    false;

class LabourAdvanceSheet extends StatefulWidget {
  const LabourAdvanceSheet({
    super.key,
    required this.labour,
    required this.pending,
    required this.periodStart,
    this.today,
  });

  final Labour labour;
  final double pending;
  final DateTime? periodStart;
  final DateTime? today;

  @override
  State<LabourAdvanceSheet> createState() => _LabourAdvanceSheetState();
}

class _LabourAdvanceSheetState extends State<LabourAdvanceSheet> {
  late final TextEditingController _amount;
  late final TextEditingController _note;
  LabourRelativeDate _relativeDate = LabourRelativeDate.today;
  PaymentMethod _method = PaymentMethod.cash;
  bool _submitting = false;
  String? _operationId;

  double get _value => double.tryParse(_amount.text.trim()) ?? 0;
  bool get _valid => _value > 0 && _value <= widget.pending;

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController()..addListener(_changed);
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

  void _changed() => setState(() {});

  void _quick(String value) {
    _amount.text = value;
    _amount.selection = TextSelection.collapsed(offset: value.length);
  }

  Future<void> _submit() async {
    if (_submitting || !_valid) return;
    setState(() => _submitting = true);
    final repository = RepositoryScope.read(context);
    try {
      await repository.recordLabourAdvance(
        LabourAdvance(
          id: _operationId ??= repository.newId(),
          labourId: widget.labour.id,
          advanceDate: _relativeDate.resolve(widget.today),
          amount: _value,
          method: _method,
          note: _note.text.trim(),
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
    final remaining = (widget.pending - _value).clamp(0, double.infinity);
    final amountError = _value > widget.pending
        ? 'Amount cannot exceed pending wages'
        : null;
    const quick = [
      LabourQuickOption(value: '500', label: '₹ 500'),
      LabourQuickOption(value: '1000', label: '₹ 1,000'),
      LabourQuickOption(value: '2000', label: '₹ 2,000'),
      LabourQuickOption(value: '3000', label: '₹ 3,000'),
    ];

    return LabourSheetShell(
      submitting: _submitting,
      title: 'Record Cash Advance',
      subtitle: '${widget.labour.name} · Pending ${Fmt.rupees(widget.pending)}',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppFormLabel('Advance Amount (₹)'),
          TextField(
            key: const ValueKey('labour-advance-amount'),
            controller: _amount,
            enabled: !_submitting,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
            style: TextStyle(
              color: AppColors.warn,
              fontSize: dimensions.font(20),
              fontWeight: FontWeight.w800,
            ),
            decoration: InputDecoration(
              hintText: '0',
              prefixText: '₹ ',
              errorText: amountError,
            ),
          ),
          SizedBox(height: dimensions.height(12)),
          LabourQuickChips(
            options: quick,
            selected: quick.any((option) => option.value == _amount.text)
                ? _amount.text
                : null,
            onSelected: _submitting ? null : _quick,
          ),
          SizedBox(height: dimensions.height(18)),
          const AppFormLabel('Date'),
          LabourDateSelector(
            value: _relativeDate,
            today: widget.today,
            periodStart: widget.periodStart,
            onChanged: _submitting
                ? null
                : (value) => setState(() => _relativeDate = value),
          ),
          SizedBox(height: dimensions.height(18)),
          const AppFormLabel('Paid Via'),
          AppSegmentedControl<PaymentMethod>(
            key: const ValueKey('labour-advance-method'),
            options: const [
              AppSegmentedOption(value: PaymentMethod.cash, label: 'Cash'),
              AppSegmentedOption(value: PaymentMethod.upi, label: 'UPI / GPay'),
            ],
            value: _method,
            onChanged: _submitting
                ? null
                : (value) => setState(() => _method = value),
          ),
          SizedBox(height: dimensions.height(18)),
          const AppFormLabel('Note (optional)'),
          TextField(
            key: const ValueKey('labour-advance-note'),
            controller: _note,
            enabled: !_submitting,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'e.g. Personal / medical advance',
            ),
          ),
          SizedBox(height: dimensions.height(16)),
          LabourDarkSummary(
            label: 'Remaining Pending',
            value: Fmt.rupees(remaining),
            secondary: '${Fmt.rupees(widget.pending)} – ${Fmt.rupees(_value)}',
          ),
        ],
      ),
      footer: LabourSheetFooter(
        actionKey: const ValueKey('labour-advance-submit'),
        label: _value > 0
            ? 'Save Advance (- ${Fmt.rupees(_value)})'
            : 'Save Advance',
        onSubmit: _submit,
        enabled: _valid,
        submitting: _submitting,
      ),
    );
  }
}
