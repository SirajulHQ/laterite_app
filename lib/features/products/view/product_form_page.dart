import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_form_widgets.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../model/product.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_scope.dart';

/// Add or edit a product, styled to the Quarry Manager reference: name, unit,
/// rate, required category and whether Load Entry offers it.
class ProductFormPage extends StatefulWidget {
  const ProductFormPage({super.key, this.product});

  final Product? product;

  @override
  State<ProductFormPage> createState() => _ProductFormPageState();
}

class _ProductFormPageState extends State<ProductFormPage>
    with ReadOnlyFormGuard<ProductFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _rate;
  late MeasurementUnit _unit;
  ProductCategory? _category;
  late bool _active;
  bool _submitting = false;

  bool get _isEdit => widget.product != null;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _name = TextEditingController(text: p?.name ?? '');
    _rate = TextEditingController(
      text: p == null ? '' : _amountText(p.defaultRate),
    );
    _unit = p?.unit ?? MeasurementUnit.truckLoad;
    _category = p?.category;
    _active = p?.active ?? true;
  }

  @override
  void dispose() {
    _name.dispose();
    _rate.dispose();
    super.dispose();
  }

  /// 900 for a whole rate, 912.5 otherwise; never "900.0" and never rounded.
  static String _amountText(double value) =>
      value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  static String _rateText(String text) => text.trim();

  // ── Validation ──────────────────────────────────────────────────────────

  /// The database checks the name's length in code points (0003), so the
  /// check here counts runes.
  static const _maxNameLength = 120;

  static String? _validateName(String? value) {
    final name = value?.trim() ?? '';
    if (name.isEmpty) return 'Enter a name';
    if (name.runes.length > _maxNameLength) {
      return 'Use $_maxNameLength characters or fewer';
    }
    return null;
  }

  /// default_rate is numeric(12, 2) and never negative (0003).
  static String? _validateRate(String? value) {
    final text = _rateText(value ?? '');
    if (text.contains(',')) return 'Use a decimal point, not commas';
    if (text.isEmpty || double.tryParse(text) == null) return 'Enter a rate';
    if (!RegExp(r'^\d{1,10}(?:\.\d{1,2})?$').hasMatch(text)) {
      return text.contains('.') ? 'Up to 2 decimals' : 'Rate is too large';
    }
    return null;
  }

  // ── Actions ─────────────────────────────────────────────────────────────

  Future<void> _save() async {
    if (_submitting || !_formKey.currentState!.validate()) return;
    setState(() => _submitting = true);

    final repo = RepositoryScope.read(context);
    final product =
        (widget.product ??
                Product(
                  id: repo.newId(),
                  name: '',
                  unit: _unit,
                  defaultRate: 0,
                  createdAt: DateTime.now(),
                ))
            .copyWith(
              name: _name.text.trim(),
              unit: _unit,
              defaultRate: double.parse(_rateText(_rate.text)),
              active: _active,
              category: _category,
              clearCategory: _category == null,
            );
    try {
      await repo.saveProduct(product);
      if (!mounted) return;
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<void> _delete() async {
    final ok = await confirmDialog(
      context,
      title: 'Delete product?',
      message:
          'Delete "${widget.product!.name}"? Past loads keep their own '
          'recorded material name and rate, so this is safe even with sales '
          'history. Consider turning off "Active for dispatch" instead if you '
          'may sell it again. $recentlyDeletedNote',
    );
    if (!ok || !mounted || _submitting) return;
    setState(() => _submitting = true);
    try {
      await RepositoryScope.read(context).deleteProduct(widget.product!.id);
      if (!mounted) return;
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  // ── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;

    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        backgroundColor: colors.background,
        appBar: SlateAppBar(
          title: _isEdit ? 'Edit Product' : 'Add Product',
          toolbarHeight: dimensions.touchHeight(56),
          actions: [
            AppFormSaveAction(
              buttonKey: const ValueKey('product-form-save-action'),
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
              AppFormLabel('Product name'),
              TextFormField(
                key: const ValueKey('product-form-name'),
                controller: _name,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                validator: _validateName,
                style: _inputStyle(),
                decoration: appFormInputDecoration(
                  context,
                  hint: 'e.g. 1st Quality Laterite Stone',
                ),
              ),
              _gap(),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [AppFormLabel('Unit'), _unitField()],
                    ),
                  ),
                  SizedBox(width: dimensions.width(12)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppFormLabel('Rate (₹)'),
                        TextFormField(
                          key: const ValueKey('product-form-rate'),
                          controller: _rate,
                          enabled: !_submitting,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          textInputAction: TextInputAction.done,
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'[0-9.,]'),
                            ),
                          ],
                          validator: _validateRate,
                          style: _inputStyle(emphasis: true),
                          decoration: appFormInputDecoration(
                            context,
                            hint: '0',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              _gap(),
              AppFormLabel('Category'),
              _categoryField(),
              _gap(),
              _activeCard(),
              if (_isEdit) ...[
                SizedBox(height: dimensions.height(24)),
                SizedBox(
                  height: dimensions.touchHeight(48),
                  child: OutlinedButton.icon(
                    key: const ValueKey('product-form-delete'),
                    onPressed: _submitting ? null : _delete,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete product'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.warn,
                      side: const BorderSide(color: AppColors.warn),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          dimensions.scale(10),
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
          buttonKey: const ValueKey('product-form-submit'),
          submitting: _submitting,
          onPressed: _save,
          label: 'Save Product',
        ),
      ),
    );
  }

  // ── Pieces ──────────────────────────────────────────────────────────────

  Widget _gap() => SizedBox(height: context.dimensions.height(16));

  TextStyle _inputStyle({bool emphasis = false}) {
    final dimensions = context.dimensions;
    return TextStyle(
      color: context.colors.textPrimary,
      fontSize: dimensions.font(emphasis ? 16 : 14.5),
      fontWeight: emphasis ? FontWeight.w700 : FontWeight.w500,
    );
  }

  Icon _dropdownIcon() => Icon(
    Icons.keyboard_arrow_down_rounded,
    color: context.colors.textSecondary,
    size: context.dimensions.scale(22),
  );

  Widget _unitField() {
    return DropdownButtonFormField<MeasurementUnit>(
      key: const ValueKey('product-form-unit'),
      initialValue: _unit,
      isExpanded: true,
      icon: _dropdownIcon(),
      style: _inputStyle(),
      decoration: appFormInputDecoration(context),
      items: [
        for (final u in MeasurementUnit.values)
          DropdownMenuItem(
            value: u,
            child: Text(u.label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: _submitting
          ? null
          : (u) {
              if (u != null) setState(() => _unit = u);
            },
    );
  }

  Widget _categoryField() {
    return DropdownButtonFormField<ProductCategory>(
      key: const ValueKey('product-form-category'),
      initialValue: _category,
      isExpanded: true,
      icon: _dropdownIcon(),
      style: _inputStyle(),
      decoration: appFormInputDecoration(context, hint: 'Choose a category'),
      items: [
        for (final c in ProductCategory.values)
          DropdownMenuItem(value: c, child: Text(c.label)),
      ],
      onChanged: _submitting ? null : (c) => setState(() => _category = c),
      validator: (c) => c == null ? 'Select a category' : null,
    );
  }

  /// "Active for dispatch": an inactive product stays on this list but is not
  /// offered in Load Entry.
  Widget _activeCard() {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final radius = BorderRadius.circular(dimensions.scale(12));

    return Material(
      color: colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _submitting ? null : () => setState(() => _active = !_active),
        child: Padding(
          padding: dimensions.insets(left: 16, top: 14, right: 12, bottom: 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Active for dispatch',
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: dimensions.font(15.5),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: dimensions.height(3)),
                    Text(
                      'Show this product in Load Entry',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: dimensions.font(13.5),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(width: dimensions.width(8)),
              Switch(
                key: const ValueKey('product-form-active'),
                value: _active,
                onChanged: _submitting
                    ? null
                    : (v) => setState(() => _active = v),
                activeThumbColor: Colors.white,
                activeTrackColor: AppColors.accent,
                trackOutlineColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.selected)
                      ? AppColors.accent
                      : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
