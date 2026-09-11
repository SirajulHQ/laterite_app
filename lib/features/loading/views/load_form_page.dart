import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../customers/models/customer.dart';
import '../../../core/enums/enums.dart';
import '../../products/models/product.dart';
import '../../trucks/models/truck.dart';
import '../controllers/quarry_repository.dart';
import '../controllers/repository_provider.dart';
import '../../customers/views/customer_form_page.dart';
import '../../products/views/product_form_page.dart';
import '../../trucks/views/truck_form_page.dart';
import '../../challan/views/challan_page.dart';

/// The core, fast Truck Loading transaction. Everything else (sales, balances,
/// reports, challans) is derived from what is saved here.
class LoadFormPage extends StatefulWidget {
  const LoadFormPage({super.key, this.initialCustomerId});

  final String? initialCustomerId;

  @override
  State<LoadFormPage> createState() => _LoadFormPageState();
}

class _LoadFormPageState extends State<LoadFormPage> {
  final _formKey = GlobalKey<FormState>();

  String? _customerId;
  String? _truckId;
  String? _productId;

  final _driverName = TextEditingController();
  final _driverPhone = TextEditingController();
  final _quantity = TextEditingController();
  final _rate = TextEditingController();
  final _total = TextEditingController();
  final _paid = TextEditingController();
  final _notes = TextEditingController();

  String _unit = MeasurementUnit.truckLoad.name;
  PaymentStatus _status = PaymentStatus.paid;
  PaymentMethod _method = PaymentMethod.cash;
  DateTime _loadedAt = DateTime.now();

  /// When true the user typed a manual total (load price) instead of qty×rate.
  bool _manualTotal = false;

  @override
  void initState() {
    super.initState();
    _customerId = widget.initialCustomerId;
    _quantity.addListener(_recalcTotal);
    _rate.addListener(_recalcTotal);
  }

  @override
  void dispose() {
    _driverName.dispose();
    _driverPhone.dispose();
    _quantity.dispose();
    _rate.dispose();
    _total.dispose();
    _paid.dispose();
    _notes.dispose();
    super.dispose();
  }

  double get _totalValue => double.tryParse(_total.text.trim()) ?? 0;

  void _recalcTotal() {
    if (_manualTotal) return;
    final qty = double.tryParse(_quantity.text.trim()) ?? 0;
    final rate = double.tryParse(_rate.text.trim()) ?? 0;
    final total = qty * rate;
    _total.text = total == 0 ? '' : total.toStringAsFixed(0);
    if (_status == PaymentStatus.paid) {
      _paid.text = _total.text;
    }
    setState(() {});
  }

  void _onProductChanged(String? id, QuarryRepository repo) {
    setState(() {
      _productId = id;
      final p = repo.productById(id ?? '');
      if (p != null) {
        _unit = p.unit.name;
        if (_rate.text.trim().isEmpty) {
          _rate.text = p.defaultRate.toStringAsFixed(0);
        }
      }
    });
    _recalcTotal();
  }

