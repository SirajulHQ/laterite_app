import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../auth/model/permissions.dart';
import '../controller/admin_api.dart';
import '../model/admin_quarry.dart';
import '../utils/admin_validators.dart';
import 'credentials_dialog.dart';
import 'quarry_detail_page.dart';

/// Create or edit a quarry — the same `editing == null` convention every
/// other form in the app uses. Create mode also collects the first
/// superuser in the same step (name, phone, temp password), because
/// `create-quarry` is built around creating both together; edit mode drops
/// that section entirely, since `update-quarry` has no concept of it.
///
/// On a server error (duplicate phone, etc.) the form stays open with
/// everything the admin typed still in place — only a successful call ever
/// navigates away.
class QuarryFormPage extends StatefulWidget {
  const QuarryFormPage({super.key, this.editing});

  final AdminQuarry? editing;

  @override
  State<QuarryFormPage> createState() => _QuarryFormPageState();
}

class _QuarryFormPageState extends State<QuarryFormPage>
    with AdminOnlyGuard<QuarryFormPage> {
  final _formKey = GlobalKey<FormState>();
  // Lazy on purpose: Supabase.instance throws if Supabase.initialize was
  // never called. _api is only ever touched from _save() (a user action,
  // inside its own try/catch), so deferring construction to first use keeps
  // a widget test that never submits the form from ever hitting it.
  late final AdminApi _api = AdminApi(Supabase.instance.client);

  late final TextEditingController _name;
  late final TextEditingController _address;
  late final TextEditingController _phone;
  late final TextEditingController _challanPrefix;

  // Create mode only.
  final _superuserName = TextEditingController();
  final _superuserPhone = TextEditingController();
  final _superuserPassword = TextEditingController();

  bool _submitting = false;
  bool _obscureSuperuserPassword = true;

  bool get _isEdit => widget.editing != null;

  @override
  void initState() {
    super.initState();
    final q = widget.editing;
    _name = TextEditingController(text: q?.name ?? '');
    _address = TextEditingController(text: q?.address ?? '');
    _phone = TextEditingController(text: q?.phone ?? '');
    _challanPrefix = TextEditingController(text: q?.challanPrefix ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    _phone.dispose();
    _challanPrefix.dispose();
    _superuserName.dispose();
    _superuserPhone.dispose();
    _superuserPassword.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _submitting) return;
    setState(() => _submitting = true);

    try {
      if (_isEdit) {
        final updated = await _api.updateQuarry(
          quarryId: widget.editing!.id,
          name: _name.text.trim(),
          address: _address.text.trim(),
          phone: _phone.text.trim(),
          challanPrefix: _challanPrefix.text.trim().isEmpty
              ? null
              : _challanPrefix.text.trim(),
        );
        if (!mounted) return;
        Navigator.pop(context, updated);
        return;
      }

      final result = await _api.createQuarry(
        name: _name.text.trim(),
        address: _address.text.trim(),
        phone: _phone.text.trim(),
        firstSuperuserName: _superuserName.text.trim(),
        firstSuperuserPhone: _superuserPhone.text.trim(),
        firstSuperuserPassword: _superuserPassword.text,
      );
      if (!mounted) return;
      setState(() => _submitting = false);

      final firstUser = result.firstUser;
      if (firstUser != null) {
        await showCredentialsDialog(
          context,
          title: 'Quarry created',
          phone: firstUser.phone,
          tempPassword: firstUser.tempPassword ?? _superuserPassword.text,
        );
      }
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => QuarryDetailPage(quarry: result.quarry),
        ),
      );
    } catch (error) {
      // Server error (duplicate phone, etc.): stay on the form, everything
      // the admin typed is still in the controllers, just show why it
      // didn't go through.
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
        appBar: AppBar(title: Text(_isEdit ? 'Edit Quarry' : 'New Quarry')),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
            children: [
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                enabled: !_submitting,
                decoration: const InputDecoration(labelText: 'Quarry name *'),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Enter a name' : null,
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              TextFormField(
                controller: _address,
                textCapitalization: TextCapitalization.words,
                enabled: !_submitting,
                decoration: const InputDecoration(
                  labelText: 'Address (optional)',
                ),
                maxLines: 2,
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                inputFormatters: const [phoneInputFormatter],
                enabled: !_submitting,
                decoration: const InputDecoration(
                  labelText: 'Contact phone (optional)',
                ),
                validator: validateOptionalAdminPhone,
              ),
              if (_isEdit) ...[
                SizedBox(height: (Dimensions.height10 * 1.4)),
                TextFormField(
                  controller: _challanPrefix,
                  textCapitalization: TextCapitalization.characters,
                  enabled: !_submitting,
                  decoration: const InputDecoration(
                    labelText: 'Challan prefix',
                    hintText: 'LQ',
                  ),
                ),
              ],
              if (!_isEdit) ...[
                SizedBox(height: (Dimensions.height10 * 2)),
                Text(
                  'First superuser',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: (Dimensions.font16 * 0.9375),
                    color: context.colors.textPrimary,
                  ),
                ),
                SizedBox(height: (Dimensions.height10 * 0.4)),
                Text(
                  'Every quarry needs an owner from the start.',
                  style: TextStyle(
                    color: context.colors.textSecondary,
                    fontSize: (Dimensions.font16 * 0.8125),
                  ),
                ),
                SizedBox(height: (Dimensions.height10 * 1.2)),
                TextFormField(
                  controller: _superuserName,
                  textCapitalization: TextCapitalization.words,
                  enabled: !_submitting,
                  decoration: const InputDecoration(labelText: 'Owner name *'),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'Enter the owner\'s name'
                      : null,
                ),
                SizedBox(height: (Dimensions.height10 * 1.4)),
                TextFormField(
                  controller: _superuserPhone,
                  keyboardType: TextInputType.phone,
                  inputFormatters: const [phoneInputFormatter],
                  enabled: !_submitting,
                  decoration: const InputDecoration(labelText: 'Owner phone *'),
                  validator: validateRequiredAdminPhone,
                ),
                SizedBox(height: (Dimensions.height10 * 1.4)),
                TextFormField(
                  controller: _superuserPassword,
                  obscureText: _obscureSuperuserPassword,
                  enabled: !_submitting,
                  decoration: InputDecoration(
                    labelText: 'Temporary password *',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscureSuperuserPassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () => setState(
                        () => _obscureSuperuserPassword =
                            !_obscureSuperuserPassword,
                      ),
                    ),
                  ),
                  validator: validateNewPassword,
                ),
                SizedBox(height: (Dimensions.height10 * 0.6)),
                PasswordChecklist(controller: _superuserPassword),
              ],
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
                    : Text(_isEdit ? 'Save Changes' : 'Create Quarry'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
