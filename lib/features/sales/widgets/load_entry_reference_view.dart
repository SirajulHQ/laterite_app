import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../customers/model/customer.dart';
import '../../labour/model/labour.dart';
import '../../products/model/product.dart';
import '../../trucks/model/truck.dart';

/// Responsive 390×844 composition for creating or duplicating a load.
///
/// State, validation, calculations, and persistence remain owned by
/// LoadFormPage; this widget is presentation and input wiring only.
class LoadEntryReferenceView extends StatelessWidget {
  const LoadEntryReferenceView({
    super.key,
    required this.formKey,
    required this.quarryName,
    required this.loadedAt,
    required this.customers,
    required this.trucks,
    required this.products,
    required this.labour,
    required this.selectedLabourIds,
    required this.customer,
    required this.truck,
    required this.product,
    required this.driverName,
    required this.quantity,
    required this.rate,
    required this.paid,
    required this.notes,
    required this.unit,
    required this.status,
    required this.total,
    required this.rateValue,
    required this.submitting,
    required this.onCustomer,
    required this.onTruck,
    required this.onProduct,
    required this.onLabourChanged,
    required this.onAddCustomer,
    required this.onAddTruck,
    required this.onAddProduct,
    required this.onCash,
    required this.onCredit,
    required this.onPickDate,
    required this.onSetTotal,
    required this.onSave,
  });

  final GlobalKey<FormState> formKey;
  final String quarryName;
  final DateTime loadedAt;
  final List<Customer> customers;
  final List<Truck> trucks;
  final List<Product> products;
  final List<Labour> labour;
  final Set<String> selectedLabourIds;
  final Customer? customer;
  final Truck? truck;
  final Product? product;
  final TextEditingController driverName;
  final TextEditingController quantity;
  final TextEditingController rate;
  final TextEditingController paid;
  final TextEditingController notes;
  final MeasurementUnit unit;
  final PaymentStatus status;
  final double total;
  final double rateValue;
  final bool submitting;
  final ValueChanged<Customer> onCustomer;
  final ValueChanged<Truck> onTruck;
  final ValueChanged<Product> onProduct;
  final ValueChanged<List<Labour>> onLabourChanged;
  final Future<void> Function() onAddCustomer;
  final Future<void> Function() onAddTruck;
  final Future<void> Function() onAddProduct;
  final VoidCallback onCash;
  final VoidCallback onCredit;
  final VoidCallback onPickDate;
  final ValueChanged<String> onSetTotal;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;

