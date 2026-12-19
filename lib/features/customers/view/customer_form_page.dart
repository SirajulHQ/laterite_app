import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../model/customer.dart';
import '../widgets/delete_customer_dialog.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_scope.dart';

/// Add or edit a customer, styled to the Quarry Manager reference.
///
/// The form edits name, phone, address, opening balance, credit limit and
/// notes. A customer's company and GST number are not on this form; values
/// already saved on a customer are kept unchanged when it is edited.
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
  late final TextEditingController _opening;
  late final TextEditingController _creditLimit;
  late final TextEditingController _notes;

  bool _submitting = false;

  bool get _isEdit => widget.customer != null;

  @override
  void initState() {
    super.initState();
    final c = widget.customer;
    _name = TextEditingController(text: c?.name ?? '');
    _phone = TextEditingController(text: c?.phone ?? '');
    _address = TextEditingController(text: c?.address ?? '');
    _opening = TextEditingController(text: _amountText(c?.openingBalance ?? 0));
    _creditLimit = TextEditingController(
      text: c?.creditLimit == null ? '' : _amountText(c!.creditLimit!),
    );
    _notes = TextEditingController(text: c?.notes ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    _opening.dispose();
    _creditLimit.dispose();
    _notes.dispose();
    super.dispose();
  }

  /// 50000 for a whole amount, 1250.5 otherwise; never "50000.0".
  static String _amountText(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toString();

  static double? _parseAmount(String text) =>
      double.tryParse(text.trim().replaceAll(',', ''));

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
    if (_submitting || !_formKey.currentState!.validate()) return;
    setState(() => _submitting = true);

    final repo = RepositoryScope.read(context);
    final creditText = _creditLimit.text.trim();
    final customer =
        (widget.customer ??
                Customer(id: repo.newId(), name: '', createdAt: DateTime.now()))
            .copyWith(
              name: _name.text.trim(),
              phone: _phone.text.trim(),
              address: _address.text.trim(),
              openingBalance: _parseAmount(_opening.text) ?? 0,
              creditLimit: creditText.isEmpty ? null : _parseAmount(creditText),
              clearCreditLimit: creditText.isEmpty,
              notes: _notes.text.trim(),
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

  // ── Validation ──────────────────────────────────────────────────────────

  /// The database limits (0003, 0043) count Unicode code points, so the
  /// checks here count runes rather than UTF-16 units or grapheme clusters.
  static const _maxNameLength = 120;
  static const _maxNotesLength = 1000;

  String? _validateName(String? value) {
    final name = value?.trim() ?? '';
    if (name.isEmpty) return 'Enter a name';
    if (name.runes.length > _maxNameLength) {
      return 'Keep the name under $_maxNameLength characters';
    }
    return null;
  }

  String? _validateNotes(String? value) {
    final notes = value?.trim() ?? '';
    return notes.runes.length > _maxNotesLength
        ? 'Keep notes under $_maxNotesLength characters'
        : null;
  }

  String? _validateOpening(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    return _parseAmount(text) == null ? 'Enter a number' : null;
  }

  String? _validateCreditLimit(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    final amount = _parseAmount(text);
    if (amount == null) return 'Enter a number';
    if (amount < 0) return 'Cannot be negative';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;

    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        backgroundColor: colors.background,
        appBar: SlateAppBar(
          title: _isEdit ? 'Edit Customer' : 'Add Customer',
          toolbarHeight: dimensions.touchHeight(56),
          actions: [
            TextButton(
              key: const ValueKey('customer-form-save-action'),
              onPressed: _submitting ? null : _save,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.accent,
                disabledForegroundColor: AppColors.accent.withValues(
                  alpha: 0.5,
                ),
                textStyle: TextStyle(
                  fontSize: dimensions.font(15),
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('Save'),
            ),
            SizedBox(width: dimensions.width(4)),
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
              _label('Customer / Company name'),
              _field(
                key: const ValueKey('customer-form-name'),
                controller: _name,
                hint: 'e.g. Malappuram Roadways',
                capitalization: TextCapitalization.words,
                validator: _validateName,
              ),
              _gap(),
              _label('Phone number'),
              _field(
                key: const ValueKey('customer-form-phone'),
                controller: _phone,
                hint: '+91 98470 00000',
                keyboardType: TextInputType.phone,
                formatters: const [phoneInputFormatter],
              ),
              _gap(),
              _label('Site / Billing address'),
              _field(
                key: const ValueKey('customer-form-address'),
                controller: _address,
                hint: 'Town, Malappuram, Kerala',
                capitalization: TextCapitalization.words,
                multiline: true,
              ),
              _gap(),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _label('Opening balance (₹)'),
                        _field(
                          key: const ValueKey('customer-form-opening'),
                          controller: _opening,
                          hint: '0',
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                            signed: true,
                          ),
                          formatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'[0-9.,\-]'),
                            ),
                          ],
                          emphasis: true,
                          validator: _validateOpening,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: dimensions.width(12)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _label('Credit limit (₹)'),
                        _field(
                          key: const ValueKey('customer-form-credit-limit'),
                          controller: _creditLimit,
                          hint: 'No limit',
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          formatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'[0-9.,]'),
                            ),
                          ],
                          emphasis: true,
                          validator: _validateCreditLimit,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              _gap(),
              _label('Notes (optional)'),
              _field(
                key: const ValueKey('customer-form-notes'),
                controller: _notes,
                hint: 'GSTIN or payment terms...',
                capitalization: TextCapitalization.sentences,
                multiline: true,
                validator: _validateNotes,
              ),
              if (_isEdit) ...[
                SizedBox(height: dimensions.height(24)),
                SizedBox(
                  height: dimensions.touchHeight(48),
                  child: OutlinedButton.icon(
                    onPressed: _submitting ? null : _confirmDelete,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete customer'),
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
        bottomNavigationBar: _bottomBar(context),
      ),
    );
  }

  // ── Pieces ──────────────────────────────────────────────────────────────

  Widget _gap() => SizedBox(height: context.dimensions.height(16));

  Widget _label(String text) {
    final dimensions = context.dimensions;
    return Padding(
      padding: EdgeInsets.only(bottom: dimensions.height(6)),
      child: Text(
        text,
        style: TextStyle(
          fontSize: dimensions.font(12.5),
          fontWeight: FontWeight.w700,
          color: context.colors.textPrimary,
        ),
      ),
    );
  }

  Widget _field({
    required Key key,
    required TextEditingController controller,
    required String hint,
    TextInputType? keyboardType,
    TextCapitalization capitalization = TextCapitalization.none,
    List<TextInputFormatter>? formatters,
    String? Function(String?)? validator,
    bool multiline = false,
    bool emphasis = false,
  }) {
    final dimensions = context.dimensions;
    final colors = context.colors;

    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(dimensions.scale(10)),
          borderSide: BorderSide(color: color, width: width),
        );

    return TextFormField(
      key: key,
      controller: controller,
      enabled: !_submitting,
      keyboardType: multiline ? TextInputType.multiline : keyboardType,
      textCapitalization: capitalization,
      textInputAction: multiline
          ? TextInputAction.newline
          : TextInputAction.next,
      inputFormatters: formatters,
      validator: validator,
      minLines: multiline ? 2 : 1,
      maxLines: multiline ? 4 : 1,
      style: TextStyle(
        color: colors.textPrimary,
        fontSize: dimensions.font(emphasis ? 16 : 14.5),
        fontWeight: emphasis ? FontWeight.w700 : FontWeight.w500,
      ),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(
          color: colors.textTertiary,
          fontSize: dimensions.font(14.5),
          fontWeight: FontWeight.w400,
        ),
        filled: true,
        fillColor: colors.card,
        isDense: true,
        contentPadding: EdgeInsets.symmetric(
          horizontal: dimensions.width(16),
          vertical: dimensions.height(14),
        ),
        border: border(colors.textTertiary),
        enabledBorder: border(colors.textTertiary),
        disabledBorder: border(colors.border),
        focusedBorder: border(AppColors.primary, 1.5),
        errorBorder: border(AppColors.error),
        focusedErrorBorder: border(AppColors.error, 1.5),
      ),
    );
  }

  Widget _bottomBar(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: colors.background,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: SafeArea(
        minimum: dimensions.insets(left: 16, top: 16, right: 16, bottom: 12),
        child: SizedBox(
          height: dimensions.touchHeight(48),
          child: ElevatedButton(
            key: const ValueKey('customer-form-submit'),
            onPressed: _submitting ? null : _save,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: AppColors.onAccent,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(dimensions.scale(10)),
              ),
              textStyle: TextStyle(
                fontSize: dimensions.font(14.5),
                fontWeight: FontWeight.w700,
              ),
            ),
            child: _submitting
                ? SizedBox(
                    width: dimensions.scale(22),
                    height: dimensions.scale(22),
                    child: CircularProgressIndicator(
                      strokeWidth: dimensions.scale(2.4),
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        AppColors.onAccent,
                      ),
                    ),
                  )
                : Text(_isEdit ? 'Save Changes' : 'Save Customer'),
          ),
        ),
      ),
    );
  }
}
