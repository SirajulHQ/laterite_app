import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/quarry_time.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_form_widgets.dart';
import '../../../core/widgets/app_segmented_control.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/labour.dart';
import '../model/labour_form_rules.dart';
import '../model/labour_history_counts.dart';
import '../model/wage_type.dart';

class LabourFormPage extends StatefulWidget {
  const LabourFormPage({super.key, this.labour});

  static const deletedResult = 'deleted';

  final Labour? labour;

  @override
  State<LabourFormPage> createState() => _LabourFormPageState();
}

class _LabourFormPageState extends State<LabourFormPage>
    with ReadOnlyFormGuard<LabourFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _wageRate;
  late final TextEditingController _otRate;
  late String _role;
  late WageType _wageType;

  bool _submitting = false;
  bool _confirmingDelete = false;
  String? _draftId;

  bool get _isEdit => widget.labour != null;
  bool get _needsReview => widget.labour?.needsWageReview ?? false;

  @override
  void initState() {
    super.initState();
    final labour = widget.labour;
    _name = TextEditingController(text: labour?.name ?? '');
    _phone = TextEditingController(text: labour?.phone ?? '');
    _role = LabourFormRules.selectedRole(labour?.role ?? '');
    _wageType = labour?.wageType ?? WageType.daily;
    _wageRate = TextEditingController(
      text: labour == null || labour.needsWageReview
          ? LabourFormRules.defaultWageRate
          : LabourFormRules.numberText(labour.wageRate),
    );
    _otRate = TextEditingController(
      text: labour == null
          ? LabourFormRules.defaultOvertimeRate
          : LabourFormRules.numberText(labour.otRate),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _wageRate.dispose();
    _otRate.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_submitting || !_formKey.currentState!.validate()) return;
    setState(() => _submitting = true);

    final repository = RepositoryScope.read(context);
    final original = widget.labour;
    final today = QuarryTime.today();
    final worker =
        (original ??
                Labour(
                  id: _draftId ??= repository.newId(),
                  name: '',
                  createdAt: DateTime.now().toUtc(),
                ))
            .copyWith(
              name: _name.text.trim(),
              phone: _phone.text.trim(),
              role: _role,
              wageType: _wageType,
              wageRate: double.parse(_wageRate.text.trim()),
              otRate: double.tryParse(_otRate.text.trim()) ?? 0,
              wageEffectiveFrom: original == null || original.needsWageReview
                  ? today
                  : original.wageEffectiveFrom,
            );

    try {
      await repository.saveLabour(worker);
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  static String deleteMessage(String name, LabourHistoryCounts? counts) {
    final history = counts == null
        ? ''
        : ' History: ${counts.attendance} attendance, ${counts.overtime} OT, '
              '${counts.advances} advances, ${counts.salaryPayments} payments.';
    return 'Delete "$name"?$history Their payroll history will be deleted '
        'with them until restored. $recentlyDeletedNote';
  }

  Future<void> _delete() async {
    final labour = widget.labour;
    if (labour == null || _submitting || _confirmingDelete) return;
    final repository = RepositoryScope.read(context);
    setState(() => _confirmingDelete = true);
    final bool confirmed;
    try {
      LabourHistoryCounts? counts;
      try {
        counts = await repository.countLabourHistory(labour.id);
      } catch (_) {
        counts = null;
      }
      if (!mounted) return;
      confirmed = await confirmActionDialog(
        context,
        title: 'Delete worker?',
        message: deleteMessage(labour.name, counts),
        confirmLabel: 'Delete Worker',
      );
    } finally {
      if (mounted) setState(() => _confirmingDelete = false);
    }
    if (!confirmed || !mounted || _submitting) return;
    setState(() => _submitting = true);
    try {
      await repository.deleteLabour(labour.id);
      if (!mounted) return;
      Navigator.pop(context, LabourFormPage.deletedResult);
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final numberFormatters = <TextInputFormatter>[
      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
    ];

    return PopScope(
      canPop: !_submitting && !_confirmingDelete,
      child: Scaffold(
        backgroundColor: colors.background,
        appBar: SlateAppBar(
          title: _isEdit ? 'Edit Worker' : 'Add Worker',
          titleFontSize: 17,
          titleSpacing: 0,
          toolbarHeight: dimensions.touchHeight(56),
          actions: [
            AppFormSaveAction(
              buttonKey: const ValueKey('labour-form-save-action'),
              submitting: _submitting,
              onPressed: _save,
            ),
          ],
        ),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: dimensions.insets(
              left: 16,
              top: 16,
              right: 16,
              bottom: 24,
            ),
            children: [
              const AppFormLabel('Full name'),
              TextFormField(
                key: const ValueKey('labour-form-name'),
                controller: _name,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                validator: LabourFormRules.validateName,
                decoration: _decoration('e.g. Hameed P.'),
              ),
              _gap(),
              const AppFormLabel('Phone number'),
              TextFormField(
                key: const ValueKey('labour-form-phone'),
                controller: _phone,
                enabled: !_submitting,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                inputFormatters: const [phoneInputFormatter],
                validator: (value) => LabourFormRules.validatePhone(
                  value,
                  original: widget.labour?.phone ?? '',
                ),
                decoration: _decoration('+91 98470 00000'),
              ),
              _gap(),
              const AppFormLabel('Role'),
              DropdownButtonFormField<String>(
                key: const ValueKey('labour-form-role'),
                initialValue: _role,
                isExpanded: true,
                decoration: _decoration('Select role'),
                items: [
                  for (final role in LabourFormRules.roleOptionsFor(
                    widget.labour?.role ?? '',
                  ))
                    DropdownMenuItem(value: role, child: Text(role)),
                ],
                onChanged: _submitting
                    ? null
                    : (value) {
                        if (value != null) setState(() => _role = value);
                      },
              ),
              _gap(),
              const AppFormLabel('Wage type'),
              AppSegmentedControl<WageType>(
                key: const ValueKey('labour-form-wage-type'),
                options: const [
                  AppSegmentedOption(value: WageType.daily, label: 'Daily'),
                  AppSegmentedOption(
                    value: WageType.perLoad,
                    label: 'Per Load',
                  ),
                ],
                value: _wageType,
                onChanged: _submitting
                    ? null
                    : (value) => setState(() => _wageType = value),
              ),
              if (_needsReview) ...[
                SizedBox(height: dimensions.height(8)),
                Text(
                  'Review wage rate',
                  key: const ValueKey('labour-form-review-warning'),
                  style: TextStyle(
                    color: AppColors.warning,
                    fontSize: dimensions.font(12.5),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              _gap(),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppFormLabel(
                          _wageType == WageType.daily
                              ? 'Wage rate (₹)'
                              : 'Rate per load (₹)',
                        ),
                        TextFormField(
                          key: const ValueKey('labour-form-wage-rate'),
                          controller: _wageRate,
                          enabled: !_submitting,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: numberFormatters,
                          validator: LabourFormRules.validateWage,
                          decoration: _decoration('950'),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: dimensions.width(12)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AppFormLabel('OT rate (₹ / hr)'),
                        TextFormField(
                          key: const ValueKey('labour-form-ot-rate'),
                          controller: _otRate,
                          enabled: !_submitting,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: numberFormatters,
                          validator: LabourFormRules.validateOvertime,
                          decoration: _decoration('150'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_isEdit) ...[
                SizedBox(height: dimensions.height(28)),
                SizedBox(
                  height: dimensions.touchHeight(48),
                  child: OutlinedButton.icon(
                    key: const ValueKey('labour-form-delete'),
                    onPressed: _submitting || _confirmingDelete
                        ? null
                        : _delete,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete worker'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.warn,
                      side: const BorderSide(color: AppColors.warn),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          dimensions.scale(14),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        bottomNavigationBar: AppFormSubmitBar(
          buttonKey: const ValueKey('labour-form-submit'),
          submitting: _submitting,
          enabled: !_confirmingDelete,
          onPressed: _save,
          label: 'Save Worker',
          radius: 14,
        ),
      ),
    );
  }

  Widget _gap() => SizedBox(height: context.dimensions.height(16));

  InputDecoration _decoration(String hint) {
    final dimensions = context.dimensions;
    return appFormInputDecoration(
      context,
      hint: hint,
      radius: 14,
      outline: AppColors.inputOutline,
      hintColor: AppColors.placeholder,
    ).copyWith(
      contentPadding: EdgeInsets.symmetric(
        horizontal: dimensions.width(16),
        vertical: dimensions.height(11),
      ),
    );
  }
}
