import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/quarry_time.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../../customers/model/customer.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/payment.dart';
import '../model/payment_target.dart';
import '../widgets/unpaid_load_picker_sheet.dart';

/// Record a payment received from a customer (optionally against a load),
/// styled to the Quarry Manager reference.
///
/// The customer is chosen on the form. Opened for a load ([loadId] set), the
/// customer is that load's and cannot be changed.
class PaymentFormPage extends StatefulWidget {
  const PaymentFormPage({
    super.key,
    this.customerId,
    this.loadId = '',
    this.suggestedAmount,
  }) : assert(
         loadId == '' || customerId != null,
         'A load-linked payment requires its customerId',
       );

  final String? customerId;
  final String loadId;
  final double? suggestedAmount;

  @override
  State<PaymentFormPage> createState() => _PaymentFormPageState();
}

class _PaymentFormPageState extends State<PaymentFormPage>
    with ReadOnlyFormGuard<PaymentFormPage> {
  /// The methods a received payment can use. "Credit" is not money received.
  static const _methods = receivedPaymentMethods;

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amount;
  final _reference = TextEditingController();
  final _notes = TextEditingController();
  PaymentMethod _method = PaymentMethod.cash;
  String? _customerId;
  PaymentTarget? _target;
  bool _targetLoading = false;
  String? _targetError;
  int _targetSeq = 0;
  late DateTime _paidDay;
  bool _submitting = false;

  double? _outstanding;
  bool _balanceFailed = false;
  int? _unpaidChallans;
  int _balanceSeq = 0;

  bool get _customerLocked => widget.loadId.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _customerId = widget.customerId;
    _paidDay = QuarryTime.today();
    final suggested = widget.suggestedAmount;
    _amount = TextEditingController(
      text: suggested != null && suggested > 0 ? _amountText(suggested) : '',
    );
    _loadBalance();
    _loadSuggestedTarget();
  }

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    _notes.dispose();
    super.dispose();
  }

  // ── Balance and unpaid challans ─────────────────────────────────────────

  /// Reads the chosen customer's balance and unpaid challans. Never blocks
  /// saving: a failed balance shows a retry line, a failed count is hidden.
  Future<void> _loadBalance() async {
    final customerId = _customerId;
    final seq = ++_balanceSeq;
    setState(() {
      _outstanding = null;
      _balanceFailed = false;
      _unpaidChallans = null;
    });
    if (customerId == null) return;
    final repo = RepositoryScope.read(context);

    _loadUnpaidChallans(customerId, seq);
    try {
      final row = await repo.fetchCustomerBalance(customerId);
      final value = (row?['outstanding'] as num?)?.toDouble();
      if (value == null) {
        // The server has no balance for this customer: not "zero", unknown.
        throw StateError('No balance was returned for this customer.');
      }
      if (!mounted || seq != _balanceSeq) return;
      setState(() => _outstanding = value);
    } catch (_) {
      if (!mounted || seq != _balanceSeq) return;
      setState(() => _balanceFailed = true);
    }
  }

  /// Loads still owing (credit or partial), from the server's exact summary.
  Future<void> _loadUnpaidChallans(String customerId, int seq) async {
    final repo = RepositoryScope.read(context);
    try {
      final counts = await Future.wait([
        for (final status in [PaymentStatus.credit, PaymentStatus.partial])
          repo.fetchLoadsSummary(
            customerId: customerId,
            paymentStatus: status.name,
          ),
      ]);
      final total = counts.fold<int>(
        0,
        (sum, row) => sum + ((row['total_count'] as num?)?.toInt() ?? 0),
      );
      if (!mounted || seq != _balanceSeq) return;
      setState(() => _unpaidChallans = total);
    } catch (_) {
      // The count is a hint; without it the banner just omits it.
    }
  }

  void _chooseCustomer(String? id) {
    if (id == null || id == _customerId) return;
    setState(() {
      _customerId = id;
      _target = null;
      _targetError = null;
    });
    _loadBalance();
    _loadSuggestedTarget();
  }

  /// Chooses a safe default without reading every load: no unpaid load means
  /// on-account; exactly one means that challan; multiple require an explicit
  /// choice. A load-linked form always reads and locks its exact load.
  Future<void> _loadSuggestedTarget() async {
    final customerId = _customerId;
    final seq = ++_targetSeq;
    if (customerId == null) {
      if (mounted) {
        setState(() {
          _target = null;
          _targetLoading = false;
          _targetError = null;
        });
      }
      return;
    }
    setState(() {
      _targetLoading = true;
      _targetError = null;
    });
    final repo = RepositoryScope.read(context);
    try {
      if (_customerLocked) {
        final load = await repo.fetchLoad(widget.loadId);
        if (load == null || load.customerId != customerId) {
          throw StateError('This load is no longer available.');
        }
        if (!mounted || seq != _targetSeq) return;
        setState(() {
          _target = PaymentTarget.forLoad(load);
          _targetLoading = false;
        });
        return;
      }

      // limit 1 returns at most two rows (one plus the sentinel).
      final rows = await repo.fetchUnpaidLoadsPage(
        customerId: customerId,
        offset: 0,
        limit: 1,
      );
      if (!mounted || seq != _targetSeq) return;
      final suggested = switch (rows.length) {
        0 => const PaymentTarget.onAccount(),
        1 => PaymentTarget.forLoad(rows.single),
        _ => null,
      };
      setState(() {
        _target = suggested;
        _targetLoading = false;
      });
      if (suggested?.load != null && _amount.text.trim().isEmpty) {
        _amount.text = _amountText(suggested!.remaining);
      }
    } catch (error) {
      if (!mounted || seq != _targetSeq) return;
      setState(() {
        _target = null;
        _targetLoading = false;
        _targetError = friendlyErrorMessage(error);
      });
    }
  }

  Future<void> _pickTarget() async {
    final customerId = _customerId;
    if (customerId == null || _targetLoading || _customerLocked) return;
    final picked = await showUnpaidLoadPicker(
      context,
      repository: RepositoryScope.read(context),
      customerId: customerId,
      currentLoadId: _target?.loadId ?? '',
      currentOnAccount: _target?.isOnAccount == true,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _target = picked;
      _targetError = null;
    });
    if (!picked.isOnAccount) {
      _amount.text = _amountText(picked.remaining);
    }
  }

  // ── Save ────────────────────────────────────────────────────────────────

  static double? _parseAmount(String text) =>
      double.tryParse(text.trim().replaceAll(',', ''));

  static String _amountText(double value) {
    final fixed = value.toStringAsFixed(2);
    return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  static String? _validateAmount(String? value) {
    final text = (value ?? '').trim().replaceAll(',', '');
    final amount = double.tryParse(text);
    if (amount == null || amount <= 0) return 'Enter an amount';
    if (!RegExp(r'^\d{1,12}(?:\.\d{1,2})?$').hasMatch(text)) {
      return 'Use up to 2 decimal places';
    }
    return null;
  }

  String? _validateAmountForTarget(String? value) {
    final basic = _validateAmount(value);
    if (basic != null) return basic;
    final target = _target;
    final amount = _parseAmount(value ?? '')!;
    if (target != null &&
        !target.isOnAccount &&
        amount > target.remaining + 0.005) {
      return 'Exceeds challan due ${Fmt.moneyExact(target.remaining)}';
    }
    return null;
  }

  /// Today keeps the real instant. An earlier selected quarry date is stored
  /// at noon IST, independent of the phone's timezone.
  DateTime _paidAt() => _paidDay == QuarryTime.today()
      ? DateTime.now().toUtc()
      : QuarryTime.noonUtc(_paidDay);

  Future<void> _save() async {
    if (_submitting || !_formKey.currentState!.validate()) return;
    final customerId = _customerId;
    if (customerId == null) return;
    final target = _target;
    if (target == null) {
      setState(() => _targetError = 'Choose a challan or On account');
      return;
    }
    setState(() => _submitting = true);

    final repo = RepositoryScope.read(context);
    try {
      await repo.recordPayment(
        Payment(
          id: repo.newId(),
          customerId: customerId,
          loadId: target.loadId,
          amount: _parseAmount(_amount.text) ?? 0,
          method: _method,
          reference: _reference.text.trim(),
          notes: _notes.text.trim(),
          paidAt: _paidAt(),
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

  Future<void> _pickDate() async {
    final today = QuarryTime.today();
    final picked = await showDatePicker(
      context: context,
      initialDate: _paidDay,
      firstDate: DateTime(2020),
      lastDate: today,
    );
    if (picked == null || !mounted) return;
    setState(() => _paidDay = DateTime(picked.year, picked.month, picked.day));
  }

  // ── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final repo = RepositoryScope.of(context);
    final customers = repo.customers.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        backgroundColor: colors.background,
        appBar: SlateAppBar(
          title: 'Record Payment',
          toolbarHeight: dimensions.touchHeight(56),
          actions: [
            TextButton(
              key: const ValueKey('payment-form-save-action'),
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
              _label('Customer'),
              _customerField(context, customers),
              if (_customerId != null) ...[
                SizedBox(height: dimensions.height(8)),
                _dueBanner(context),
                _gap(),
                _label('Apply payment to'),
                _targetField(context),
              ],
              _gap(),
              _label('Amount received (₹)'),
              _field(
                key: const ValueKey('payment-form-amount'),
                controller: _amount,
                hint: '0',
                autofocus: widget.suggestedAmount == null,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                formatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                ],
                textStyle: TextStyle(
                  color: AppColors.ok,
                  fontSize: dimensions.font(18),
                  fontWeight: FontWeight.w800,
                ),
                validator: _validateAmountForTarget,
              ),
              _gap(),
              _label('Payment mode'),
              _methodSelector(context),
              _gap(),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [_label('Date'), _dateField(context)],
                    ),
                  ),
                  SizedBox(width: dimensions.width(12)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _label('Reference no.'),
                        _field(
                          key: const ValueKey('payment-form-reference'),
                          controller: _reference,
                          hint: 'UPI / cheque no.',
                          capitalization: TextCapitalization.characters,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              _gap(),
              _label('Notes (optional)'),
              _field(
                key: const ValueKey('payment-form-notes'),
                controller: _notes,
                hint: 'e.g. Part payment against #CH-2048',
                capitalization: TextCapitalization.sentences,
                multiline: true,
              ),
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

  OutlineInputBorder _border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(context.dimensions.scale(10)),
        borderSide: BorderSide(color: color, width: width),
      );

  InputDecoration _decoration({String? hint, Widget? suffix}) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return InputDecoration(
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
      suffixIcon: suffix,
      border: _border(colors.textTertiary),
      enabledBorder: _border(colors.textTertiary),
      disabledBorder: _border(colors.border),
      focusedBorder: _border(AppColors.primary, 1.5),
      errorBorder: _border(AppColors.error),
      focusedErrorBorder: _border(AppColors.error, 1.5),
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
    TextStyle? textStyle,
    bool multiline = false,
    bool autofocus = false,
  }) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return TextFormField(
      key: key,
      controller: controller,
      enabled: !_submitting,
      autofocus: autofocus,
      keyboardType: multiline ? TextInputType.multiline : keyboardType,
      textCapitalization: capitalization,
      textInputAction: multiline
          ? TextInputAction.newline
          : TextInputAction.next,
      inputFormatters: formatters,
      validator: validator,
      minLines: multiline ? 2 : 1,
      maxLines: multiline ? 4 : 1,
      style:
          textStyle ??
          TextStyle(
            color: colors.textPrimary,
            fontSize: dimensions.font(14.5),
            fontWeight: FontWeight.w500,
          ),
      decoration: _decoration(hint: hint),
    );
  }

  Widget _customerField(BuildContext context, List<Customer> customers) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final selected = _customerId;
    // A customer the list does not know (removed, or not loaded) still shows.
    final known = selected == null || customers.any((c) => c.id == selected);
    final enabled = !_submitting && !_customerLocked && customers.isNotEmpty;

    return DropdownButtonFormField<String>(
      key: const ValueKey('payment-form-customer'),
      initialValue: selected,
      isExpanded: true,
      icon: Icon(
        Icons.keyboard_arrow_down_rounded,
        color: colors.textSecondary,
        size: dimensions.scale(22),
      ),
      style: TextStyle(
        color: colors.textPrimary,
        fontSize: dimensions.font(14.5),
        fontWeight: FontWeight.w500,
      ),
      decoration: _decoration(
        hint: customers.isEmpty ? 'Add a customer first' : 'Choose a customer',
      ),
      items: [
        if (!known)
          DropdownMenuItem(value: selected, child: const Text('Customer')),
        for (final c in customers)
          DropdownMenuItem(
            value: c.id,
            child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: enabled ? _chooseCustomer : null,
      validator: (v) => v == null ? 'Choose a customer' : null,
    );
  }

  /// "Current Due: ₹23,760 · 2 unpaid challans", red while the customer
  /// owes, green when they are settled or in advance.
  Widget _dueBanner(BuildContext context) {
    final dimensions = context.dimensions;
    final textSize = dimensions.font(12.5);

    if (_balanceFailed) {
      return _bannerBox(
        context,
        background: AppColors.errorContainer,
        child: InkWell(
          onTap: _loadBalance,
          child: Text(
            "Couldn't load balance. Tap to retry",
            style: TextStyle(
              color: AppColors.error,
              fontSize: textSize,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
    }

    final outstanding = _outstanding;
    final owing = outstanding != null && outstanding > 0.5;
    final advance = outstanding != null && outstanding < -0.5;
    final background = outstanding == null
        ? context.colors.surfaceLight
        : (owing ? AppColors.errorContainer : AppColors.successContainer);
    final foreground = outstanding == null
        ? context.colors.textSecondary
        : (owing ? AppColors.error : AppColors.success);
    final left = outstanding == null
        ? 'Current Due: —'
        : advance
        ? 'Advance: ${Fmt.moneyExact(-outstanding)}'
        : 'Current Due: ${Fmt.moneyExact(owing ? outstanding : 0)}';
    final count = _unpaidChallans;
    final right = count == null
        ? null
        : count == 0
        ? 'No unpaid challans'
        : '$count unpaid challan${count == 1 ? '' : 's'}';

    return _bannerBox(
      context,
      background: background,
      child: Row(
        children: [
          Expanded(
            child: Text(
              left,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: foreground,
                fontSize: textSize,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (right != null)
            Text(
              right,
              style: TextStyle(
                color: foreground,
                fontSize: textSize,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }

  Widget _bannerBox(
    BuildContext context, {
    required Color background,
    required Widget child,
  }) {
    final dimensions = context.dimensions;
    return Container(
      key: const ValueKey('payment-form-due-banner'),
      width: double.infinity,
      padding: dimensions.insets(left: 12, top: 8, right: 12, bottom: 8),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(dimensions.scale(8)),
      ),
      child: child,
    );
  }

  Widget _targetField(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final target = _target;
    final load = target?.load;

    final String title;
    final String? subtitle;
    if (_targetLoading) {
      title = 'Loading unpaid challans…';
      subtitle = null;
    } else if (target == null) {
      title = 'Choose challan or On account';
      subtitle = _targetError;
    } else if (target.isOnAccount) {
      title = 'On account / Advance';
      subtitle = 'Does not change any load status';
    } else {
      final number = load!.challanNumber.startsWith('#')
          ? load.challanNumber
          : '#${load.challanNumber}';
      title = '$number · Due ${Fmt.moneyExact(target.remaining)}';
      subtitle = load.productName;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          key: const ValueKey('payment-form-target'),
          borderRadius: BorderRadius.circular(dimensions.scale(10)),
          onTap: _submitting || _customerLocked ? null : _pickTarget,
          child: InputDecorator(
            decoration:
                _decoration(
                  suffix: _targetLoading
                      ? Padding(
                          padding: EdgeInsets.all(dimensions.scale(14)),
                          child: SizedBox(
                            width: dimensions.scale(18),
                            height: dimensions.scale(18),
                            child: const CircularProgressIndicator(
                              strokeWidth: 2,
                            ),
                          ),
                        )
                      : _customerLocked
                      ? Icon(
                          Icons.lock_outline_rounded,
                          color: colors.textSecondary,
                        )
                      : Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: colors.textSecondary,
                        ),
                ).copyWith(
                  errorText: target == null && !_targetLoading
                      ? _targetError
                      : null,
                ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: target == null
                        ? colors.textTertiary
                        : colors.textPrimary,
                    fontSize: dimensions.font(14.5),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (subtitle != null &&
                    !(target == null && !_targetLoading)) ...[
                  SizedBox(height: dimensions.height(3)),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: target?.isOnAccount == true
                          ? AppColors.warning
                          : colors.textSecondary,
                      fontSize: dimensions.font(11.5),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _methodSelector(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Row(
      children: [
        for (var i = 0; i < _methods.length; i++) ...[
          if (i > 0) SizedBox(width: dimensions.width(8)),
          Expanded(
            child: Builder(
              builder: (context) {
                final method = _methods[i];
                final selected = method == _method;
                final shape = RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(dimensions.scale(10)),
                  side: BorderSide(
                    color: selected ? AppColors.primary : colors.textTertiary,
                  ),
                );
                return Semantics(
                  selected: selected,
                  button: true,
                  child: Material(
                    key: ValueKey('payment-mode-${method.name}'),
                    color: selected ? AppColors.primary : colors.card,
                    shape: shape,
                    child: InkWell(
                      customBorder: shape,
                      onTap: _submitting
                          ? null
                          : () => setState(() => _method = method),
                      child: SizedBox(
                        height: dimensions.touchHeight(48),
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              method.shortLabel,
                              style: TextStyle(
                                color: selected
                                    ? Colors.white
                                    : colors.textPrimary,
                                fontSize: dimensions.font(14),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _dateField(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return InkWell(
      key: const ValueKey('payment-form-date'),
      borderRadius: BorderRadius.circular(dimensions.scale(10)),
      onTap: _submitting ? null : _pickDate,
      child: InputDecorator(
        decoration: _decoration(),
        child: Text(
          Fmt.date(_paidDay),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: dimensions.font(14.5),
            fontWeight: FontWeight.w500,
          ),
        ),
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
            key: const ValueKey('payment-form-submit'),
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
                : const Text('Save Payment'),
          ),
        ),
      ),
    );
  }
}
