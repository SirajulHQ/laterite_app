import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/decimal_math.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/quarry_time.dart';
import '../../../core/utils/image_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_form_widgets.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/date_pick_sheets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../../labour/model/labour.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/expense.dart';
import '../widgets/bill_image_view.dart';

/// Add or edit an expense.
class ExpenseFormPage extends StatefulWidget {
  const ExpenseFormPage({super.key, this.expense});

  final Expense? expense;

  @override
  State<ExpenseFormPage> createState() => _ExpenseFormPageState();
}

class _ExpenseFormPageState extends State<ExpenseFormPage>
    with ReadOnlyFormGuard<ExpenseFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _title;
  late final TextEditingController _amount;
  late final TextEditingController _hours;
  late final TextEditingController _rate; // hourly categories: rate/hr
  late final TextEditingController _padhaarRate; // Padhaar: price per unit
  late final TextEditingController _padhaarQty; // Padhaar: quantity
  late final TextEditingController _notes;
  late final TextEditingController _otHours;

  late ExpenseCategory _category;
  late DateTime _spentAt;
  String _billImagePath = '';
  String _labourId = '';
  String _truckId = '';
  bool _submitting = false;
  final bool _confirmingDelete = false;
  String? _draftId;

  bool get _isEdit => widget.expense != null;
  bool get _isHourly => _category.hourlyRated;
  bool get _isSalary => _category == ExpenseCategory.salary;
  bool get _isPadhaar => _category == ExpenseCategory.padhaar;

  @override
  void initState() {
    super.initState();
    final e = widget.expense;
    _category = e?.category ?? ExpenseCategory.fuel;
    _spentAt = e?.spentAt ?? DateTime.now();
    _billImagePath = e?.billImagePath ?? '';
    _title = TextEditingController(text: e?.title ?? '');
    _amount = TextEditingController(
      text: (e != null && !e.category.hourlyRated && e.amount != 0)
          ? e.amount.toStringAsFixed(0)
          : '',
    );
    _hours = TextEditingController(
      text: (e != null && e.hours != 0) ? Fmt.qty(e.hours) : '',
    );
    _rate = TextEditingController(
      text: (e != null && e.hourlyRate != 0)
          ? e.hourlyRate.toStringAsFixed(0)
          : '',
    );
    // Plain text at the stored precision (4 and 2 decimals, no grouping), so
    // opening and saving an unchanged Padhaar cannot move its quantity, rate
    // or amount. Fmt.qty would show 2 decimals with a thousands separator, and
    // toStringAsFixed(0) would drop the paise.
    _padhaarQty = TextEditingController(
      text: (e != null && e.quantity != null)
          ? DecimalMath.toPlainString(e.quantity!, maxPlaces: 4)
          : '',
    );
    _padhaarRate = TextEditingController(
      text: (e != null && e.rate != null)
          ? DecimalMath.toPlainString(e.rate!, maxPlaces: 2)
          : '',
    );
    _notes = TextEditingController(text: e?.notes ?? '');
    _otHours = TextEditingController(
      text: (e != null && e.otHours != 0) ? Fmt.qty(e.otHours) : '',
    );
    _labourId = e?.labourId ?? '';
    _truckId = e?.truckId ?? '';
  }

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    _hours.dispose();
    _rate.dispose();
    _padhaarQty.dispose();
    _padhaarRate.dispose();
    _notes.dispose();
    _otHours.dispose();
    super.dispose();
  }

  /// The labour selected for a salary expense, or null if none / not salary.
  Labour? get _selectedLabour {
    if (!_isSalary || _labourId.isEmpty) return null;
    return RepositoryScope.read(context).labourById(_labourId);
  }

  /// Padhaar quantity as typed, rounded half-up to the 4 decimals the column
  /// keeps (numeric(14,4)); null while the field is empty or not a number.
  double? get _padhaarQuantityValue {
    final v = double.tryParse(_padhaarQty.text.trim());
    return v == null ? null : DecimalMath.roundHalfUp(v, 4);
  }

  /// Padhaar rate as typed, rounded half-up to the 2 decimals the column
  /// keeps (numeric(14,2)).
  double? get _padhaarRateValue {
    final v = double.tryParse(_padhaarRate.text.trim());
    return v == null ? null : DecimalMath.roundHalfUp(v, 2);
  }

  double get _computedAmount {
    if (_isSalary) {
      final labour = _selectedLabour;
      if (labour == null) return 0;
      final ot = (double.tryParse(_otHours.text.trim()) ?? 0) * labour.otRate;
      return labour.salary + ot;
    }
    return Expense.computeAmount(
      category: _category,
      amount: double.tryParse(_amount.text.trim()) ?? 0,
      hours: double.tryParse(_hours.text.trim()) ?? 0,
      hourlyRate: double.tryParse(_rate.text.trim()) ?? 0,
      quantity: _padhaarQuantityValue,
      rate: _padhaarRateValue,
    );
  }

  Future<void> _pickImage() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;

    try {
      final path = await ImageHelper.pickImagePath(source);
      if (path != null && mounted) {
        setState(() => _billImagePath = path);
      }
    } catch (e) {
      if (mounted) {
        ToastificationHelper.showError(context, 'Could not pick image: $e');
      }
    }
  }

  Future<void> _pickDate() async {
    // Dates are quarry (IST) days, whatever timezone the phone is in.
    final today = QuarryTime.today();
    final picked = await showSingleDateSheet(
      context,
      initial: QuarryTime.dayOfInstant(_spentAt),
      today: today,
    );
    if (picked != null) {
      final moved = QuarryTime.onDay(_spentAt, picked);
      final now = DateTime.now().toUtc();
      // Keep the IST time of day, but never a future moment on today.
      setState(() => _spentAt = moved.isAfter(now) ? now : moved);
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _submitting) return;

    if (_isSalary && _selectedLabour == null) {
      ToastificationHelper.showWarning(context, 'Select a labour first.');
      return;
    }

    final amount = _computedAmount;
    if (amount <= 0) {
      ToastificationHelper.showWarning(
        context,
        'Enter an amount greater than zero.',
      );
      return;
    }

    setState(() => _submitting = true);

    final repo = RepositoryScope.read(context);
    final labour = _selectedLabour;
    final otHours = double.tryParse(_otHours.text.trim()) ?? 0;

    final expense =
        (widget.expense ??
                Expense(
                  id: _draftId ??= repo.newId(),
                  category: _category,
                  spentAt: _spentAt,
                  createdAt: DateTime.now(),
                ))
            .copyWith(
              category: _category,
              title: _isSalary ? (labour?.name ?? '') : _title.text.trim(),
              amount: (_isHourly || _isSalary)
                  ? 0
                  : (double.tryParse(_amount.text.trim()) ?? 0),
              hours: _isHourly ? (double.tryParse(_hours.text.trim()) ?? 0) : 0,
              hourlyRate: _isHourly
                  ? (double.tryParse(_rate.text.trim()) ?? 0)
                  : (_isSalary ? (labour?.otRate ?? 0) : 0),
              notes: _notes.text.trim(),
              billImagePath: _billImagePath,
              spentAt: _spentAt,
              labourId: _isSalary ? _labourId : '',
              // A salary is paid to labour, never to a vehicle.
              truckId: _isSalary ? '' : _truckId,
              otHours: _isSalary ? otHours : 0,
              // Stored at the columns' precision, the same values the amount
              // was computed from.
              quantity: _isPadhaar ? _padhaarQuantityValue : null,
              rate: _isPadhaar ? _padhaarRateValue : null,
            );

    // Persist the resolved total so hourly/salary entries store their value.
    final resolved = expense.copyWith(amount: amount);
    try {
      if (_isEdit) {
        await repo.updateExpense(resolved);
      } else {
        await repo.createExpense(resolved);
      }
      if (!mounted) return;
      Navigator.pop(context);
      ToastificationHelper.showSuccess(
        context,
        _isEdit ? 'Expense updated' : 'Expense added',
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<void> _delete() async {
    final ok = await confirmActionDialog(
      context,
      title: 'Delete expense?',
      message:
          'This expense will be moved to Recently Deleted. '
          'You can restore it within 30 days.',
      confirmLabel: 'Delete Expense',
    );
    if (!ok || !mounted || _submitting) return;
    setState(() => _submitting = true);
    final repo = RepositoryScope.read(context);
    try {
      await repo.deleteExpense(widget.expense!.id);
      if (!mounted) return;
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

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

  Widget _gap() => SizedBox(height: context.dimensions.height(16));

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
          title: _isEdit ? 'Edit Expense' : 'Add Expense',
          titleFontSize: 17,
          titleSpacing: 0,
          toolbarHeight: dimensions.touchHeight(56),
          actions: [
            AppFormSaveAction(
              buttonKey: const ValueKey('expense-form-save-action'),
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
              // Category and date share a row, as in the reference.
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 11,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AppFormLabel('Category'),
                        DropdownButtonFormField<ExpenseCategory>(
                          key: const ValueKey('expense-form-category'),
                          initialValue: _category,
                          isExpanded: true,
                          decoration: _decoration('Select category'),
                          items: [
                            for (final c in ExpenseCategory.values)
                              // Salary is paid through the Labour page
                              // (Pay Wages) and must not be entered here.
                              if (c != ExpenseCategory.salary)
                                DropdownMenuItem(
                                  value: c,
                                  child: Text(c.label),
                                ),
                          ],
                          onChanged: _submitting
                              ? null
                              : (value) {
                                  if (value != null) {
                                    setState(() => _category = value);
                                  }
                                },
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: dimensions.width(12)),
                  Expanded(
                    flex: 9,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AppFormLabel('Date'),
                        _DateField(
                          fieldKey: const ValueKey('expense-form-date'),
                          text: Fmt.quarryDate(_spentAt),
                          onTap: _pickDate,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              _gap(),

              if (_isSalary) ...[
                _buildSalaryFields(context, numberFormatters),
              ] else if (_isPadhaar) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const AppFormLabel('Quantity'),
                          TextFormField(
                            key: const ValueKey('expense-form-qty'),
                            controller: _padhaarQty,
                            enabled: !_submitting,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: numberFormatters,
                            onChanged: (_) => setState(() {}),
                            decoration: _decoration('e.g. 5'),
                            validator: (v) {
                              final n = double.tryParse((v ?? '').trim());
                              if (n == null || n <= 0) return 'Enter quantity';
                              return null;
                            },
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: dimensions.width(12)),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const AppFormLabel('Rate / unit (₹)'),
                          TextFormField(
                            key: const ValueKey('expense-form-unit-rate'),
                            controller: _padhaarRate,
                            enabled: !_submitting,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: numberFormatters,
                            onChanged: (_) => setState(() {}),
                            decoration: _decoration('200'),
                            validator: (v) {
                              final n = double.tryParse((v ?? '').trim());
                              if (n == null || n <= 0) return 'Enter rate';
                              return null;
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                SizedBox(height: dimensions.height(12)),
                _TotalPreview(amount: _computedAmount, showPaise: true),
                _gap(),
              ] else if (_isHourly) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const AppFormLabel('Hours'),
                          TextFormField(
                            key: const ValueKey('expense-form-hours'),
                            controller: _hours,
                            enabled: !_submitting,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: numberFormatters,
                            onChanged: (_) => setState(() {}),
                            decoration: _decoration('8'),
                            validator: (v) {
                              final n = double.tryParse((v ?? '').trim());
                              if (n == null || n <= 0) return 'Enter hours';
                              return null;
                            },
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: dimensions.width(12)),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const AppFormLabel('Rate / hr (₹)'),
                          TextFormField(
                            key: const ValueKey('expense-form-rate'),
                            controller: _rate,
                            enabled: !_submitting,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: numberFormatters,
                            onChanged: (_) => setState(() {}),
                            decoration: _decoration('450'),
                            validator: (v) {
                              final n = double.tryParse((v ?? '').trim());
                              if (n == null || n <= 0) return 'Enter rate';
                              return null;
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                SizedBox(height: dimensions.height(12)),
                _TotalPreview(amount: _computedAmount),
                _gap(),
              ] else ...[
                const AppFormLabel('Amount (₹)'),
                TextFormField(
                  key: const ValueKey('expense-form-amount'),
                  controller: _amount,
                  enabled: !_submitting,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: numberFormatters,
                  onChanged: (_) => setState(() {}),
                  decoration: _decoration('e.g. 11400'),
                  validator: (v) {
                    final n = double.tryParse((v ?? '').trim());
                    if (n == null || n <= 0) return 'Enter an amount';
                    return null;
                  },
                ),
                _gap(),
              ],

              if (!_isSalary) ...[
                const AppFormLabel('Vendor / Paid to'),
                TextFormField(
                  key: const ValueKey('expense-form-vendor'),
                  controller: _title,
                  enabled: !_submitting,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.next,
                  decoration: _decoration('e.g. Manjeri HP Pump'),
                ),
                _gap(),
              ],

              if (!_isSalary) _buildTruckField(context),

              _BillImagePicker(
                imagePath: _billImagePath,
                onPick: _pickImage,
                onRemove: () => setState(() => _billImagePath = ''),
              ),
              _gap(),

              const AppFormLabel('Notes (optional)'),
              TextFormField(
                key: const ValueKey('expense-form-notes'),
                controller: _notes,
                enabled: !_submitting,
                maxLines: 3,
                textCapitalization: TextCapitalization.sentences,
                decoration: _decoration('Anything worth remembering'),
              ),

              if (_isEdit) ...[
                SizedBox(height: dimensions.height(28)),
                SizedBox(
                  height: dimensions.touchHeight(48),
                  child: OutlinedButton.icon(
                    key: const ValueKey('expense-form-delete'),
                    onPressed: _submitting || _confirmingDelete
                        ? null
                        : _delete,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete expense'),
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
          buttonKey: const ValueKey('expense-form-submit'),
          submitting: _submitting,
          enabled: !_confirmingDelete,
          onPressed: _save,
          label: 'Save Expense',
          radius: 14,
        ),
      ),
    );
  }

  /// Salary-category inputs: pick a labour (salary auto-fills) and enter any
  /// overtime hours, which are costed at the labour's saved OT rate.
  Widget _buildSalaryFields(
    BuildContext context,
    List<TextInputFormatter> onlyDigits,
  ) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final labourList = RepositoryScope.of(context).labour;
    final labour = _selectedLabour;

    if (labourList.isEmpty) {
      return Container(
        width: double.infinity,
        padding: EdgeInsets.all(dimensions.scale(14)),
        decoration: BoxDecoration(
          color: colors.surfaceLight,
          borderRadius: BorderRadius.circular(dimensions.scale(14)),
          border: Border.all(color: colors.border),
        ),
        child: Text(
          'No labour records yet. Add a labour first, then record their '
          'salary here.',
          style: TextStyle(color: colors.textSecondary),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AppFormLabel('Labour'),
        DropdownButtonFormField<String>(
          key: const ValueKey('expense-form-labour'),
          initialValue: _labourId.isEmpty ? null : _labourId,
          isExpanded: true,
          decoration: _decoration('Select labour'),
          items: [
            for (final l in labourList)
              DropdownMenuItem(value: l.id, child: Text(l.name)),
          ],
          validator: (v) => (v == null || v.isEmpty) ? 'Select a labour' : null,
          onChanged: _submitting
              ? null
              : (v) => setState(() => _labourId = v ?? ''),
        ),
        SizedBox(height: dimensions.height(16)),

        // Auto-filled, read-only salary for the selected labour.
        const AppFormLabel('Salary'),
        Container(
          width: double.infinity,
          padding: dimensions.insets(left: 16, top: 13, right: 16, bottom: 13),
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular(dimensions.scale(14)),
            border: Border.all(color: AppColors.inputOutline),
          ),
          child: Text(
            labour != null ? Fmt.money(labour.salary) : '—',
            style: TextStyle(
              color: labour != null ? colors.textPrimary : colors.textTertiary,
              fontSize: dimensions.font(14.5),
            ),
          ),
        ),
        SizedBox(height: dimensions.height(16)),

        const AppFormLabel('OT hours (optional)'),
        TextFormField(
          key: const ValueKey('expense-form-ot-hours'),
          controller: _otHours,
          enabled: !_submitting,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: onlyDigits,
          onChanged: (_) => setState(() {}),
          decoration: _decoration('0').copyWith(
            helperText: labour != null && labour.otRate > 0
                ? 'OT rate ₹${labour.otRate.toStringAsFixed(0)}/hr'
                : null,
          ),
        ),
        SizedBox(height: dimensions.height(12)),
        _TotalPreview(amount: _computedAmount),
      ],
    );
  }

  /// Optional truck the expense was spent on (diesel, tyres, service). Hidden
  /// for salary, which is paid to labour. A truck that was linked but has
  /// since been deleted stays selectable so an edit does not drop the link.
  Widget _buildTruckField(BuildContext context) {
    final trucks = RepositoryScope.of(context).trucks;
    final linked = _truckId;
    final known = linked.isEmpty || trucks.any((t) => t.id == linked);
    if (trucks.isEmpty && known) return const SizedBox.shrink();

    return Padding(
      padding: EdgeInsets.only(bottom: context.dimensions.height(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppFormLabel('Truck (optional)'),
          DropdownButtonFormField<String>(
            key: const ValueKey('expense-form-truck'),
            initialValue: linked,
            isExpanded: true,
            decoration: _decoration('No truck'),
            items: [
              const DropdownMenuItem(value: '', child: Text('No truck')),
              if (!known)
                DropdownMenuItem(
                  value: linked,
                  child: const Text('Removed truck'),
                ),
              for (final t in trucks)
                DropdownMenuItem(
                  value: t.id,
                  child: Text(
                    t.number,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: _submitting
                ? null
                : (v) => setState(() => _truckId = v ?? ''),
          ),
        ],
      ),
    );
  }
}

/// Read-only styled date picker field matching the reference inputs.
class _DateField extends StatelessWidget {
  const _DateField({
    required this.fieldKey,
    required this.text,
    required this.onTap,
  });

  final Key fieldKey;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return InkWell(
      key: fieldKey,
      borderRadius: BorderRadius.circular(dimensions.scale(14)),
      onTap: onTap,
      child: Container(
        constraints: BoxConstraints(minHeight: dimensions.height(46)),
        padding: dimensions.insets(left: 16, right: 12),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular(dimensions.scale(14)),
          border: Border.all(color: AppColors.inputOutline),
        ),
        child: Row(
          children: [
            Icon(
              Icons.calendar_today_outlined,
              size: dimensions.scale(18),
              color: AppColors.textMuted,
            ),
            SizedBox(width: dimensions.width(10)),
            Expanded(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: dimensions.font(14.5)),
              ),
            ),
            Icon(
              Icons.expand_more_rounded,
              size: dimensions.scale(20),
              color: AppColors.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}

/// Live total shown under the category-specific inputs. For Padhaar it is the
/// exact value that gets stored, paise included.
class _TotalPreview extends StatelessWidget {
  const _TotalPreview({required this.amount, this.showPaise = false});

  final double amount;

  /// Show the paise. Padhaar sets this so the preview is the exact value that
  /// gets stored; the other categories keep whole rupees.
  final bool showPaise;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Row(
      children: [
        Text(
          'Total',
          style: TextStyle(
            color: colors.textSecondary,
            fontSize: dimensions.font(13),
            fontWeight: FontWeight.w600,
          ),
        ),
        const Spacer(),
        Text(
          showPaise ? Fmt.moneyPaise(amount) : Fmt.money(amount),
          style: TextStyle(
            color: AppColors.primary,
            fontWeight: FontWeight.w800,
            fontSize: dimensions.font(17),
          ),
        ),
      ],
    );
  }
}

/// Bill photo attachment control: shows a preview with a remove button, or a
/// dashed "attach receipt" prompt that opens the camera/gallery sheet.
class _BillImagePicker extends StatelessWidget {
  const _BillImagePicker({
    required this.imagePath,
    required this.onPick,
    required this.onRemove,
  });

  final String imagePath;
  final VoidCallback onPick;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;

    if (imagePath.isEmpty) {
      return InkWell(
        key: const ValueKey('expense-form-receipt'),
        borderRadius: BorderRadius.circular(dimensions.scale(14)),
        onTap: onPick,
        child: CustomPaint(
          foregroundPainter: _DashedBorderPainter(
            color: AppColors.placeholder,
            radius: dimensions.scale(14),
          ),
          child: Container(
            width: double.infinity,
            padding: dimensions.insets(top: 22, bottom: 22),
            child: Column(
              children: [
                Icon(
                  Icons.photo_camera_outlined,
                  color: AppColors.primary,
                  size: Dimensions.iconSize24,
                ),
                SizedBox(height: dimensions.height(8)),
                Text(
                  'Attach receipt (optional)',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w700,
                    fontSize: dimensions.font(14),
                  ),
                ),
                Text(
                  'Camera or gallery',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: dimensions.font(12.5),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(dimensions.scale(14)),
      child: Stack(
        children: [
          BillImageView(
            path: imagePath,
            width: double.infinity,
            height: dimensions.height(180),
          ),
          Positioned(
            top: dimensions.height(6),
            right: dimensions.width(6),
            child: Row(
              children: [
                _circleButton(Icons.edit_outlined, onPick),
                SizedBox(width: dimensions.width(6)),
                _circleButton(Icons.close, onRemove),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _circleButton(IconData icon, VoidCallback onTap) {
    return Material(
      color: Colors.black.withValues(alpha: 0.55),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, color: Colors.white, size: 18),
        ),
      ),
    );
  }
}

/// Dashes a rounded rectangle around whatever it is painted on.
class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final dash = metric.extractPath(distance, distance + 6);
        canvas.drawPath(dash, paint);
        distance += 11;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorderPainter old) =>
      old.color != color || old.radius != radius;
}
