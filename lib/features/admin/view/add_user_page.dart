import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../auth/model/permissions.dart';
import '../controller/admin_api.dart';
import '../utils/admin_validators.dart';
import 'credentials_dialog.dart';

/// Adds a superuser or a read-only user to a quarry. `admin` is never an
/// option here — the role chip list only ever offers the two quarry roles,
/// the same restriction `create-user` itself enforces server-side.
///
/// On a server error (most commonly a duplicate phone) the form stays open
/// with everything typed still in place.
class AddUserPage extends StatefulWidget {
  const AddUserPage({super.key, required this.quarryId});

  final String quarryId;

  @override
  State<AddUserPage> createState() => _AddUserPageState();
}

class _AddUserPageState extends State<AddUserPage>
    with AdminOnlyGuard<AddUserPage> {
  final _formKey = GlobalKey<FormState>();
  // Lazy on purpose — see QuarryFormPage's identical field for why.
  late final AdminApi _api = AdminApi(Supabase.instance.client);

  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  String _role = 'superuser';
  bool _submitting = false;
  bool _obscurePassword = true;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _submitting) return;
    setState(() => _submitting = true);

    try {
      final result = await _api.createUser(
        quarryId: widget.quarryId,
        name: _name.text.trim(),
        phone: _phone.text.trim(),
        password: _password.text,
        role: _role,
      );
      if (!mounted) return;
      setState(() => _submitting = false);

      await showCredentialsDialog(
        context,
        title: 'User added',
        phone: result.user.phone,
        tempPassword: _password.text,
        extraWarning: result.warning,
      );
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
        appBar: AppBar(title: const Text('Add User')),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
            children: [
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                enabled: !_submitting,
                decoration: const InputDecoration(labelText: 'Name *'),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Enter a name' : null,
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                inputFormatters: const [phoneInputFormatter],
                enabled: !_submitting,
                decoration: const InputDecoration(labelText: 'Phone *'),
                validator: validateRequiredAdminPhone,
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              TextFormField(
                controller: _password,
                obscureText: _obscurePassword,
                enabled: !_submitting,
                decoration: InputDecoration(
                  labelText: 'Temporary password *',
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                  ),
                ),
                validator: validateNewPassword,
              ),
              SizedBox(height: (Dimensions.height10 * 0.6)),
              PasswordChecklist(controller: _password),
              SizedBox(height: (Dimensions.height10 * 1.6)),
              Text(
                'Role',
                style: TextStyle(
                  color: context.colors.textSecondary,
                  fontSize: (Dimensions.font16 * 0.8125),
                ),
              ),
              SizedBox(height: (Dimensions.height10 * 0.8)),
              Wrap(
                spacing: (Dimensions.width10 * 0.8),
                children: [
                  ChoiceChip(
                    label: const Text('Superuser'),
                    selected: _role == 'superuser',
                    onSelected: _submitting
                        ? null
                        : (_) => setState(() => _role = 'superuser'),
                  ),
                  ChoiceChip(
                    label: const Text('Read-only user'),
                    selected: _role == 'user',
                    onSelected: _submitting
                        ? null
                        : (_) => setState(() => _role = 'user'),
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
                    : const Text('Add User'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
