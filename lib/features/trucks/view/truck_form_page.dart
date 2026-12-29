import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_form_widgets.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/truck.dart';
import '../model/truck_form_rules.dart';
import '../model/truck_stats.dart';

/// Add or edit a truck, styled to the Quarry Manager reference: plate, type
/// and capacity, owner, driver and driver phone. Editing also offers the
/// "In service" switch and Delete truck.
class TruckFormPage extends StatefulWidget {
  const TruckFormPage({super.key, this.truck});

  final Truck? truck;

  /// What the form pops with after deleting the truck, so the truck detail
  /// page underneath knows to close too.
  static const deletedResult = 'deleted';

  @override
  State<TruckFormPage> createState() => _TruckFormPageState();
}

class _TruckFormPageState extends State<TruckFormPage>
    with ReadOnlyFormGuard<TruckFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _number;
  late final TextEditingController _capacity;
  late final TextEditingController _owner;
  late final TextEditingController _driver;
  late final TextEditingController _phone;
  String? _type;
  late TruckStatus _status;

  bool _submitting = false;

  /// True from the Delete tap until its confirmation dialog closes.
  bool _confirmingDelete = false;

  bool get _isEdit => widget.truck != null;

  @override
  void initState() {
    super.initState();
    final t = widget.truck;
    _number = TextEditingController(text: t?.number ?? '');
    _capacity = TextEditingController(
      text: t == null
          ? TruckFormRules.defaultCapacity
          : (t.capacity > 0 ? TruckFormRules.capacityText(t.capacity) : ''),
    );
    _owner = TextEditingController(text: t?.ownerName ?? '');
    _driver = TextEditingController(text: t?.driverName ?? '');
    _phone = TextEditingController(text: t?.driverPhone ?? '');
    _type = t == null
        ? TruckFormRules.defaultType
        : TruckFormRules.selectedType(t.truckType);
    _status = t?.status ?? TruckStatus.active;
  }

  @override
  void dispose() {
    _number.dispose();
    _capacity.dispose();
    _owner.dispose();
    _driver.dispose();
    _phone.dispose();
    super.dispose();
  }

  // ── Actions ─────────────────────────────────────────────────────────────

  Future<void> _save() async {
    if (_submitting || !_formKey.currentState!.validate()) return;
    setState(() => _submitting = true);

    final repo = RepositoryScope.read(context);
    final truck =
        (widget.truck ??
                Truck(id: repo.newId(), number: '', createdAt: DateTime.now()))
            .copyWith(
              number: TruckFormRules.cleanPlate(_number.text),
              truckType: _type ?? '',
              // Empty only for a truck saved without a capacity (see
              // validateCapacity), which keeps its 0.
              capacity: double.tryParse(_capacity.text.trim()) ?? 0,
              ownerName: _owner.text.trim(),
              driverName: _driver.text.trim(),
              driverPhone: _phone.text.trim(),
              status: _status,
            );
    try {
      await repo.saveTruck(truck);
      if (!mounted) return;
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  /// The delete confirmation, unchanged from the truck screen it moved from.
  /// The number of loads is the server's all-time count; when that is not
  /// available the sentence drops it rather than claim zero.
  static String deleteMessage(String number, TruckStats? stats) {
    if (stats == null) {
      return 'Delete "$number"? Its loads will show no truck until restored. '
          '$recentlyDeletedNote';
    }
    if (stats.loadCount > 0) {
      return 'Delete "$number"? Its ${stats.loadCount} load(s) will show no '
          'truck until restored. $recentlyDeletedNote';
    }
    return 'Delete "$number"? $recentlyDeletedNote';
  }

  Future<void> _delete() async {
    final truck = widget.truck;
    if (truck == null || _submitting || _confirmingDelete) return;
    final repo = RepositoryScope.read(context);

    // The load count is fetched before the dialog opens, so without this
    // guard a second tap during the fetch would stack a second dialog, and a
    // successful delete would then pop that dialog instead of the form.
    setState(() => _confirmingDelete = true);
    final bool ok;
    try {
      TruckStats? stats;
      try {
        stats = TruckStats.forTruck(await repo.fetchTruckStats(), truck.id);
      } catch (_) {
        stats = null;
      }
      if (!mounted) return;
      ok = await confirmActionDialog(
        context,
        title: 'Delete truck?',
        message: deleteMessage(truck.number, stats),
        confirmLabel: 'Delete Truck',
      );
    } finally {
      if (mounted) setState(() => _confirmingDelete = false);
    }
    if (!ok || !mounted || _submitting) return;
    setState(() => _submitting = true);
    try {
      await repo.deleteTruck(truck.id);
      if (!mounted) return;
      Navigator.pop(context, TruckFormPage.deletedResult);
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  // ── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final trucks = RepositoryScope.of(context).trucks;

    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        backgroundColor: colors.background,
        appBar: SlateAppBar(
          title: _isEdit ? 'Edit Truck' : 'Add Truck',
          titleFontSize: 17,
          titleSpacing: 0,
          toolbarHeight: d.touchHeight(56),
          actions: [
            AppFormSaveAction(
              buttonKey: const ValueKey('truck-form-save-action'),
              submitting: _submitting,
              onPressed: _save,
            ),
          ],
        ),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: d.insets(left: 16, top: 16, right: 16, bottom: 24),
            children: [
              const AppFormLabel('Plate number', lineHeight: 1.15),
              TextFormField(
                key: const ValueKey('truck-form-plate'),
                controller: _number,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.characters,
                textInputAction: TextInputAction.next,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9\s\-]')),
                  LengthLimitingTextInputFormatter(
                    TruckFormRules.maxPlateLength,
                  ),
                ],
                validator: (v) => TruckFormRules.validatePlate(
                  v,
                  trucks: trucks,
                  original: widget.truck?.number ?? '',
                  selfId: widget.truck?.id,
                ),
                style: _inputStyle(size: 16, weight: FontWeight.w600),
                decoration: _decoration(
                  hint: 'e.g. KL-10-BK-4821',
                  hintSize: 16,
                  hintWeight: FontWeight.w500,
                ),
              ),
              _gap(),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AppFormLabel('Truck type', lineHeight: 1.15),
                        _typeField(),
                      ],
                    ),
                  ),
                  SizedBox(width: d.width(12)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AppFormLabel('Capacity (tons)', lineHeight: 1.15),
                        TextFormField(
                          key: const ValueKey('truck-form-capacity'),
                          controller: _capacity,
                          enabled: !_submitting,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          textInputAction: TextInputAction.next,
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'[0-9.]'),
                            ),
                          ],
                          validator: (v) => TruckFormRules.validateCapacity(
                            v,
                            original: widget.truck?.capacity,
                          ),
                          style: _inputStyle(size: 16, weight: FontWeight.w700),
                          decoration: _decoration(hint: '0'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              _gap(),
              const AppFormLabel('Owner name', lineHeight: 1.15),
              TextFormField(
                key: const ValueKey('truck-form-owner'),
                controller: _owner,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                style: _inputStyle(),
                decoration: _decoration(
                  hint: 'e.g. Quarry Fleet / Nilambur Trans',
                ),
              ),
              _gap(),
              const AppFormLabel('Driver name', lineHeight: 1.15),
              TextFormField(
                key: const ValueKey('truck-form-driver'),
                controller: _driver,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                style: _inputStyle(),
                decoration: _decoration(hint: 'e.g. Ashraf K.'),
              ),
              _gap(),
              const AppFormLabel('Driver phone', lineHeight: 1.15),
              TextFormField(
                key: const ValueKey('truck-form-phone'),
                controller: _phone,
                enabled: !_submitting,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.done,
                inputFormatters: const [phoneInputFormatter],
                validator: (v) => TruckFormRules.validatePhone(
                  v,
                  original: widget.truck?.driverPhone ?? '',
                ),
                style: _inputStyle(),
                decoration: _decoration(hint: '+91 98470 00000'),
              ),
              if (_isEdit) ...[
                _gap(),
                _serviceCard(),
                SizedBox(height: d.height(24)),
                SizedBox(
                  height: d.touchHeight(48),
                  child: OutlinedButton.icon(
                    key: const ValueKey('truck-form-delete'),
                    onPressed: (_submitting || _confirmingDelete)
                        ? null
                        : _delete,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete truck'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.warn,
                      side: const BorderSide(color: AppColors.warn),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(d.scale(14)),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        bottomNavigationBar: AppFormSubmitBar(
          buttonKey: const ValueKey('truck-form-submit'),
          submitting: _submitting,
          onPressed: _save,
          label: 'Save Truck',
          radius: 14,
        ),
      ),
    );
  }

  // ── Pieces ──────────────────────────────────────────────────────────────

  Widget _gap() => SizedBox(height: context.dimensions.height(16));

  /// Built on the theme's body style so the dropdown, which uses this style
  /// as is rather than merging it, keeps the app font too.
  TextStyle _inputStyle({
    double size = 15,
    FontWeight weight = FontWeight.w500,
  }) => Theme.of(context).textTheme.bodyLarge!.copyWith(
    color: context.colors.textPrimary,
    fontSize: context.dimensions.font(size),
    fontWeight: weight,
  );

  /// The reference input: 46px tall, 14 radius, a dark 1px outline and a grey
  /// placeholder. Errors keep the shared red border and helper text.
  InputDecoration _decoration({
    String? hint,
    double hintSize = 15,
    FontWeight hintWeight = FontWeight.w400,
  }) {
    final d = context.dimensions;
    return appFormInputDecoration(
      context,
      hint: hint,
      radius: 14,
      outline: AppColors.inputOutline,
      hintColor: AppColors.placeholder,
      hintSize: hintSize,
      hintWeight: hintWeight,
    ).copyWith(
      contentPadding: EdgeInsets.symmetric(
        horizontal: d.width(16),
        vertical: d.height(11),
      ),
    );
  }

  Widget _typeField() {
    final saved = widget.truck?.truckType ?? '';
    return DropdownButtonFormField<String>(
      key: const ValueKey('truck-form-type'),
      initialValue: _type,
      isExpanded: true,
      icon: Icon(
        Icons.keyboard_arrow_down_rounded,
        color: context.colors.textSecondary,
        size: context.dimensions.scale(22),
      ),
      style: _inputStyle(),
      decoration: _decoration(hint: 'Select type'),
      items: [
        for (final option in TruckFormRules.typeOptionsFor(saved))
          DropdownMenuItem(
            value: option,
            child: Text(option, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: _submitting ? null : (v) => setState(() => _type = v),
    );
  }

  /// Edit only: mark the truck as in for service. A new truck is Active.
  Widget _serviceCard() {
    final d = context.dimensions;
    final colors = context.colors;
    final inService = _status == TruckStatus.service;
    void toggle(bool value) => setState(
      () => _status = value ? TruckStatus.service : TruckStatus.active,
    );

    return Material(
      color: colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(d.scale(14)),
        side: const BorderSide(color: AppColors.cardOutline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _submitting ? null : () => toggle(!inService),
        child: Padding(
          padding: d.insets(left: 16, top: 12, right: 12, bottom: 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'In service',
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: d.font(15),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: d.height(2)),
                    Text(
                      'Shows the Service badge while under maintenance',
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: d.font(13),
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                key: const ValueKey('truck-form-service'),
                value: inService,
                onChanged: _submitting ? null : toggle,
                activeThumbColor: Colors.white,
                activeTrackColor: AppColors.accent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
