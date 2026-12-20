import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/decimal_math.dart';
import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/image_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/model/permissions.dart';
import '../../labour/model/labour.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/expense.dart';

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
    final picked = await showDatePicker(
      context: context,
      initialDate: _spentAt,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (picked != null) {
      setState(
        () => _spentAt = DateTime(
          picked.year,
          picked.month,
          picked.day,
          _spentAt.hour,
          _spentAt.minute,
        ),
      );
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
                  id: repo.newId(),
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
    final ok = await confirmDialog(
      context,
      title: 'Delete expense?',
      message: 'Delete this expense entry? $recentlyDeletedNote',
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

  /// Salary-category inputs: pick a labour (salary auto-fills) and enter any
  /// overtime hours, which are costed at the labour's saved OT rate.
  Widget _buildSalaryFields(
    BuildContext context,
    List<TextInputFormatter> onlyDigits,
  ) {
    final colors = context.colors;
    final labourList = RepositoryScope.of(context).labour;
    final labour = _selectedLabour;

    if (labourList.isEmpty) {
      return Container(
        width: double.infinity,
        padding: EdgeInsets.all((Dimensions.width10 * 1.4)),
        decoration: BoxDecoration(
          color: colors.surfaceLight,
          borderRadius: BorderRadius.circular(10),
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
        DropdownButtonFormField<String>(
          initialValue: _labourId.isEmpty ? null : _labourId,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Labour *',
            prefixIcon: Icon(Icons.person_outline),
          ),
          items: [
            for (final l in labourList)
              DropdownMenuItem(value: l.id, child: Text(l.name)),
          ],
          validator: (v) => (v == null || v.isEmpty) ? 'Select a labour' : null,
          onChanged: (v) => setState(() => _labourId = v ?? ''),
        ),
        SizedBox(height: (Dimensions.height10 * 1.4)),

        // Auto-filled, read-only salary for the selected labour.
        InputDecorator(
          decoration: const InputDecoration(
            labelText: 'Salary',
            prefixText: '₹ ',
          ),
          child: Text(
            labour != null ? labour.salary.toStringAsFixed(0) : '—',
            style: TextStyle(
              color: labour != null ? colors.textPrimary : colors.textTertiary,
            ),
          ),
        ),
        SizedBox(height: (Dimensions.height10 * 1.4)),

        TextFormField(
          controller: _otHours,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: onlyDigits,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'OT hours (optional)',
            suffixText: 'hr',
            helperText: labour != null && labour.otRate > 0
                ? 'OT rate ₹${labour.otRate.toStringAsFixed(0)}/hr'
                : null,
          ),
        ),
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
      padding: EdgeInsets.only(bottom: (Dimensions.height10 * 1.4)),
      child: DropdownButtonFormField<String>(
        key: const ValueKey('expense-form-truck'),
        initialValue: linked,
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: 'Truck (optional)',
          prefixIcon: Icon(Icons.local_shipping_outlined),
        ),
        items: [
          const DropdownMenuItem(value: '', child: Text('No truck')),
          if (!known)
            DropdownMenuItem(value: linked, child: const Text('Removed truck')),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final onlyDigits = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))];

    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isEdit ? 'Edit Expense' : 'New Expense'),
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
              Text(
                'Category',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                  fontSize: (Dimensions.font16 * 0.9),
                ),
              ),
              SizedBox(height: (Dimensions.height10 * 0.8)),
              Wrap(
                spacing: (Dimensions.width10 * 0.8),
                runSpacing: (Dimensions.height10 * 0.6),
                children: ExpenseCategory.values.map((c) {
                  final selected = c == _category;
                  return ChoiceChip(
                    label: Text(c.label),
                    selected: selected,
                    onSelected: (_) => setState(() => _category = c),
                  );
                }).toList(),
              ),
              SizedBox(height: (Dimensions.height10 * 1.6)),

              if (!_isSalary && !_isPadhaar) ...[
                TextFormField(
                  controller: _title,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Description (optional)',
                    hintText: 'e.g. Diesel 40L / Hydraulic hose',
                  ),
                ),
                SizedBox(height: (Dimensions.height10 * 1.4)),
              ],

              if (_isSalary) ...[
                _buildSalaryFields(context, onlyDigits),
                SizedBox(height: (Dimensions.height10 * 1.2)),
                _TotalPreview(amount: _computedAmount),
              ] else if (_isHourly) ...[
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _hours,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: onlyDigits,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Hours *',
                          suffixText: 'hr',
                        ),
                        validator: (v) {
                          final n = double.tryParse((v ?? '').trim());
                          if (n == null || n <= 0) return 'Enter hours';
                          return null;
                        },
                      ),
                    ),
                    SizedBox(width: (Dimensions.width10 * 1.2)),
                    Expanded(
                      child: TextFormField(
                        controller: _rate,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: onlyDigits,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Rate / hr *',
                          prefixText: '₹ ',
                        ),
                        validator: (v) {
                          final n = double.tryParse((v ?? '').trim());
                          if (n == null || n <= 0) return 'Enter rate';
                          return null;
                        },
                      ),
                    ),
                  ],
                ),
                SizedBox(height: (Dimensions.height10 * 1.2)),
                _TotalPreview(amount: _computedAmount),
              ] else if (_isPadhaar) ...[
                // Padhaar (goods taken on credit): quantity × rate → total.
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _padhaarQty,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: onlyDigits,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Quantity *',
                          hintText: 'e.g. 5',
                        ),
                        validator: (v) {
                          final n = double.tryParse((v ?? '').trim());
                          if (n == null || n <= 0) return 'Enter quantity';
                          return null;
                        },
                      ),
                    ),
                    SizedBox(width: (Dimensions.width10 * 1.2)),
                    Expanded(
                      child: TextFormField(
                        controller: _padhaarRate,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: onlyDigits,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Rate / unit *',
                          prefixText: '₹ ',
                        ),
                        validator: (v) {
                          final n = double.tryParse((v ?? '').trim());
                          if (n == null || n <= 0) return 'Enter rate';
                          return null;
                        },
                      ),
                    ),
                  ],
                ),
                SizedBox(height: (Dimensions.height10 * 1.2)),
                _TotalPreview(amount: _computedAmount, showPaise: true),
              ] else ...[
                TextFormField(
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: onlyDigits,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Amount *',
                    prefixText: '₹ ',
                  ),
                  validator: (v) {
                    final n = double.tryParse((v ?? '').trim());
                    if (n == null || n <= 0) return 'Enter an amount';
                    return null;
                  },
                ),
              ],
              SizedBox(height: (Dimensions.height10 * 1.4)),

              if (!_isSalary) _buildTruckField(context),

              // Date
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: _pickDate,
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Date',
                    prefixIcon: Icon(Icons.calendar_today_outlined),
                  ),
                  child: Text(Fmt.date(_spentAt)),
                ),
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),

              TextFormField(
                controller: _notes,
                maxLines: 2,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Notes (optional)',
                ),
              ),
              SizedBox(height: (Dimensions.height10 * 1.6)),

              _BillImagePicker(
                imagePath: _billImagePath,
                onPick: _pickImage,
                onRemove: () => setState(() => _billImagePath = ''),
              ),
              SizedBox(height: (Dimensions.height10 * 2.4)),

              ElevatedButton(
                onPressed: _submitting ? null : _save,
                child: _submitting
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            Colors.white,
                          ),
                        ),
                      )
                    : Text(_isEdit ? 'Save Changes' : 'Add Expense'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Live total shown under the hours/rate fields for hourly categories.
class _TotalPreview extends StatelessWidget {
  const _TotalPreview({required this.amount, this.showPaise = false});

  final double amount;

  /// Show the paise. Padhaar sets this so the preview is the exact value that
  /// gets stored; the other categories keep whole rupees.
  final bool showPaise;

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
          Icon(Icons.calculate_outlined, color: AppColors.primary),
          SizedBox(width: (Dimensions.width10 * 1.0)),
          Text(
            'Total',
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: (Dimensions.font16 * 0.85),
            ),
          ),
          const Spacer(),
          Text(
            showPaise ? Fmt.moneyPaise(amount) : Fmt.money(amount),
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

/// Bill photo attachment control: shows a preview with a remove button, or an
/// "add bill photo" prompt that opens the camera/gallery sheet.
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
    final colors = context.colors;

    if (imagePath.isEmpty) {
      return InkWell(
        borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
        onTap: onPick,
        child: Container(
          width: double.infinity,
          padding: EdgeInsets.symmetric(vertical: (Dimensions.height10 * 2.2)),
          decoration: BoxDecoration(
            color: colors.surfaceLight,
            borderRadius: BorderRadius.circular(
              (Dimensions.radius15 * 0.933333),
            ),
            border: Border.all(color: colors.border, style: BorderStyle.solid),
          ),
          child: Column(
            children: [
              Icon(
                Icons.add_a_photo_outlined,
                color: AppColors.primary,
                size: (Dimensions.iconSize24),
              ),
              SizedBox(height: (Dimensions.height10 * 0.6)),
              Text(
                'Add bill photo',
                style: TextStyle(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                'Camera or gallery',
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: (Dimensions.font16 * 0.75),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
      child: Stack(
        children: [
          ImageHelper.buildImage(
            imagePath,
            width: double.infinity,
            height: (Dimensions.height45 * 4),
            fit: BoxFit.cover,
          ),
          Positioned(
            top: (Dimensions.height10 * 0.6),
            right: (Dimensions.width10 * 0.6),
            child: Row(
              children: [
                _circleButton(Icons.edit_outlined, onPick),
                SizedBox(width: (Dimensions.width10 * 0.6)),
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