    return PopScope(
      canPop: !submitting,
      child: Scaffold(
        backgroundColor: colors.background,
        appBar: SlateAppBar(
          title: 'New Load Entry',
          subtitle:
              '${quarryName.isEmpty ? 'Quarry' : quarryName} · ${Fmt.quarryDate(loadedAt)}',
          toolbarHeight: dimensions.height(58, minScale: 0.9),
          onTitleTap: submitting ? null : onPickDate,
          actions: [
            TextButton(
              onPressed: submitting ? null : onSave,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.accent,
                disabledForegroundColor: AppColors.accent.withValues(
                  alpha: 0.45,
                ),
                textStyle: TextStyle(
                  fontSize: dimensions.font(15),
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('Save'),
            ),
            SizedBox(width: dimensions.width(5)),
          ],
        ),
        body: Form(
          key: formKey,
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: dimensions.insets(
              left: 16,
              top: 16,
              right: 16,
              bottom: 28,
            ),
            children: [
              _ReferencePicker<Customer>(
                label: 'Customer',
                icon: Icons.search_rounded,
                value: customer,
                items: customers,
                display: (value) => value.name,
                onSelected: onCustomer,
                onAddNew: onAddCustomer,
                addLabel: 'Add customer',
              ),
              SizedBox(height: dimensions.height(16)),
              _ReferencePicker<Truck>(
                label: 'Truck number',
                icon: Icons.local_shipping_outlined,
                value: truck,
                items: trucks,
                display: (value) => [
                  value.number,
                  if (value.truckType.isNotEmpty) value.truckType,
                ].join(' · '),
                onSelected: onTruck,
                onAddNew: onAddTruck,
                addLabel: 'Add truck',
              ),
              SizedBox(height: dimensions.height(16)),
              _ReferencePicker<Product>(
                label: 'Product / Material',
                icon: Icons.category_outlined,
                value: product,
                items: products,
                display: (value) =>
                    '${value.name} (${Fmt.money(value.defaultRate)}/${_rateUnit(value.unit)})',
                onSelected: onProduct,
                onAddNew: onAddProduct,
                addLabel: 'Add product',
              ),
              SizedBox(height: dimensions.height(16)),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _ReferenceTextField(
                      label: 'Quantity (${_quantityUnit(unit)})',
                      controller: quantity,
                      enabled: !submitting,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      bold: true,
                      validator: (value) {
                        final number = double.tryParse((value ?? '').trim());
                        return number == null || number <= 0
                            ? 'Enter qty'
                            : null;
                      },
                    ),
                  ),
                  SizedBox(width: dimensions.width(12)),
                  Expanded(
                    child: _ReferenceTextField(
                      label: 'Rate (₹ / ${_rateUnit(unit)})',
                      controller: rate,
                      enabled: !submitting,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      prefixText: '₹ ',
                      filledMuted: true,
                      bold: true,
                      validator: (value) {
                        final number = double.tryParse((value ?? '').trim());
                        return number == null || number < 0
                            ? 'Enter rate'
                            : null;
                      },
                    ),
                  ),
                ],
              ),
              SizedBox(height: dimensions.height(16)),
              _ReferenceTextField(
                label: 'Driver name',
                controller: driverName,
                enabled: !submitting,
                textCapitalization: TextCapitalization.words,
              ),
              if (labour.isNotEmpty) ...[
                SizedBox(height: dimensions.height(16)),
                Text('Labour assigned', style: _labelStyle(context)),
                SizedBox(height: dimensions.height(7)),
                Wrap(
                  spacing: dimensions.width(8),
                  runSpacing: dimensions.height(8),
                  children: labour.map((worker) {
                    final selected = selectedLabourIds.contains(worker.id);
                    return FilterChip(
                      label: Text(worker.name),
                      selected: selected,
                      showCheckmark: true,
                      selectedColor: AppColors.primary,
                      checkmarkColor: Colors.white,
                      labelStyle: TextStyle(
                        color: selected ? Colors.white : colors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                      onSelected: submitting
                          ? null
                          : (value) {
                              final ids = Set<String>.of(selectedLabourIds);
                              value
                                  ? ids.add(worker.id)
                                  : ids.remove(worker.id);
                              onLabourChanged(
                                labour
                                    .where((item) => ids.contains(item.id))
                                    .toList(),
                              );
                            },
                    );
                  }).toList(),
                ),
              ],
              SizedBox(height: dimensions.height(16)),
              Text('Payment type', style: _labelStyle(context)),
              SizedBox(height: dimensions.height(7)),
              Row(
                children: [
                  Expanded(
                    child: _PaymentTypeButton(
                      label: 'Cash',
                      icon: Icons.payments_outlined,
                      selected: status != PaymentStatus.credit,
                      onTap: submitting ? null : onCash,
                    ),
                  ),
                  SizedBox(width: dimensions.width(9)),
                  Expanded(
                    child: _PaymentTypeButton(
                      label: 'Credit',
                      icon: Icons.schedule_rounded,
                      selected: status == PaymentStatus.credit,
                      onTap: submitting ? null : onCredit,
                    ),
                  ),
                ],
              ),
              if (status == PaymentStatus.partial) ...[
                SizedBox(height: dimensions.height(12)),
                _ReferenceTextField(
                  label: 'Amount paid now',
                  controller: paid,
                  enabled: !submitting,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  prefixText: '₹ ',
                ),
              ],
              SizedBox(height: dimensions.height(16)),
              _ReferenceTextField(
                label: 'Notes (optional)',
                controller: notes,
                enabled: !submitting,
                maxLines: 2,
              ),
              SizedBox(height: dimensions.height(16)),
              InkWell(
                borderRadius: BorderRadius.circular(dimensions.scale(10)),
                onTap: submitting ? null : () => _showTotalDialog(context),
                child: Container(
                  padding: dimensions.insets(
                    left: 16,
                    top: 13,
                    right: 16,
                    bottom: 13,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primary,
                    borderRadius: BorderRadius.circular(dimensions.scale(10)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Challan Total',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.65),
                                fontSize: dimensions.font(12),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            SizedBox(height: dimensions.height(5)),
                            Text(
                              '${Fmt.qty(double.tryParse(quantity.text.trim()) ?? 0)} ${_quantityUnit(unit)} × ${Fmt.money(rateValue)}',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.88),
                                fontSize: dimensions.font(14),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(width: dimensions.width(12)),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            Fmt.money(total),
                            style: TextStyle(
                              color: AppColors.accent,
                              fontSize: dimensions.font(28),
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.4,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: Container(
          color: colors.background,
          padding: dimensions.insets(left: 16, top: 12, right: 16, bottom: 12),
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: dimensions.touchHeight(52),
              child: ElevatedButton.icon(
                onPressed: submitting ? null : onSave,
                icon: submitting
                    ? SizedBox(
                        width: dimensions.scale(19),
                        height: dimensions.scale(19),
                        child: CircularProgressIndicator(
                          strokeWidth: dimensions.scale(2.2),
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            AppColors.onAccent,
                          ),
                        ),
                      )
                    : Icon(
                        Icons.receipt_long_outlined,
                        size: dimensions.scale(19),
                      ),
                label: Text(submitting ? 'Saving…' : 'Save & Generate Challan'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showTotalDialog(BuildContext context) async {
    final controller = TextEditingController(text: total.toStringAsFixed(0));
    try {
      final value = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Set challan total'),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(prefixText: '₹ '),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, controller.text),
              child: const Text('Apply'),
            ),
          ],
        ),
      );
      if (value != null) onSetTotal(value);
    } finally {
      controller.dispose();
    }
  }
}

class _ReferenceTextField extends StatelessWidget {
  const _ReferenceTextField({
    required this.label,
    required this.controller,
    required this.enabled,
    this.keyboardType,
    this.textCapitalization = TextCapitalization.none,
    this.prefixText,
    this.validator,
    this.maxLines = 1,
    this.filledMuted = false,
    this.bold = false,
  });

  final String label;
  final TextEditingController controller;
  final bool enabled;
  final TextInputType? keyboardType;
  final TextCapitalization textCapitalization;
  final String? prefixText;
  final String? Function(String?)? validator;
  final int maxLines;
  final bool filledMuted;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: _labelStyle(context)),
        SizedBox(height: dimensions.height(6)),
        TextFormField(
          controller: controller,
          enabled: enabled,
          keyboardType: keyboardType,
          textCapitalization: textCapitalization,
          validator: validator,
          maxLines: maxLines,
          style: TextStyle(
            fontSize: dimensions.font(16),
            fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          ),
          decoration: _decoration(
            context,
            prefixText: prefixText,
            filledMuted: filledMuted,
          ),
        ),
      ],
    );
  }
}

class _ReferencePicker<T> extends StatelessWidget {
  const _ReferencePicker({
    required this.label,
    required this.icon,
    required this.value,
    required this.items,
    required this.display,
    required this.onSelected,
    required this.onAddNew,
    required this.addLabel,
  });

  final String label;
  final IconData icon;
  final T? value;
  final List<T> items;
  final String Function(T) display;
  final ValueChanged<T> onSelected;
  final Future<void> Function() onAddNew;
  final String addLabel;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return InkWell(
      borderRadius: BorderRadius.circular(dimensions.scale(12)),
      onTap: () => _open(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: _labelStyle(context)),
          SizedBox(height: dimensions.height(6)),
          InputDecorator(
            decoration: _decoration(
              context,
              prefixIcon: Icon(icon, size: dimensions.scale(21)),
              suffixIcon: Icon(
                Icons.keyboard_arrow_down_rounded,
                size: dimensions.scale(22),
              ),
            ),
            child: Text(
              value == null ? 'Select' : display(value as T),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: value == null ? colors.textTertiary : colors.textPrimary,
                fontSize: dimensions.font(16),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _open(BuildContext context) async {
    final dimensions = context.dimensions;
    final colors = context.colors;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (_, scrollController) => Column(
          children: [
            SizedBox(height: dimensions.height(10)),
            Container(
              width: dimensions.width(36),
              height: dimensions.height(4),
              decoration: BoxDecoration(
                color: colors.border,
                borderRadius: BorderRadius.circular(AppRadii.full),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.add, color: AppColors.primary),
              title: Text(
                addLabel,
                style: const TextStyle(
                  color: AppColors.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onTap: () async {
                Navigator.pop(sheetContext);
                await onAddNew();
              },
            ),
            Divider(height: 1, color: colors.border),
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: Text(
                        'Nothing yet — add one above.',
                        style: TextStyle(color: colors.textSecondary),
                      ),
                    )
                  : ListView.builder(
                      controller: scrollController,
                      itemCount: items.length,
                      itemBuilder: (_, index) {
                        final item = items[index];
                        return ListTile(
                          title: Text(display(item)),
                          onTap: () {
                            onSelected(item);
                            Navigator.pop(sheetContext);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaymentTypeButton extends StatelessWidget {
  const _PaymentTypeButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Material(
      color: selected ? AppColors.primary : colors.card,
      borderRadius: BorderRadius.circular(dimensions.scale(11)),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(dimensions.scale(11)),
        child: Container(
          height: dimensions.touchHeight(49),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(dimensions.scale(11)),
            border: selected ? null : Border.all(color: colors.border),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: dimensions.scale(17),
                color: selected ? Colors.white : colors.textPrimary,
              ),
              SizedBox(width: dimensions.width(7)),
              Text(
                label,
                style: TextStyle(
                  color: selected ? Colors.white : colors.textPrimary,
                  fontSize: dimensions.font(14),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

InputDecoration _decoration(
  BuildContext context, {
  String? prefixText,
  Widget? prefixIcon,
  Widget? suffixIcon,
  bool filledMuted = false,
}) {
  final dimensions = context.dimensions;
  final colors = context.colors;
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(dimensions.scale(12)),
        borderSide: BorderSide(color: color, width: width),
      );
  return InputDecoration(
    prefixText: prefixText,
    prefixIcon: prefixIcon,
    suffixIcon: suffixIcon,
    filled: true,
    fillColor: filledMuted ? colors.surfaceLight : colors.card,
    contentPadding: EdgeInsets.symmetric(
      horizontal: dimensions.width(16),
      vertical: dimensions.height(14),
    ),
    border: border(colors.textTertiary),
    enabledBorder: border(colors.textTertiary),
    focusedBorder: border(AppColors.primary, 1.5),
    errorBorder: border(AppColors.error),
    focusedErrorBorder: border(AppColors.error, 1.5),
  );
}

TextStyle _labelStyle(BuildContext context) {
  final dimensions = context.dimensions;
  return TextStyle(
    color: context.colors.textPrimary,
    fontSize: dimensions.font(13),
    fontWeight: FontWeight.w700,
  );
}

String _quantityUnit(MeasurementUnit unit) => switch (unit) {
  MeasurementUnit.tonnes => 'tons',
  MeasurementUnit.truckLoad => 'loads',
  _ => unit.shortLabel,
};

String _rateUnit(MeasurementUnit unit) => switch (unit) {
  MeasurementUnit.tonnes => 'ton',
  MeasurementUnit.truckLoad => 'load',
  _ => unit.shortLabel,
};
