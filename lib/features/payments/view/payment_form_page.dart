import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/enums/enums.dart';
import '../model/payment.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';

/// Record a payment received from a customer (optionally against a load).
class PaymentFormPage extends StatefulWidget {
  const PaymentFormPage({
    super.key,
    required this.customerId,
    this.loadId = '',
    this.suggestedAmount,
  });

  final String customerId;
  final String loadId;
  final double? suggestedAmount;

  @override
  State<PaymentFormPage> createState() => _PaymentFormPageState();
}

class _PaymentFormPageState extends State<PaymentFormPage>
    with ReadOnlyFormGuard<PaymentFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amount;
  final _reference = TextEditingController();
  final _notes = TextEditingController();
  PaymentMethod _method = PaymentMethod.cash;
  final DateTime _paidAt = DateTime.now();
  bool _submitting = false;

  /// The customer's outstanding balance, read from the server
  /// (`v_customer_balances`). Null until it arrives or if it could not be
  /// read; [_balanceFailed] tells those two apart. Nothing in this form
  /// depends on it: saving only needs an amount above zero.
  double? _outstanding;
  bool _balanceFailed = false;

  /// Bumped by every [_loadBalance]; a reply whose number is no longer the
  /// latest (a retry started meanwhile) is discarded.
  int _balanceSeq = 0;

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController(
      text: widget.suggestedAmount != null && widget.suggestedAmount! > 0
          ? widget.suggestedAmount!.toStringAsFixed(0)
          : '',
    );
    _loadBalance();
  }

  /// Reads the balance. Shows the loading placeholder until it lands, and the
  /// "Couldn't load balance" retry line if it fails. Never blocks saving.
  Future<void> _loadBalance() async {
    final seq = ++_balanceSeq;
    final repo = RepositoryScope.read(context);
    try {
      final row = await repo.fetchCustomerBalance(widget.customerId);
      final value = (row?['outstanding'] as num?)?.toDouble();
      if (value == null) {
        // The server has no balance for this customer: not "zero", unknown.
        throw StateError('No balance was returned for this customer.');
      }
      if (!mounted || seq != _balanceSeq) return;
      setState(() {
        _outstanding = value;
        _balanceFailed = false;
      });
    } catch (_) {
      if (!mounted || seq != _balanceSeq) return;
      setState(() {
        _outstanding = null;
        _balanceFailed = true;
      });
    }
  }

  void _retryBalance() {
    setState(() {
      _outstanding = null;
      _balanceFailed = false;
    });
    _loadBalance();
  }

  /// The "Outstanding: ..." line: a dash while loading, the amount once it is
  /// known, or a tappable "Couldn't load balance" if the read failed.
  Widget _balanceLine(AppThemeColors colors) {
    final fontSize = Dimensions.font16 * 0.8125;
    if (_balanceFailed) {
      return InkWell(
        onTap: _retryBalance,
        child: Text(
          "Couldn't load balance. Tap to retry",
          style: TextStyle(color: AppColors.warn, fontSize: fontSize),
        ),
      );
    }
    final outstanding = _outstanding;
    if (outstanding == null) {
      return Text(
        'Outstanding: —',
        style: TextStyle(color: colors.textSecondary, fontSize: fontSize),
      );
    }
    return Text(
      'Outstanding: ${Fmt.money(outstanding)}',
      style: TextStyle(
        color: outstanding > 0.5 ? AppColors.warn : AppColors.ok,
        fontSize: fontSize,
      ),
    );
  }

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _submitting) return;
    setState(() => _submitting = true);

    final repo = RepositoryScope.read(context);
    try {
      await repo.recordPayment(
        Payment(
          id: repo.newId(),
          customerId: widget.customerId,
          loadId: widget.loadId,
          amount: double.tryParse(_amount.text.trim()) ?? 0,
          method: _method,
          reference: _reference.text.trim(),
          notes: _notes.text.trim(),
          paidAt: _paidAt,
        ),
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
    final repo = RepositoryScope.of(context);
    final customer = repo.customerById(widget.customerId);
    final colors = context.colors;

    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        appBar: AppBar(title: const Text('Record Payment')),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
            children: [
              if (customer != null)
                Container(
                  padding: EdgeInsets.all((Dimensions.width10 * 1.4)),
                  decoration: BoxDecoration(
                    color: colors.surfaceLight,
                    borderRadius: BorderRadius.circular(
                      (Dimensions.radius15 * 0.8),
                    ),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              customer.name,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: colors.textPrimary,
                              ),
                            ),
                            _balanceLine(colors),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              SizedBox(height: (Dimensions.height10 * 1.6)),
              TextFormField(
                controller: _amount,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Amount received *',
                  prefixText: '₹ ',
                ),
                validator: (v) {
                  final n = double.tryParse((v ?? '').trim());
                  if (n == null || n <= 0) return 'Enter an amount';
                  return null;
                },
              ),
              SizedBox(height: (Dimensions.height10 * 1.6)),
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
              SizedBox(height: (Dimensions.height10 * 1.6)),
              TextFormField(
                controller: _reference,
                decoration: const InputDecoration(
                  labelText: 'Reference (cheque/UPI/bank ref)',
                ),
              ),
              SizedBox(height: (Dimensions.height10 * 1.4)),
              TextFormField(
                controller: _notes,
                decoration: const InputDecoration(
                  labelText: 'Notes (optional)',
                ),
                maxLines: 2,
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
                    : const Text('Save Payment'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
