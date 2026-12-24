import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_form_widgets.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/attendance_day.dart';
import '../model/labour.dart';
import '../model/overtime_entry.dart';
import '../model/payroll_parsing.dart';
import 'labour_sheet_widgets.dart';

Future<bool> showLabourOvertimeSheet(
  BuildContext context, {
  required Labour labour,
  required List<AttendanceDay> attendance,
  required DateTime? periodStart,
  DateTime? today,
}) async =>
    (await showLabourSheet<bool>(
      context,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => LabourOvertimeSheet(
        labour: labour,
        attendance: attendance,
        periodStart: periodStart,
        today: today,
      ),
    )) ??
    false;

class LabourOvertimeSheet extends StatefulWidget {
  const LabourOvertimeSheet({
    super.key,
    required this.labour,
    required this.attendance,
    required this.periodStart,
    this.today,
  });

  final Labour labour;
  final List<AttendanceDay> attendance;
  final DateTime? periodStart;
  final DateTime? today;

  @override
  State<LabourOvertimeSheet> createState() => _LabourOvertimeSheetState();
}

class _LabourOvertimeSheetState extends State<LabourOvertimeSheet> {
  LabourRelativeDate _relativeDate = LabourRelativeDate.today;
  late final TextEditingController _note;
  final Map<String, String> _draftIds = {};
  double _hours = 1;
  double _rate = 0;
  String? _existingId;
  bool _submitting = false;

  DateTime get _date => _relativeDate.resolve(widget.today);

  @override
  void initState() {
    super.initState();
    _note = TextEditingController();
    _preload();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  AttendanceDay? _entryFor(DateTime date) {
    for (final day in widget.attendance) {
      if (DateUtils.isSameDay(day.date, date)) return day;
    }
    return null;
  }

  void _preload() {
    final entry = _entryFor(_date);
    _existingId = entry?.overtimeId;
    _hours = entry != null && entry.overtimeHours >= 0.5
        ? entry.overtimeHours.clamp(0.5, 16).toDouble()
        : 1;
    _rate = entry?.overtimeId == null
        ? widget.labour.otRate
        : entry!.overtimeRate;
    _note.text = entry?.overtimeNote ?? '';
  }

  void _chooseDate(LabourRelativeDate value) {
    setState(() {
      _relativeDate = value;
      _preload();
    });
  }

  void _step(double amount) => setState(() {
    _hours = (_hours + amount).clamp(0.5, 16).toDouble();
  });

  String get _hoursLabel => _hours.toStringAsFixed(1);
  double get _amount => _hours * _rate;

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    final repository = RepositoryScope.read(context);
    final dateKey = PayrollParsing.dateWire(_date);
    final id =
        _existingId ?? _draftIds.putIfAbsent(dateKey, () => repository.newId());
    try {
      await repository.logLabourOvertime(
        OvertimeEntry(
          id: id,
          labourId: widget.labour.id,
          workDate: _date,
          hours: _hours,
          rate: _rate,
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
    const quick = [
      LabourQuickOption(value: '1', label: '1 hr'),
      LabourQuickOption(value: '1.5', label: '1.5 hrs'),
      LabourQuickOption(value: '2', label: '2 hrs'),
      LabourQuickOption(value: '3', label: '3 hrs'),
      LabourQuickOption(value: '4', label: '4 hrs'),
    ];
    final selectedQuick =
        quick.any((option) => double.parse(option.value) == _hours)
        ? quick
              .firstWhere((option) => double.parse(option.value) == _hours)
              .value
        : null;
    const action = 'Save OT';

    return LabourSheetShell(
      submitting: _submitting,
      title: 'Log Overtime Hours',
      subtitle: '${widget.labour.name} · ${Fmt.rupees(_rate)} / hr',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppFormLabel('Date'),
          LabourDateSelector(
            value: _relativeDate,
            today: widget.today,
            periodStart: widget.periodStart,
            onChanged: _submitting ? null : _chooseDate,
          ),
          SizedBox(height: dimensions.height(18)),
          const AppFormLabel('Overtime Hours'),
          Container(
            width: double.infinity,
            padding: dimensions.insets(left: 8, top: 8, right: 8, bottom: 8),
            decoration: BoxDecoration(
              color: context.colors.surfaceLight,
              border: Border.all(color: context.colors.border),
              borderRadius: BorderRadius.circular(dimensions.scale(12)),
            ),
            child: Row(
              children: [
                _StepButton(
                  buttonKey: const ValueKey('labour-ot-minus'),
                  icon: Icons.remove_rounded,
                  onPressed: _submitting || _hours <= 0.5
                      ? null
                      : () => _step(-0.5),
                ),
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        _hoursLabel,
                        key: const ValueKey('labour-ot-hours'),
                        style: TextStyle(
                          fontSize: dimensions.font(30),
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      SizedBox(width: dimensions.width(5)),
                      Text(
                        'hrs',
                        style: TextStyle(
                          color: AppColors.textMuted,
                          fontSize: dimensions.font(14),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                _StepButton(
                  buttonKey: const ValueKey('labour-ot-plus'),
                  icon: Icons.add_rounded,
                  onPressed: _submitting || _hours >= 16
                      ? null
                      : () => _step(0.5),
                ),
              ],
            ),
          ),
          SizedBox(height: dimensions.height(12)),
          LabourQuickChips(
            options: quick,
            selected: selectedQuick,
            onSelected: _submitting
                ? null
                : (value) => setState(() => _hours = double.parse(value)),
          ),
          SizedBox(height: dimensions.height(18)),
          const AppFormLabel('Reason / Note (optional)'),
          TextField(
            key: const ValueKey('labour-ot-note'),
            controller: _note,
            enabled: !_submitting,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'Reason or work details',
            ),
          ),
          SizedBox(height: dimensions.height(16)),
          LabourDarkSummary(
            label: 'Overtime Pay',
            value: '+ ${Fmt.rupees(_amount)}',
            secondary: '$_hoursLabel hrs × ${Fmt.rupees(_rate)} / hr',
          ),
        ],
      ),
      footer: LabourSheetFooter(
        actionKey: const ValueKey('labour-ot-submit'),
        label: '$action (+ ${Fmt.rupees(_amount)})',
        onSubmit: _submit,
        enabled: _hours >= 0.5 && _hours <= 16,
        submitting: _submitting,
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.buttonKey,
    required this.icon,
    required this.onPressed,
  });

  final Key buttonKey;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: context.dimensions.touchHeight(48),
    child: OutlinedButton(
      key: buttonKey,
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        padding: EdgeInsets.zero,
        backgroundColor: context.colors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(context.dimensions.scale(10)),
        ),
      ),
      child: Icon(icon, color: AppColors.primary),
    ),
  );
}
