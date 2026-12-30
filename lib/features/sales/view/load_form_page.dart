import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/quarry_time.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/date_pick_sheets.dart';
import '../../customers/model/customer.dart';
import '../../../core/enums/enums.dart';
import '../../products/model/product.dart';
import '../../trucks/model/truck.dart';
import '../../loading/model/load_entry.dart';
import '../../loading/controller/quarry_repository.dart';
import '../../loading/controller/repository_scope.dart';
import '../../customers/view/customer_form_page.dart';
import '../../products/view/product_form_page.dart';
import '../../trucks/view/truck_form_page.dart';
import '../../auth/controller/auth_scope.dart';
import '../../auth/model/permissions.dart';
import '../../challan/view/challan_page.dart';
import '../widgets/load_entry_reference_view.dart';

/// Shown on the edit form under the locked product, rate and payment rows.
const String kLoadEditLockedHint =
    'To change payments, use Record payment. To fix the product or rate, '
    'delete this load and enter it again.';

/// The core, fast Truck Loading transaction. Everything else (sales, balances,
/// reports, challans) is derived from what is saved here.
class LoadFormPage extends StatefulWidget {
  const LoadFormPage({super.key, this.initialCustomerId})
    : editing = null,
      prefill = null;

  /// Opens the form to edit an existing load. The challan number, id, product,
  /// unit, rate, assigned crew and payment state are preserved (shown
  /// read-only); customer, truck, driver, quantity, total, date and notes can
  /// be changed.
  const LoadFormPage.edit(this.editing, {super.key})
    : initialCustomerId = null,
      prefill = null;

  /// Opens the form to create a new load prefilled from [prefill].
  const LoadFormPage.duplicate(this.prefill, {super.key})
    : initialCustomerId = null,
      editing = null;

  final String? initialCustomerId;

  /// The load being edited, or `null` when creating a new one.
  final LoadEntry? editing;

  /// An existing load whose values are used to prefill a new load.
  final LoadEntry? prefill;

  @override
  State<LoadFormPage> createState() => _LoadFormPageState();
}

