import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../loading/controller/repository_provider.dart';
import '../model/labour.dart';

/// Add or edit a labour / worker record: name, phone number, salary and OT.
class LabourFormPage extends StatefulWidget {
  const LabourFormPage({super.key, this.labour});

  final Labour? labour;

  @override
  State<LabourFormPage> createState() => _LabourFormPageState();
}

class _LabourFormPageState extends State<LabourFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _salary;
  late final TextEditingController _otHours;
  late final TextEditingController _otRate;

  bool get _isEdit => widget.labour != null;

  @override
  void initState() {
    super.initState();
    final l = widget.labour;
    _name = TextEditingController(text: l?.name ?? '');
    _phone = TextEditingController(text: l?.phone ?? '');
    _salary = TextEditingController(
      text: (l != null && l.salary != 0) ? l.salary.toStringAsFixed(0) : '',
    );
    _otHours = TextEditingController(
      text: (l != null && l.otHours != 0) ? Fmt.qty(l.otHours) : '',
    );
    _otRate = TextEditingController(
      text: (l != null && l.otRate != 0) ? l.otRate.toStringAsFixed(0) : '',
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _salary.dispose();
    _otHours.dispose();
    _otRate.dispose();
    super.dispose();
  }

  double get _overtime =>
      (double.tryParse(_otHours.text.trim()) ?? 0) *
      (double.tryParse(_otRate.text.trim()) ?? 0);

  double get _total => (double.tryParse(_salary.text.trim()) ?? 0) + _overtime;

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final repo = RepositoryScope.read(context);
    final labour =
        (widget.labour ??
                Labour(id: repo.newId(), name: '', createdAt: DateTime.now()))
            .copyWith(
              name: _name.text.trim(),
              phone: _phone.text.trim(),
              salary: double.tryParse(_salary.text.trim()) ?? 0,
              otHours: double.tryParse(_otHours.text.trim()) ?? 0,
              otRate: double.tryParse(_otRate.text.trim()) ?? 0,
            );
    await repo.saveLabour(labour);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final ok = await confirmDialog(
      context,
      title: 'Delete labour?',
      message: 'This removes "${widget.labour!.name}".',
    );
    if (!ok || !mounted) return;
    final repo = RepositoryScope.read(context);
    await repo.deleteLabour(widget.labour!.id);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final onlyDigits = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))];

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'Edit Labour' : 'New Labour'),
        actions: [
          if (_isEdit)
            IconButton(
              tooltip: 'Delete',
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
          children: [
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Labour name *',
                prefixIcon: Icon(Icons.person_outline),
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Enter labour name' : null,
            ),
            SizedBox(height: (Dimensions.height10 * 1.4)),
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Phone number',
                prefixIcon: Icon(Icons.phone_outlined),
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 1.4)),
            TextFormField(
              controller: _salary,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: onlyDigits,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Salary',
                prefixText: '₹ ',
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 1.4)),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _otHours,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: onlyDigits,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'OT hours',
                      suffixText: 'hr',
                    ),
                  ),
                ),
                SizedBox(width: (Dimensions.width10 * 1.2)),
                Expanded(
                  child: TextFormField(
                    controller: _otRate,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: onlyDigits,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'OT rate / hr',
                      prefixText: '₹ ',
                    ),
                  ),
                ),
              ],
            ),
            SizedBox(height: (Dimensions.height10 * 1.2)),
            _OvertimePreview(amount: _overtime),
            SizedBox(height: (Dimensions.height10 * 1.2)),
            _TotalPreview(amount: _total),
            SizedBox(height: (Dimensions.height10 * 2.4)),
            ElevatedButton(
              onPressed: _save,
              child: Text(_isEdit ? 'Save Changes' : 'Add Labour'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Live total (salary + OT) shown under the pay fields.
class _TotalPreview extends StatelessWidget {
  const _TotalPreview({required this.amount});

  final double amount;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: (Dimensions.width10 * 1.4),
        vertical: (Dimensions.height10 * 1.1),
      ),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(Icons.payments_outlined, color: AppColors.primary),
          SizedBox(width: (Dimensions.width10 * 1.0)),
          Text(
            'Total pay',
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: (Dimensions.font16 * 0.85),
            ),
          ),
          const Spacer(),
          Text(
            Fmt.money(amount),
            style: TextStyle(
              color: AppColors.primary,
              fontWeight: FontWeight.w700,
              fontSize: (Dimensions.font20 * 0.95),
            ),
          ),
        ],
      ),
    );
  }
}

/// Live overtime amount (OT hours × rate) shown under the OT fields.
class _OvertimePreview extends StatelessWidget {
  const _OvertimePreview({required this.amount});

  final double amount;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      children: [
        Icon(
          Icons.schedule_outlined,
          size: (Dimensions.iconSize16 * 1.1),
          color: colors.textTertiary,
        ),
        SizedBox(width: (Dimensions.width10 * 0.8)),
        Text(
          'Overtime pay',
          style: TextStyle(
            color: colors.textSecondary,
            fontSize: (Dimensions.font16 * 0.82),
          ),
        ),
        const Spacer(),
        Text(
          Fmt.money(amount),
          style: TextStyle(
            color: colors.textPrimary,
            fontWeight: FontWeight.w600,
            fontSize: (Dimensions.font16 * 0.9),
          ),
        ),
      ],
    );
  }
}
