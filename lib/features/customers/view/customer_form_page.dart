import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../model/customer.dart';
import '../widgets/delete_customer_dialog.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_scope.dart';

/// Add or edit a customer.
class CustomerFormPage extends StatefulWidget {
  const CustomerFormPage({super.key, this.customer});

  final Customer? customer;

  @override
  State<CustomerFormPage> createState() => _CustomerFormPageState();
}

class _CustomerFormPageState extends State<CustomerFormPage>
    with ReadOnlyFormGuard<CustomerFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _address;
  late final TextEditingController _company;
  late final TextEditingController _gst;
  late final TextEditingController _opening;

  bool _submitting = false;

  bool get _isEdit => widget.customer != null;

  @override
  void initState() {
    super.initState();
    final c = widget.customer;
    _name = TextEditingController(text: c?.name ?? '');
    _phone = TextEditingController(text: c?.phone ?? '');
    _address = TextEditingController(text: c?.address ?? '');
    _company = TextEditingController(text: c?.company ?? '');
    _gst = TextEditingController(text: c?.gstNumber ?? '');
    _opening = TextEditingController(
      text: (c != null && c.openingBalance != 0)
          ? c.openingBalance.toStringAsFixed(0)
          : '',
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    _company.dispose();
    _gst.dispose();
    _opening.dispose();
    super.dispose();
  }

  Future<void> _confirmDelete() async {
    final customer = widget.customer;
    if (customer == null) return;
    final repo = RepositoryScope.read(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => DeleteCustomerDialog(
        customerName: customer.name,
        countHistory: () => repo.countCustomerHistory(customer.id),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await repo.deleteCustomer(customer.id);
      if (mounted) Navigator.pop(context, 'deleted');
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _submitting) return;
    setState(() => _submitting = true);

    final repo = RepositoryScope.read(context);
    final customer =
        (widget.customer ??
                Customer(id: repo.newId(), name: '', createdAt: DateTime.now()))
            .copyWith(
              name: _name.text.trim(),
              phone: _phone.text.trim(),
              address: _address.text.trim(),
              company: _company.text.trim(),
              gstNumber: _gst.text.trim(),
              openingBalance: double.tryParse(_opening.text.trim()) ?? 0,
            );
    try {
      await repo.saveCustomer(customer);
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
        appBar: AppBar(title: Text(_isEdit ? 'Edit Customer' : 'New Customer')),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
            children: [
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Customer name *'),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Enter a name' : null,
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                inputFormatters: const [phoneInputFormatter],
                decoration: const InputDecoration(labelText: 'Phone'),
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              TextFormField(
                controller: _company,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Company (optional)',
                ),
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              TextFormField(
                controller: _address,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Address'),
                maxLines: 2,
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              TextFormField(
                controller: _gst,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'GST number (optional)',
                ),
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              TextFormField(
                controller: _opening,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Opening balance (owed by customer)',
                  prefixText: '₹ ',
                ),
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
                    : Text(_isEdit ? 'Save Changes' : 'Add Customer'),
              ),
              if (_isEdit) ...[
                SizedBox(height: (Dimensions.height10 * 1.2)),
                OutlinedButton.icon(
                  onPressed: _submitting ? null : _confirmDelete,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete customer'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.warn,
                    side: const BorderSide(color: AppColors.warn),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