  void _onStatusChanged(PaymentStatus status) {
    setState(() {
      _status = status;
      switch (status) {
        case PaymentStatus.paid:
          _paid.text = _total.text;
          if (_method == PaymentMethod.credit) _method = PaymentMethod.cash;
        case PaymentStatus.credit:
          _paid.text = '0';
          _method = PaymentMethod.credit;
        case PaymentStatus.partial:
          if (_method == PaymentMethod.credit) _method = PaymentMethod.cash;
      }
    });
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _loadedAt,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null) {
      setState(() {
        _loadedAt = DateTime(
          picked.year,
          picked.month,
          picked.day,
          _loadedAt.hour,
          _loadedAt.minute,
        );
      });
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_customerId == null || _truckId == null || _productId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select customer, truck and product')),
      );
      return;
    }

    final repo = RepositoryScope.read(context);
    final total = _totalValue;
    double paid;
    switch (_status) {
      case PaymentStatus.paid:
        paid = total;
      case PaymentStatus.credit:
        paid = 0;
      case PaymentStatus.partial:
        paid = double.tryParse(_paid.text.trim()) ?? 0;
    }

    final load = await repo.createLoad(
      customerId: _customerId!,
      truckId: _truckId!,
      productId: _productId!,
      driverName: _driverName.text.trim(),
      driverPhone: _driverPhone.text.trim(),
      quantity: double.tryParse(_quantity.text.trim()) ?? 0,
      unit: _unit,
      rate: double.tryParse(_rate.text.trim()) ?? 0,
      totalAmount: total,
      paymentStatus: _status,
      paymentMethod: _method,
      paidAmount: paid,
      notes: _notes.text.trim(),
      loadedAt: _loadedAt,
    );

    if (!mounted) return;
    Navigator.pop(context);
    // Offer the delivery challan immediately after saving.
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ChallanPage(loadId: load.id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final colors = context.colors;
    final unitShort = MeasurementUnit.fromName(_unit).shortLabel;

    return Scaffold(
      appBar: AppBar(title: const Text('New Load')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            Dimensions.width15,
            Dimensions.height15,
            (Dimensions.width10 * 1.6),
            (Dimensions.height10 * 3.2),
          ),
          children: [
            // ── Customer ────────────────────────────────────────────────
            _PickerField<Customer>(
              label: 'Customer *',
              icon: Icons.person_outline,
              value: repo.customerById(_customerId ?? ''),
              display: (c) => c.name,
              items: repo.customers,
              onSelected: (c) => setState(() => _customerId = c.id),
              onAddNew: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const CustomerFormPage()),
                );
              },
              addLabel: 'Add customer',
            ),
            SizedBox(height: (Dimensions.height10 * 1.2)),
            // ── Truck ───────────────────────────────────────────────────
            _PickerField<Truck>(
              label: 'Truck *',
              icon: Icons.local_shipping_outlined,
              value: repo.truckById(_truckId ?? ''),
              display: (t) => t.number,
              items: repo.trucks,
              onSelected: (t) {
                setState(() {
                  _truckId = t.id;
                  if (_driverName.text.trim().isEmpty) {
                    _driverName.text = t.driverName;
                    _driverPhone.text = t.driverPhone;
                  }
                });
              },
              onAddNew: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const TruckFormPage()),
                );
              },
              addLabel: 'Add truck',
            ),
            SizedBox(height: (Dimensions.height10 * 1.2)),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _driverName,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Driver'),
                  ),
                ),
                SizedBox(width: (Dimensions.width10 * 1.2)),
                Expanded(
                  child: TextFormField(
                    controller: _driverPhone,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'Phone'),
                  ),
                ),
              ],
            ),
            SizedBox(height: (Dimensions.height10 * 1.2)),
            // ── Product / material ──────────────────────────────────────
            _PickerField<Product>(
              label: 'Material / quality *',
              icon: Icons.category_outlined,
              value: repo.productById(_productId ?? ''),
              display: (p) =>
                  '${p.name}  ·  ${Fmt.money(p.defaultRate)}/${p.unit.shortLabel}',
              items: repo.activeProducts,
              onSelected: (p) => _onProductChanged(p.id, repo),
              onAddNew: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ProductFormPage()),
                );
              },
              addLabel: 'Add product',
            ),
            SizedBox(height: (Dimensions.height10 * 1.2)),
            // ── Quantity + rate ─────────────────────────────────────────
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _quantity,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Quantity *',
                      suffixText: unitShort,
                    ),
                    validator: (v) {
                      final n = double.tryParse((v ?? '').trim());
                      if (n == null || n <= 0) return 'Enter qty';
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
                    decoration: const InputDecoration(
                      labelText: 'Rate *',
                      prefixText: '₹ ',
                    ),
                    validator: (v) {
                      final n = double.tryParse((v ?? '').trim());
                      if (n == null || n < 0) return 'Enter rate';
                      return null;
                    },
                  ),
                ),
              ],
            ),
            SizedBox(height: (Dimensions.height10 * 1.2)),
            // ── Total ───────────────────────────────────────────────────
            TextFormField(
              controller: _total,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Total amount',
                prefixText: '₹ ',
                helperText: _manualTotal
                    ? 'Manual load price'
                    : 'Auto: quantity × rate — edit to set a load price',
                suffixIcon: _manualTotal
                    ? IconButton(
                        tooltip: 'Back to auto',
                        icon: const Icon(Icons.calculate_outlined),
                        onPressed: () {
                          setState(() => _manualTotal = false);
                          _recalcTotal();
                        },
                      )
                    : null,
              ),
              onChanged: (_) {
                _manualTotal = true;
                if (_status == PaymentStatus.paid) _paid.text = _total.text;
                setState(() {});
              },
            ),
            SizedBox(height: (Dimensions.height10 * 1.6)),
            // ── Payment status ──────────────────────────────────────────
            Text(
              'Payment',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 0.8)),
            Wrap(
              spacing: (Dimensions.width10 * 0.8),
              children: PaymentStatus.values.map((s) {
                return ChoiceChip(
                  label: Text(s.label),
                  selected: _status == s,
                  onSelected: (_) => _onStatusChanged(s),
                );
              }).toList(),
            ),
            if (_status == PaymentStatus.partial) ...[
              SizedBox(height: (Dimensions.height10 * 1.2)),
              TextFormField(
                controller: _paid,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Amount paid now',
                  prefixText: '₹ ',
                ),
              ),
            ],
            if (_status != PaymentStatus.credit) ...[
              SizedBox(height: (Dimensions.height10 * 1.2)),
              Text(
                'Method',
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: (Dimensions.font16 * 0.8125),
                ),
              ),
              SizedBox(height: (Dimensions.height10 * 0.8)),
              Wrap(
                spacing: (Dimensions.width10 * 0.8),
                children: PaymentMethod.values
                    .where((m) => m != PaymentMethod.credit)
                    .map((m) {
                      return ChoiceChip(
                        label: Text(m.label),
                        selected: _method == m,
                        onSelected: (_) => setState(() => _method = m),
                      );
                    })
                    .toList(),
              ),
            ],
            SizedBox(height: (Dimensions.height10 * 1.6)),
            // ── Date + notes ────────────────────────────────────────────
            InkWell(
              borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.666667)),
              onTap: _pickDate,
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Load date',
                  prefixIcon: Icon(Icons.event),
                ),
                child: Text(Fmt.date(_loadedAt)),
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 1.2)),
            TextFormField(
              controller: _notes,
              decoration: const InputDecoration(labelText: 'Notes (optional)'),
              maxLines: 2,
            ),
            SizedBox(height: Dimensions.height20),
            // ── Summary + save ──────────────────────────────────────────
            SectionCard(
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Total',
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: (Dimensions.font16 * 0.8125),
                          ),
                        ),
                        Text(
                          Fmt.money(_totalValue),
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: (Dimensions.font16 * 1.375),
                            color: colors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PaymentStatusChip(status: _status),
                ],
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 1.6)),
            ElevatedButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.check),
              label: const Text('Record Load'),
              style: ElevatedButton.styleFrom(
                padding: EdgeInsets.symmetric(vertical: (Dimensions.height10 * 1.6)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A tappable field that opens a bottom sheet to pick an existing record or
/// jump to a quick-add form. Keeps the loading flow fast (product plan §3).
class _PickerField<T> extends StatelessWidget {
  const _PickerField({
    required this.label,
    required this.icon,
    required this.value,
    required this.display,
    required this.items,
    required this.onSelected,
    required this.onAddNew,
    required this.addLabel,
  });

  final String label;
  final IconData icon;
  final T? value;
  final String Function(T) display;
  final List<T> items;
  final ValueChanged<T> onSelected;
  final Future<void> Function() onAddNew;
  final String addLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.666667)),
      onTap: () => _openSheet(context),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: Icon(icon),
          suffixIcon: const Icon(Icons.arrow_drop_down),
        ),
        child: Text(
          value != null ? display(value as T) : 'Select',
          style: TextStyle(
            color: value != null ? colors.textPrimary : colors.textTertiary,
          ),
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }

  Future<void> _openSheet(BuildContext context) async {
    final colors = context.colors;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          maxChildSize: 0.9,
          builder: (_, scrollController) {
            return Column(
              children: [
                SizedBox(height: Dimensions.height10),
                Container(
                  width: (Dimensions.width10 * 4),
                  height: (Dimensions.height10 * 0.4),
                  decoration: BoxDecoration(
                    color: colors.border,
                    borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.133333)),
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
                    Navigator.pop(sheetCtx);
                    await onAddNew();
                  },
                ),
                Divider(height: (Dimensions.height10 * 0.1)),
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
                          itemBuilder: (_, i) {
                            final item = items[i];
                            return ListTile(
                              title: Text(display(item)),
                              onTap: () {
                                onSelected(item);
                                Navigator.pop(sheetCtx);
                              },
                            );
                          },
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
