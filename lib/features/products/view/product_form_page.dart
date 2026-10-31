import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../model/product.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';

/// Add or edit a product / quality with a configurable measurement unit.
class ProductFormPage extends StatefulWidget {
  const ProductFormPage({super.key, this.product});

  final Product? product;

  @override
  State<ProductFormPage> createState() => _ProductFormPageState();
}

// Pops immediately for a read-only session in both create and edit mode —
// unlike the other entities, there is no separate product detail page, and
// the ProductsPage list row already surfaces every field (name, unit, rate,
// active) this form would show, so nothing is lost by refusing to open it
// at all.
class _ProductFormPageState extends State<ProductFormPage>
    with ReadOnlyFormGuard<ProductFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _rate;
  late MeasurementUnit _unit;
  late bool _active;
  bool _submitting = false;

  bool get _isEdit => widget.product != null;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _name = TextEditingController(text: p?.name ?? '');
    _rate = TextEditingController(
      text: p != null ? p.defaultRate.toStringAsFixed(0) : '',
    );
    _unit = p?.unit ?? MeasurementUnit.truckLoad;
    _active = p?.active ?? true;
  }

  @override
  void dispose() {
    _name.dispose();
    _rate.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _submitting) return;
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
              defaultRate: double.tryParse(_rate.text.trim()) ?? 0,
              active: _active,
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
          'history. Consider marking it inactive instead if you may sell it '
          'again. $recentlyDeletedNote',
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

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isEdit ? 'Edit Product' : 'New Product'),
          actions: [
            if (_isEdit)
              IconButton(
                tooltip: 'Delete',
                icon: const Icon(Icons.delete_outline),
                onPressed: _submitting ? null : _delete,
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
                  labelText: 'Product / Quality name',
                  hintText: 'e.g. 1st Quality Laterite Stone',
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Enter a name' : null,
              ),
              SizedBox(height: (Dimensions.height10 * 1.6)),
              Text(
                'Measurement unit',
                style: TextStyle(
                  color: context.colors.textSecondary,
                  fontSize: (Dimensions.font16 * 0.8125),
                ),
              ),
              SizedBox(height: (Dimensions.height10 * 0.8)),
              Wrap(
                spacing: (Dimensions.width10 * 0.8),
                runSpacing: (Dimensions.height10 * 0.8),
                children: MeasurementUnit.values.map((u) {
                  final selected = u == _unit;
                  return ChoiceChip(
                    label: Text(u.label),
                    selected: selected,
                    onSelected: (_) => setState(() => _unit = u),
                  );
                }).toList(),
              ),
              SizedBox(height: (Dimensions.height10 * 1.6)),
              TextFormField(
                controller: _rate,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Default rate',
                  prefixText: '₹ ',
                  suffixText: 'per ${_unit.shortLabel}',
                ),
                validator: (v) {
                  final n = double.tryParse((v ?? '').trim());
                  if (n == null || n < 0) return 'Enter a valid rate';
                  return null;
                },
              ),
              SizedBox(height: (Dimensions.height10 * 0.8)),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Active'),
                subtitle: const Text('Available for new loads'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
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
                    : Text(_isEdit ? 'Save Changes' : 'Add Product'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
