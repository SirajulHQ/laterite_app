import 'dart:math';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_form_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../controller/admin_api.dart';
import '../model/admin_quarry.dart';
import '../model/admin_quarry_filters.dart';
import '../utils/admin_validators.dart';
import '../widgets/credentials_dialog.dart';
import 'quarry_detail_page.dart';

/// Add a quarry (with its first manager account), or edit one ([editing]).
/// Editing pops the updated [AdminQuarry].
class QuarryFormPage extends StatefulWidget {
  const QuarryFormPage({super.key, this.editing});

  final AdminQuarry? editing;

  @override
  State<QuarryFormPage> createState() => _QuarryFormPageState();
}

class _QuarryFormPageState extends State<QuarryFormPage>
    with AdminOnlyGuard<QuarryFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final AdminApi _api = AdminApi(Supabase.instance.client);

  late final TextEditingController _name;
  late final TextEditingController _address;
  late final TextEditingController _owner;
  late final TextEditingController _phone;
  late final TextEditingController _gstin;
  late final TextEditingController _challanPrefix;

  // Create mode only: the quarry's first manager account.
  final _managerName = TextEditingController();
  final _managerPhone = TextEditingController();
  late final TextEditingController _managerPassword;

  bool _submitting = false;
  bool _obscure = false;

  bool get _isEdit => widget.editing != null;

  @override
  void initState() {
    super.initState();
    final q = widget.editing;
    _name = TextEditingController(text: q?.name ?? '');
    _address = TextEditingController(text: q?.address ?? '');
    _owner = TextEditingController(text: q?.ownerName ?? '');
    _phone = TextEditingController(text: q?.phone ?? '');
    _gstin = TextEditingController(text: q?.gstin ?? '');
    _challanPrefix = TextEditingController(text: q?.challanPrefix ?? '');
    _managerPassword = TextEditingController(text: _suggestPassword());
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _address,
      _owner,
      _phone,
      _gstin,
      _challanPrefix,
      _managerName,
      _managerPhone,
      _managerPassword,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _suggestPassword() {
    const words = ['Laterite', 'Quarry', 'Crusher', 'Kerala', 'Granite'];
    final random = Random.secure();
    return '${words[random.nextInt(words.length)]}#'
        '${1000 + random.nextInt(9000)}';
  }

  Future<void> _save() async {
    if (_submitting || !_formKey.currentState!.validate()) return;
    setState(() => _submitting = true);
    try {
      if (_isEdit) {
        final updated = await _api.updateQuarry(
          quarryId: widget.editing!.id,
          name: _name.text.trim(),
          address: _address.text.trim(),
          ownerName: _owner.text.trim(),
          phone: _phone.text.trim(),
          gstin: _gstin.text.trim().toUpperCase(),
          challanPrefix: _challanPrefix.text.trim().isEmpty
              ? null
              : _challanPrefix.text.trim().toUpperCase(),
        );
        if (!mounted) return;
        ToastificationHelper.showSuccess(context, 'Quarry updated');
        Navigator.pop(context, updated);
        return;
      }

      final password = _managerPassword.text;
      final result = await _api.createQuarry(
        name: _name.text.trim(),
        address: _address.text.trim(),
        ownerName: _owner.text.trim(),
        phone: _phone.text.trim(),
        gstin: _gstin.text.trim().toUpperCase(),
        challanPrefix: _challanPrefix.text.trim().toUpperCase(),
        firstSuperuserName: _managerName.text.trim().isEmpty
            ? _owner.text.trim()
            : _managerName.text.trim(),
        firstSuperuserPhone: _managerPhone.text.trim(),
        firstSuperuserPassword: password,
      );
      if (!mounted) return;
      final firstUser = result.firstUser;
      if (firstUser != null) {
        await showCredentialsDialog(
          context,
          title: 'Quarry created',
          phone: firstUser.phone,
          tempPassword: firstUser.tempPassword ?? password,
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
      if (!mounted) return;
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        backgroundColor: colors.background,
        appBar: SlateAppBar(
          title: _isEdit ? 'Edit Quarry' : 'Add Quarry',
          titleFontSize: 17,
          titleSpacing: 0,
          toolbarHeight: d.height(56, minScale: 0.9),
          actions: [
            AppFormSaveAction(submitting: _submitting, onPressed: _save),
            SizedBox(width: d.width(8)),
          ],
        ),
        bottomNavigationBar: AppFormSubmitBar(
          submitting: _submitting,
          onPressed: _save,
          label: 'Save Quarry',
        ),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: d.insets(left: 16, top: 16, right: 16, bottom: 24),
            children: [
              const AppFormLabel('Quarry name'),
              TextFormField(
                key: const ValueKey('quarry-form-name'),
                controller: _name,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.words,
                decoration: _decoration(
                  context,
                  hint: 'e.g. Manjeri Crusher #1',
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Enter a name' : null,
              ),
              SizedBox(height: d.height(14)),
              const AppFormLabel('Location'),
              TextFormField(
                key: const ValueKey('quarry-form-location'),
                controller: _address,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.words,
                decoration: _decoration(
                  context,
                  hint: 'e.g. Velluvambram, Malappuram, Kerala',
                ),
              ),
              SizedBox(height: d.height(14)),
              const AppFormLabel('Owner name'),
              TextFormField(
                key: const ValueKey('quarry-form-owner'),
                controller: _owner,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.words,
                decoration: _decoration(context, hint: 'e.g. Faisal A.'),
                validator: (v) => (v ?? '').trim().length > 120
                    ? '120 characters or fewer'
                    : null,
              ),
              SizedBox(height: d.height(14)),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AppFormLabel('Contact number'),
                        TextFormField(
                          key: const ValueKey('quarry-form-phone'),
                          controller: _phone,
                          enabled: !_submitting,
                          keyboardType: TextInputType.phone,
                          inputFormatters: const [phoneInputFormatter],
                          decoration: _decoration(
                            context,
                            hint: 'e.g. 0483 276 4100',
                          ),
                          validator: validateOptionalQuarryPhone,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: d.width(12)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AppFormLabel('Currency'),
                        // Every amount in the app is kept in rupees, so this
                        // is shown for clarity rather than offered as a choice.
                        InputDecorator(
                          decoration: _decoration(
                            context,
                          ).copyWith(enabled: false, helperText: null),
                          child: Text(
                            AdminQuarryFilters.currency,
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: d.font(14.5),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: d.height(14)),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 3,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AppFormLabel('GSTIN (optional)'),
                        TextFormField(
                          key: const ValueKey('quarry-form-gstin'),
                          controller: _gstin,
                          enabled: !_submitting,
                          textCapitalization: TextCapitalization.characters,
                          decoration: _decoration(
                            context,
                            hint: '32ABCDE1234F1Z5',
                          ),
                          validator: validateOptionalGstin,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: d.width(12)),
                  Expanded(
                    flex: 2,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AppFormLabel('Challan prefix'),
                        TextFormField(
                          key: const ValueKey('quarry-form-prefix'),
                          controller: _challanPrefix,
                          enabled: !_submitting,
                          textCapitalization: TextCapitalization.characters,
                          decoration: _decoration(context, hint: 'LQ'),
                          validator: (v) {
                            final s = (v ?? '').trim().toUpperCase();
                            if (s.isEmpty) return null;
                            return RegExp(r'^[A-Z][A-Z0-9]{1,5}$').hasMatch(s)
                                ? null
                                : '2–6 letters or digits';
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (!_isEdit) ...[
                SizedBox(height: d.height(22)),
                Text(
                  'First manager',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: d.font(16),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: d.height(2)),
                Text(
                  'Every quarry starts with one manager who can sign in.',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: d.font(13),
                  ),
                ),
                SizedBox(height: d.height(12)),
                const AppFormLabel('Manager name'),
                TextFormField(
                  key: const ValueKey('quarry-form-manager-name'),
                  controller: _managerName,
                  enabled: !_submitting,
                  textCapitalization: TextCapitalization.words,
                  decoration: _decoration(
                    context,
                    hint: 'Leave blank to use the owner name',
                  ),
                  validator: (v) =>
                      (v ?? '').trim().isEmpty && _owner.text.trim().isEmpty
                      ? 'Enter the manager or owner name'
                      : null,
                ),
                SizedBox(height: d.height(14)),
                const AppFormLabel('Manager phone (sign-in)'),
                TextFormField(
                  key: const ValueKey('quarry-form-manager-phone'),
                  controller: _managerPhone,
                  enabled: !_submitting,
                  keyboardType: TextInputType.phone,
                  inputFormatters: const [phoneInputFormatter],
                  decoration: _decoration(context, hint: 'e.g. 98470 12345'),
                  validator: validateRequiredAdminPhone,
                ),
                SizedBox(height: d.height(14)),
                const AppFormLabel('Temporary password'),
                TextFormField(
                  key: const ValueKey('quarry-form-manager-password'),
                  controller: _managerPassword,
                  enabled: !_submitting,
                  obscureText: _obscure,
                  decoration: _decoration(
                    context,
                    suffix: IconButton(
                      tooltip: _obscure ? 'Show password' : 'Hide password',
                      onPressed: () => setState(() => _obscure = !_obscure),
                      icon: Icon(
                        _obscure
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                    ),
                  ),
                  validator: validateNewPassword,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  InputDecoration _decoration(
    BuildContext context, {
    String? hint,
    Widget? suffix,
  }) => appFormInputDecoration(
    context,
    hint: hint,
    suffix: suffix,
    radius: 12,
    outline: context.colors.textSecondary,
  );
}
