import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import '../model/labour.dart';

/// Add or edit a labour / worker record: name, phone number, salary and OT.
class LabourFormPage extends StatefulWidget {
  const LabourFormPage({super.key, this.labour});

  final Labour? labour;

  @override
  State<LabourFormPage> createState() => _LabourFormPageState();
}

class _LabourFormPageState extends State<LabourFormPage>
    with ReadOnlyFormGuard<LabourFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _salary;
  late final TextEditingController _otRate;

  bool _submitting = false;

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
    _otRate = TextEditingController(
      text: (l != null && l.otRate != 0) ? l.otRate.toStringAsFixed(0) : '',
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _salary.dispose();
    _otRate.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _submitting) return;
    setState(() => _submitting = true);

    final repo = RepositoryScope.read(context);
    final labour =
        (widget.labour ??
                Labour(id: repo.newId(), name: '', createdAt: DateTime.now()))
            .copyWith(
              name: _name.text.trim(),
              phone: _phone.text.trim(),
              salary: double.tryParse(_salary.text.trim()) ?? 0,
              otHours: (double.tryParse(_otRate.text.trim()) ?? 0) > 0 ? 1 : 0,
              otRate: double.tryParse(_otRate.text.trim()) ?? 0,
            );
    try {
      await repo.saveLabour(labour);
      if (!mounted) return;
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<void> _delete() async {
    final payments = widget.labour!.payments;
    final ok = await confirmDialog(
      context,
      title: 'Delete labour?',
      message: payments.isNotEmpty
          ? 'Delete "${widget.labour!.name}"? Their ${payments.length} '
                'salary payment(s) will go with them until restored. '
                '$recentlyDeletedNote'
          : 'Delete "${widget.labour!.name}"? $recentlyDeletedNote',
    );
    if (!ok || !mounted || _submitting) return;
    setState(() => _submitting = true);
    final repo = RepositoryScope.read(context);
    try {
      await repo.deleteLabour(widget.labour!.id);
      if (!mounted) return;
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final onlyDigits = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))];

    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isEdit ? 'Edit Labour' : 'New Labour'),
          actions: [
            if (_isEdit)
              IconButton(
                tooltip: 'Delete',
                onPressed: _submitting ? null : _delete,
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
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? 'Enter labour name'
                    : null,
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                inputFormatters: const [phoneInputFormatter],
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
                decoration: const InputDecoration(
                  labelText: 'Salary',
                  prefixText: '₹ ',
                ),
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              TextFormField(
                controller: _otRate,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: onlyDigits,
                decoration: const InputDecoration(
                  labelText: 'OT rate / hr',
                  prefixText: '₹ ',
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
            child: ElevatedButton(
              onPressed: _submitting ? null : _save,
              child: _submitting
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    )
                  : Text(_isEdit ? 'Save Changes' : 'Add Labour'),
            ),
          ),
        ),
      ),
    );
  }
}
