import 'package:flutter/material.dart';

import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../model/truck.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';

/// Add or edit a reusable truck record (with its regular driver).
class TruckFormPage extends StatefulWidget {
  const TruckFormPage({super.key, this.truck});

  final Truck? truck;

  @override
  State<TruckFormPage> createState() => _TruckFormPageState();
}

class _TruckFormPageState extends State<TruckFormPage>
    with ReadOnlyFormGuard<TruckFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _number;
  late final TextEditingController _owner;
  late final TextEditingController _driver;
  late final TextEditingController _phone;
  late final TextEditingController _type;
  late final TextEditingController _capacity;

  bool _submitting = false;

  bool get _isEdit => widget.truck != null;

  @override
  void initState() {
    super.initState();
    final t = widget.truck;
    _number = TextEditingController(text: t?.number ?? '');
    _owner = TextEditingController(text: t?.ownerName ?? '');
    _driver = TextEditingController(text: t?.driverName ?? '');
    _phone = TextEditingController(text: t?.driverPhone ?? '');
    _type = TextEditingController(text: t?.truckType ?? '');
    _capacity = TextEditingController(
      text: (t != null && t.capacity != 0) ? t.capacity.toStringAsFixed(0) : '',
    );
  }

  @override
  void dispose() {
    _number.dispose();
    _owner.dispose();
    _driver.dispose();
    _phone.dispose();
    _type.dispose();
    _capacity.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _submitting) return;
    setState(() => _submitting = true);

    final repo = RepositoryScope.read(context);
    final truck =
        (widget.truck ??
                Truck(id: repo.newId(), number: '', createdAt: DateTime.now()))
            .copyWith(
              number: _number.text.trim().toUpperCase(),
              ownerName: _owner.text.trim(),
              driverName: _driver.text.trim(),
              driverPhone: _phone.text.trim(),
              truckType: _type.text.trim(),
              capacity: double.tryParse(_capacity.text.trim()) ?? 0,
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

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Blocks the back gesture/button while a save is in flight, so a slow
      // network call can't look "stuck" and tempt the user into backing out
      // before it resolves — the record would still be created either way,
      // just with no confirmation that it happened.
      canPop: !_submitting,
      child: Scaffold(
        appBar: AppBar(title: Text(_isEdit ? 'Edit Truck' : 'New Truck')),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
            children: [
              TextFormField(
                controller: _number,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Truck number *',
                  hintText: 'e.g. KL-13-AB-4521',
                ),
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? 'Enter truck number'
                    : null,
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              TextFormField(
                controller: _owner,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Owner / company (optional)',
                ),
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              TextFormField(
                controller: _driver,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Driver name'),
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                inputFormatters: const [phoneInputFormatter],
                decoration: const InputDecoration(labelText: 'Driver phone'),
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _type,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Truck type',
                        hintText: 'Tipper',
                      ),
                    ),
                  ),
                  SizedBox(width: (Dimensions.width10 * 1.2)),
                  Expanded(
                    child: TextFormField(
                      controller: _capacity,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Capacity',
                        suffixText: 't',
                      ),
                    ),
                  ),
                ],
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
                    : Text(_isEdit ? 'Save Changes' : 'Add Truck'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