class _LoadFormPageState extends State<LoadFormPage>
    with ReadOnlyFormGuard<LoadFormPage> {
  final _formKey = GlobalKey<FormState>();

  String? _customerId;
  String? _truckId;
  String? _productId;
  List<LoadLabourAssignment> _labourAssignments = const [];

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
  bool _submitting = false;

  bool get _isEdit => widget.editing != null;

  @override
  void initState() {
    super.initState();
    // Both editing and duplicating start from an existing load's values.
    final load = widget.editing ?? widget.prefill;
    if (load != null) {
      _customerId = load.customerId;
      _truckId = load.truckId;
      _productId = load.productId;
      _labourAssignments = List<LoadLabourAssignment>.of(
        load.labourAssignments,
      );
      _driverName.text = load.driverName;
      _driverPhone.text = load.driverPhone;
      // Plain, unformatted values so they parse back cleanly on save.
      _quantity.text = _plainNumber(load.quantity);
      _rate.text = load.rate.toStringAsFixed(0);
      _total.text = load.totalAmount.toStringAsFixed(0);
      _paid.text = load.paidAmount.toStringAsFixed(0);
      _notes.text = load.notes;
      _unit = load.unit;
      _status = load.paymentStatus;
      _method = load.paymentMethod;
      // A duplicate is a new trip, so default its date to now.
      _loadedAt = _isEdit ? load.loadedAt : DateTime.now();
      _manualTotal = (load.quantity * load.rate) != load.totalAmount;
    } else {
      _customerId = widget.initialCustomerId;
    }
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

  /// The rate the total is worked out from. On edit it is the load's own
  /// frozen rate, exactly as stored (the rate text field only exists on
  /// create, and would have dropped the paise).
  double get _rateValue => _isEdit
      ? widget.editing!.rate
      : (double.tryParse(_rate.text.trim()) ?? 0);

  /// Formats a number for a text field without grouping separators so it stays
  /// parseable (e.g. 1200.5 not "1,200.5").
  String _plainNumber(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  void _recalcTotal() {
    if (_manualTotal) return;
    final qty = double.tryParse(_quantity.text.trim()) ?? 0;
    final total = qty * _rateValue;
    _total.text = total == 0 ? '' : total.toStringAsFixed(0);
    // The paid amount follows the total only while creating. An edit never
    // sends payment columns.
    if (!_isEdit && _status == PaymentStatus.paid) {
      _paid.text = _total.text;
    }
    setState(() {});
  }

  void _onProductChanged(String? id, QuarryRepository repo) {
    // A saved load keeps its product, unit and rate. The edit form has no
    // product picker; this guard keeps it that way if one is ever wired in.
    if (_isEdit) return;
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

  /// Whole rupees when there are no paise, otherwise with paise.
  String _money(double v) =>
      v == v.roundToDouble() ? Fmt.money(v) : Fmt.moneyPaise(v);

  /// What an edit shows in place of the payment chips and fields.
  List<Widget> _lockedPaymentRows(LoadEntry load) {
    final gap = SizedBox(height: (Dimensions.height10 * 1.2));
    return [
      _LockedField(label: 'Payment status', value: load.paymentStatus.label),
      gap,
      _LockedField(label: 'Amount paid', value: _money(load.paidAmount)),
      if (load.paymentStatus != PaymentStatus.credit) ...[
        gap,
        _LockedField(label: 'Method', value: load.paymentMethod.label),
      ],
      SizedBox(height: (Dimensions.height10 * 0.8)),
      Text(
        kLoadEditLockedHint,
        key: const ValueKey('load-edit-locked-hint'),
        style: TextStyle(
          color: context.colors.textSecondary,
          fontSize: (Dimensions.font16 * 0.8125),
        ),
      ),
    ];
  }

  Future<void> _pickDate() async {
    // Dates are quarry (IST) days, whatever timezone the phone is in.
    final today = QuarryTime.today();
    final picked = await showSingleDateSheet(
      context,
      initial: QuarryTime.dayOfInstant(_loadedAt),
      today: today,
      // Loads may be entered a day ahead.
      lastSelectable: today.add(const Duration(days: 1)),
    );
    if (!mounted || picked == null) return;
    // Keep the load's IST time of day on the newly picked IST date.
    setState(() => _loadedAt = QuarryTime.onDay(_loadedAt, picked));
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _submitting) return;
    if (_customerId == null || _truckId == null || _productId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select customer, truck and product')),
      );
      return;
    }

    setState(() => _submitting = true);

    final repo = RepositoryScope.read(context);
    final total = _totalValue;
    final quantity = double.tryParse(_quantity.text.trim()) ?? 0;

    if (_isEdit) {
      // Product, unit, rate and the payment columns are not copied over: they
      // stay as loaded, and the data source does not send them either.
      final updated = widget.editing!.copyWith(
        customerId: _customerId!,
        truckId: _truckId!,
        driverName: _driverName.text.trim(),
        driverPhone: _driverPhone.text.trim(),
        quantity: quantity,
        totalAmount: total,
        notes: _notes.text.trim(),
        loadedAt: _loadedAt,
      );
      try {
        await repo.updateLoad(updated);
        if (!mounted) return;
        Navigator.pop(context);
      } catch (error) {
        if (!mounted) return;
        setState(() => _submitting = false);
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
      return;
    }

    double paid;
    switch (_status) {
      case PaymentStatus.paid:
        paid = total;
      case PaymentStatus.credit:
        paid = 0;
      case PaymentStatus.partial:
        paid = double.tryParse(_paid.text.trim()) ?? 0;
    }
    final rate = double.tryParse(_rate.text.trim()) ?? 0;
    final activeLabourIds = repo.labour.map((worker) => worker.id).toSet();
    final labourIds = _labourAssignments
        .map((item) => item.id)
        .where(activeLabourIds.contains)
        .toList(growable: false);

    try {
      final load = await repo.createLoad(
        customerId: _customerId!,
        truckId: _truckId!,
        productId: _productId!,
        driverName: _driverName.text.trim(),
        driverPhone: _driverPhone.text.trim(),
        quantity: quantity,
        unit: _unit,
        rate: rate,
        totalAmount: total,
        paymentStatus: _status,
        paymentMethod: _method,
        paidAmount: paid,
        labourIds: labourIds,
        notes: _notes.text.trim(),
        loadedAt: _loadedAt,
      );

      if (!mounted) return;
      Navigator.pop(context);
      // Offer the delivery challan immediately after saving.
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChallanPage(loadId: load.id, initial: load),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    if (!_isEdit) {
      return LoadEntryReferenceView(
        formKey: _formKey,
        quarryName: AuthScope.of(context).session?.quarryName?.trim() ?? '',
        loadedAt: _loadedAt,
        customers: repo.customers,
        trucks: repo.trucks,
        products: repo.activeProducts,
        labour: repo.labour,
        selectedLabourIds: _labourAssignments.map((item) => item.id).toSet(),
        customer: repo.customerById(_customerId ?? ''),
        truck: repo.truckById(_truckId ?? ''),
        product: repo.productById(_productId ?? ''),
        driverName: _driverName,
        quantity: _quantity,
        rate: _rate,
        paid: _paid,
        notes: _notes,
        unit: MeasurementUnit.fromName(_unit),
        status: _status,
        total: _totalValue,
        rateValue: _rateValue,
        submitting: _submitting,
        onCustomer: (customer) => setState(() => _customerId = customer.id),
        onTruck: (truck) {
          setState(() {
            _truckId = truck.id;
            if (_driverName.text.trim().isEmpty) {
              _driverName.text = truck.driverName;
              _driverPhone.text = truck.driverPhone;
            }
          });
        },
        onProduct: (product) => _onProductChanged(product.id, repo),
        onLabourChanged: (selected) => setState(
          () => _labourAssignments = selected
              .map(
                (labour) =>
                    LoadLabourAssignment(id: labour.id, name: labour.name),
              )
              .toList(growable: false),
        ),
        onAddCustomer: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const CustomerFormPage()),
        ),
        onAddTruck: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const TruckFormPage()),
        ),
        onAddProduct: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const ProductFormPage()),
        ),
        onCash: () {
          _method = PaymentMethod.cash;
          _onStatusChanged(PaymentStatus.paid);
        },
        onCredit: () => _onStatusChanged(PaymentStatus.credit),
        onPickDate: _pickDate,
        onSetTotal: (value) {
          setState(() {
            _manualTotal = true;
            _total.text = value.trim();
            if (_status == PaymentStatus.paid) _paid.text = _total.text;
          });
        },
        onSave: _save,
      );
    }

    final colors = context.colors;
    final unitShort = MeasurementUnit.fromName(_unit).shortLabel;

    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        appBar: SlateAppBar(
          title: 'Edit Load',
          toolbarHeight: context.dimensions.touchHeight(56),
        ),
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
                      inputFormatters: const [phoneInputFormatter],
                      decoration: const InputDecoration(labelText: 'Phone'),
                    ),
                  ),
                ],
              ),
              SizedBox(height: (Dimensions.height10 * 1.2)),
              _LockedField(
                label: 'Assigned crew',
                icon: Icons.groups_outlined,
                value: widget.editing!.labourAssignments.isEmpty
                    ? 'None assigned'
                    : widget.editing!.labourAssignments
                          .map((assignment) => assignment.name)
                          .join(', '),
              ),
              SizedBox(height: (Dimensions.height10 * 1.2)),
              // ── Product / material ──────────────────────────────────────
              // Fixed once the load exists: shown, not editable.
              if (_isEdit)
                _LockedField(
                  label: 'Material / quality',
                  icon: Icons.category_outlined,
                  value: widget.editing!.productName,
                )
              else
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
                      MaterialPageRoute(
                        builder: (_) => const ProductFormPage(),
                      ),
                    );
                  },
                  addLabel: 'Add product',
                ),
              SizedBox(height: (Dimensions.height10 * 1.2)),
              if (_isEdit) ...[
                _LockedField(
                  label: 'Unit',
                  icon: Icons.straighten_outlined,
                  value: MeasurementUnit.fromName(_unit).label,
                ),
                SizedBox(height: (Dimensions.height10 * 1.2)),
              ],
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
                    child: _isEdit
                        ? _LockedField(
                            label: 'Rate',
                            value: _money(widget.editing!.rate),
                          )
                        : TextFormField(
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
                  if (!_isEdit && _status == PaymentStatus.paid) {
                    _paid.text = _total.text;
                  }
                  setState(() {});
                },
              ),
              SizedBox(height: (Dimensions.height10 * 1.6)),
              // ── Payment status ──────────────────────────────────────────
              // On edit the payment state is shown, not editable: it follows
              // the payments recorded against the load.
              if (_isEdit)
                ..._lockedPaymentRows(widget.editing!)
              else ...[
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
              ],
              SizedBox(height: (Dimensions.height10 * 1.6)),
              // ── Date + notes ────────────────────────────────────────────
              InkWell(
                borderRadius: BorderRadius.circular(
                  (Dimensions.radius15 * 0.666667),
                ),
                onTap: _pickDate,
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Load date',
                    prefixIcon: Icon(Icons.event),
                  ),
                  child: Text(Fmt.quarryDate(_loadedAt)),
                ),
              ),
              SizedBox(height: (Dimensions.height10 * 1.2)),
              TextFormField(
                controller: _notes,
                decoration: const InputDecoration(
                  labelText: 'Notes (optional)',
                ),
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
                onPressed: _submitting ? null : _save,
                icon: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            Colors.white,
                          ),
                        ),
                      )
                    : const Icon(Icons.check),
                label: Text(
                  _submitting
                      ? 'Saving…'
                      : (_isEdit ? 'Save Changes' : 'Record Load'),
                ),
                style: ElevatedButton.styleFrom(
                  padding: EdgeInsets.symmetric(
                    vertical: (Dimensions.height10 * 1.6),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A labelled value that cannot be edited: product, unit, rate and payment
/// state once a load exists.
class _LockedField extends StatelessWidget {
  const _LockedField({required this.label, required this.value, this.icon});

  final String label;
  final String value;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InputDecorator(
      key: ValueKey('locked-$label'),
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: icon == null ? null : Icon(icon),
      ),
      child: Text(
        value,
        style: TextStyle(color: colors.textPrimary),
        overflow: TextOverflow.ellipsis,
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
                    borderRadius: BorderRadius.circular(
                      (Dimensions.radius15 * 0.133333),
                    ),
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
