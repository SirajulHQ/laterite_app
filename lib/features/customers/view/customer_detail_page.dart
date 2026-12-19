import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/contact_launcher.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/paged_list_controller.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../model/customer.dart';
import '../model/ledger_entry.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_scope.dart';
import '../../payments/view/payment_form_page.dart';
import '../../sales/view/load_detail_page.dart';
import 'customer_form_page.dart';

/// Which slice of a customer's ledger a tab shows.
enum _LedgerTab { loads, payments, ledger }

/// Customer detail page: profile, contact actions, balance, and the ledger
/// split into Loads / Payments / Ledger tabs, styled to the reference.
class CustomerDetailPage extends StatefulWidget {
  const CustomerDetailPage({super.key, required this.customerId});

  final String customerId;

  @override
  State<CustomerDetailPage> createState() => _CustomerDetailPageState();
}

class _CustomerDetailPageState extends State<CustomerDetailPage> {
  late PagedListController<LedgerEntry> _controller;
  _LedgerTab _tab = _LedgerTab.loads;
  final _scrollController = ScrollController();
  bool _controllerInitialised = false;

  Map<String, dynamic>? _balance;
  bool _balanceError = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_controllerInitialised) {
      _controllerInitialised = true;
      _controller = _buildController();
      _controller.loadFirst();
      _loadBalance();
    }
  }

  /// The ledger type the current tab asks the server for (null = both).
  LedgerEntryType? get _tabType => switch (_tab) {
    _LedgerTab.loads => LedgerEntryType.load,
    _LedgerTab.payments => LedgerEntryType.payment,
    _LedgerTab.ledger => null,
  };

  PagedListController<LedgerEntry> _buildController() {
    final repo = RepositoryScope.read(context);
    return PagedListController<LedgerEntry>(
      idOf: (e) => e.key,
      fetch: ({required int offset, required int limit}) =>
          repo.fetchCustomerLedgerPage(
            customerId: widget.customerId,
            offset: offset,
            limit: limit,
            type: _tabType,
          ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<Object?> _loadBalance({bool keepOnError = false}) async {
    final repo = RepositoryScope.read(context);
    try {
      final row = await repo.fetchCustomerBalance(widget.customerId);
      if (!mounted) return null;
      setState(() {
        _balance = row;
        _balanceError = row == null;
      });
      return null;
    } catch (error) {
      if (!mounted) return null;
      if (!keepOnError) {
        setState(() {
          _balance = null;
          _balanceError = true;
        });
      }
      return error;
    }
  }

  /// Reloads the ledger from the top and re-reads the balance.
  Future<void> _reloadAll() async {
    await _controller.loadFirst();
    await _loadBalance();
  }

  void _selectTab(_LedgerTab tab) {
    if (tab == _tab) return;
    setState(() => _tab = tab);
    _scrollController.jumpTo(0);
    // The ledger rows differ per tab; re-read from the top for the new slice.
    _controller.loadFirst();
  }

  Future<void> _refresh() async {
    try {
      await RepositoryScope.read(context).refresh();
      await _controller.refresh();
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
      return;
    }
    final balanceError = await _loadBalance(keepOnError: true);
    if (balanceError != null && mounted) {
      ToastificationHelper.showError(
        context,
        friendlyErrorMessage(balanceError),
      );
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) await _reloadAll();
  }

  /// Opens the edit form. The form returns `'deleted'` when the customer was
  /// deleted from there, in which case this detail page closes too.
  Future<void> _openEdit(Customer customer) async {
    final result = await Navigator.push<Object?>(
      context,
      MaterialPageRoute(builder: (_) => CustomerFormPage(customer: customer)),
    );
    if (!mounted) return;
    if (result == 'deleted') {
      Navigator.pop(context);
      return;
    }
    await _reloadAll();
  }

  Future<void> _call(String phone) async {
    if (!await ContactLauncher.call(phone) && mounted) {
      ToastificationHelper.showError(context, 'Could not open the dialer.');
    }
  }

  Future<void> _whatsApp(String phone) async {
    if (!await ContactLauncher.whatsApp(phone) && mounted) {
      ToastificationHelper.showError(context, 'Could not open WhatsApp.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final customer = repo.customerById(widget.customerId);
    if (customer == null) {
      return const Scaffold(body: Center(child: Text('Customer not found')));
    }

    return Scaffold(
      appBar: SlateAppBar(
        title: customer.name,
        actions: [
          if (canWrite)
            IconButton(
              tooltip: 'Edit',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _openEdit(customer),
            ),
        ],
      ),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => _buildBody(context, customer, canWrite),
      ),
    );
  }

  Widget _buildBody(BuildContext context, Customer customer, bool canWrite) {
    final d = context.dimensions;
    final c = _controller;

    final top = <Widget>[
      _profileCard(context, customer),
      SizedBox(height: d.height(14)),
      _balanceCard(context, canWrite),
      SizedBox(height: d.height(16)),
      _tabBar(context),
      SizedBox(height: d.height(12)),
      if (_tab == _LedgerTab.ledger && c.items.isNotEmpty)
        _ledgerHeader(context),
    ];

    // While there are no rows to show, one state widget stands in for them.
    Widget? state;
    if (c.isLoadingFirst) {
      state = Padding(
        padding: EdgeInsets.symmetric(vertical: d.height(40)),
        child: const Center(child: CircularProgressIndicator()),
      );
    } else if (c.items.isEmpty && c.error != null) {
      state = EmptyState(
        icon: Icons.error_outline,
        title: 'Could not load',
        message: c.error,
        action: ElevatedButton(onPressed: c.retry, child: const Text('Retry')),
      );
    } else if (c.items.isEmpty) {
      state = _EmptyTab(
        text: switch (_tab) {
          _LedgerTab.loads => 'No loads yet.',
          _LedgerTab.payments => 'No payments yet.',
          _LedgerTab.ledger => 'No transactions yet.',
        },
      );
    }

    final rowCount = state != null ? 1 : c.items.length + 1;

    return RefreshIndicator(
      onRefresh: _refresh,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n is ScrollEndNotification &&
              n.metrics.extentAfter < d.height(200)) {
            c.loadMore();
          }
          return false;
        },
        child: ListView.builder(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            d.width(16),
            d.height(16),
            d.width(16),
            d.height(96),
          ),
          itemCount: top.length + rowCount,
          itemBuilder: (_, i) {
            if (i < top.length) return top[i];
            if (state != null) return state;
            final j = i - top.length;
            if (j < c.items.length) {
              // The last ledger row rounds the statement's bottom corners.
              final roundBottom = j == c.items.length - 1 && !c.hasMore;
              return _row(context, c.items[j], roundBottom: roundBottom);
            }
            return _BottomRow(controller: c);
          },
        ),
      ),
    );
  }

  // ── Profile ────────────────────────────────────────────────────────────

  Widget _profileCard(BuildContext context, Customer customer) {
    final d = context.dimensions;
    final colors = context.colors;
    final subtitle = [
      customer.phone,
      customer.address,
    ].where((s) => s.isNotEmpty).join(' · ');

    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              InitialsAvatar(
                name: customer.name,
                size: d.scale(52),
                background: AppColors.primary,
                foreground: Colors.white,
              ),
              SizedBox(width: d.width(14)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      customer.name,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: d.font(17),
                        color: colors.textPrimary,
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      SizedBox(height: d.height(3)),
                      Text(
                        subtitle,
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: d.font(13),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (customer.phone.isNotEmpty) ...[
            SizedBox(height: d.height(14)),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _call(customer.phone),
                    icon: Icon(Icons.call_outlined, size: d.scale(18)),
                    label: const Text('Call'),
                  ),
                ),
                SizedBox(width: d.width(12)),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _whatsApp(customer.phone),
                    icon: Icon(Icons.chat_outlined, size: d.scale(18)),
                    label: const Text('WhatsApp'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.ok,
                      side: const BorderSide(color: AppColors.ok),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ── Balance ────────────────────────────────────────────────────────────

  Widget _balanceCard(BuildContext context, bool canWrite) {
    final d = context.dimensions;
    final colors = context.colors;
    final b = _balance;
    final outstanding = (b?['outstanding'] as num?)?.toDouble();
    final billed = (b?['total_billed'] as num?)?.toDouble() ?? 0;
    final collected = (b?['total_collected'] as num?)?.toDouble() ?? 0;

    final Widget figures;
    if (b == null) {
      figures = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Outstanding balance',
            style: TextStyle(color: colors.textSecondary, fontSize: d.font(13)),
          ),
          SizedBox(height: d.height(4)),
          Text(
            '—',
            style: TextStyle(
              fontSize: d.font(24),
              fontWeight: FontWeight.w800,
              color: colors.textTertiary,
            ),
          ),
          if (_balanceError)
            Padding(
              padding: EdgeInsets.only(top: d.height(2)),
              child: Text(
                'Balance unavailable. Pull down to retry.',
                style: TextStyle(
                  color: colors.textTertiary,
                  fontSize: d.font(12),
                ),
              ),
            ),
        ],
      );
    } else {
      final overdue = (outstanding ?? 0) > 0;
      figures = Row(
        children: [
          _balCol(context, 'Total Billed', billed, colors.textPrimary),
          _vDivider(context),
          _balCol(context, 'Paid', collected, AppColors.ok),
          _vDivider(context),
          _balCol(
            context,
            'Due',
            outstanding ?? 0,
            overdue ? AppColors.warn : AppColors.ok,
          ),
        ],
      );
    }

    return _Card(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          Padding(padding: EdgeInsets.all(d.width(16)), child: figures),
          if (canWrite) ...[
            Padding(
              padding: EdgeInsets.fromLTRB(
                d.width(16),
                0,
                d.width(16),
                d.width(16),
              ),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () =>
                      _open(PaymentFormPage(customerId: widget.customerId)),
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('Receive Payment'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: AppColors.onAccent,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _balCol(
    BuildContext context,
    String label,
    double value,
    Color valueColor,
  ) {
    final d = context.dimensions;
    final colors = context.colors;
    return Expanded(
      child: Column(
        children: [
          Text(
            label,
            style: TextStyle(color: colors.textSecondary, fontSize: d.font(12)),
          ),
          SizedBox(height: d.height(4)),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              Fmt.money(value),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: d.font(16),
                color: valueColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _vDivider(BuildContext context) => Container(
    width: 1,
    height: context.dimensions.height(34),
    color: context.colors.border,
  );

  // ── Tabs ─────────────────────────────────────────────────────────────────

  Widget _tabBar(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: Row(
        children: [
          _tabButton(context, 'Loads', _LedgerTab.loads),
          _tabButton(context, 'Payments', _LedgerTab.payments),
          _tabButton(context, 'Ledger', _LedgerTab.ledger),
        ],
      ),
    );
  }

  Widget _tabButton(BuildContext context, String label, _LedgerTab tab) {
    final d = context.dimensions;
    final colors = context.colors;
    final selected = _tab == tab;
    return Expanded(
      child: InkWell(
        onTap: () => _selectTab(tab),
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.symmetric(vertical: d.height(10)),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  fontSize: d.font(14),
                  color: selected ? colors.textPrimary : colors.textSecondary,
                ),
              ),
            ),
            Container(
              height: 2,
              color: selected ? AppColors.primary : Colors.transparent,
            ),
          ],
        ),
      ),
    );
  }

  // ── Rows ───────────────────────────────────────────────────────────────

  Widget _row(BuildContext context, LedgerEntry e, {bool roundBottom = false}) {
    return switch (_tab) {
      _LedgerTab.loads => _loadCard(context, e),
      _LedgerTab.payments => _paymentCard(context, e),
      _LedgerTab.ledger => _ledgerRow(context, e, roundBottom: roundBottom),
    };
  }

  Widget _loadCard(BuildContext context, LedgerEntry e) {
    final d = context.dimensions;
    final colors = context.colors;
    final unit = MeasurementUnit.fromName(e.unit);
    final heading = [
      if (e.truckNumber.isNotEmpty) e.truckNumber,
      if (e.challanNumber.isNotEmpty) '#${e.challanNumber}',
    ].join(' · ');
    final meta = [
      Fmt.date(e.at),
      if (e.productName.isNotEmpty) e.productName,
      if (e.quantity != null) '${Fmt.qty(e.quantity!)} ${unit.shortLabel}',
    ].join(' · ');
    final due = e.paymentStatus == PaymentStatus.credit;

    return _rowCard(
      context,
      onTap: () => _open(LoadDetailPage(loadId: e.entryId)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  heading.isNotEmpty ? heading : e.productName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: d.font(14.5),
                    color: colors.textPrimary,
                  ),
                ),
              ),
              if (e.paymentStatus != null) ...[
                SizedBox(width: d.width(8)),
                PaymentStatusChip(
                  status: e.paymentStatus!,
                  referenceStyle: true,
                ),
              ],
            ],
          ),
          SizedBox(height: d.height(5)),
          Text(
            meta,
            style: TextStyle(color: colors.textSecondary, fontSize: d.font(12)),
          ),
          SizedBox(height: d.height(6)),
          Text(
            Fmt.money(e.amount),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: d.font(15),
              color: due ? AppColors.warn : colors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _paymentCard(BuildContext context, LedgerEntry e) {
    final d = context.dimensions;
    final colors = context.colors;
    // The method names the row; the free-text reference (cheque/UPI/bank ref)
    // is the instrument chip; the server-assigned receipt number is the "Ref"
    // line. Each piece shows only when there is real data for it.
    final meta = [
      Fmt.date(e.at),
      if (e.receiptNumber.isNotEmpty) 'Ref #${e.receiptNumber}',
      if (e.challanNumber.isNotEmpty) 'against #${e.challanNumber}',
    ].join(' · ');

    return _rowCard(
      context,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        e.method?.label ?? 'Payment',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: d.font(14.5),
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    if (e.reference.isNotEmpty) ...[
                      SizedBox(width: d.width(8)),
                      _InstrumentChip(text: e.reference),
                    ],
                  ],
                ),
                SizedBox(height: d.height(5)),
                Text(
                  meta,
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: d.font(12),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: d.width(10)),
          Text(
            '+ ${Fmt.money(e.amount)}',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: d.font(15),
              color: AppColors.ok,
            ),
          ),
        ],
      ),
    );
  }

  /// The statement header: Particulars · Dr/Cr · Balance.
  Widget _ledgerHeader(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    TextStyle head() => TextStyle(
      fontWeight: FontWeight.w600,
      fontSize: d.font(11.5),
      color: colors.textSecondary,
    );
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceLight,
        borderRadius: BorderRadius.vertical(top: Radius.circular(d.scale(14))),
        border: Border.all(color: colors.border),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: d.width(14),
        vertical: d.height(9),
      ),
      child: Row(
        children: [
          Expanded(flex: 5, child: Text('Particulars', style: head())),
          Expanded(
            flex: 3,
            child: Text('Dr / Cr', textAlign: TextAlign.end, style: head()),
          ),
          Expanded(
            flex: 3,
            child: Text('Balance', textAlign: TextAlign.end, style: head()),
          ),
        ],
      ),
    );
  }

  /// One statement row: particulars on the left, the signed movement in the
  /// middle (a load debits the customer in red, a payment credits in green),
  /// and the running balance after it on the right.
  Widget _ledgerRow(
    BuildContext context,
    LedgerEntry e, {
    bool roundBottom = false,
  }) {
    final d = context.dimensions;
    final colors = context.colors;
    final title = e.isLoad
        ? (e.challanNumber.isNotEmpty ? 'Challan #${e.challanNumber}' : 'Load')
        : (e.receiptNumber.isNotEmpty
              ? 'Payment #${e.receiptNumber}'
              : 'Payment');
    final subtitle =
        '${Fmt.dayMonth(e.at)} · '
        '${e.isLoad ? e.productName : (e.method?.label ?? '')}';
    final radius = roundBottom
        ? BorderRadius.vertical(bottom: Radius.circular(d.scale(14)))
        : BorderRadius.zero;

    return Material(
      color: colors.card,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: e.isLoad ? () => _open(LoadDetailPage(loadId: e.entryId)) : null,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border(
              left: BorderSide(color: colors.border),
              right: BorderSide(color: colors.border),
              bottom: BorderSide(color: colors.border),
            ),
          ),
          padding: EdgeInsets.symmetric(
            horizontal: d.width(14),
            vertical: d.height(11),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: d.font(13.5),
                        color: colors.textPrimary,
                      ),
                    ),
                    SizedBox(height: d.height(2)),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.textTertiary,
                        fontSize: d.font(11.5),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                flex: 3,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    '${e.isDebit ? '+' : '-'}${Fmt.money(e.amount)}',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: d.font(13.5),
                      color: e.isDebit ? AppColors.warn : AppColors.ok,
                    ),
                  ),
                ),
              ),
              Expanded(
                flex: 3,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    Fmt.money(e.balanceAfter),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: d.font(13.5),
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rowCard(
    BuildContext context, {
    required Widget child,
    VoidCallback? onTap,
  }) {
    final d = context.dimensions;
    final colors = context.colors;
    return Padding(
      padding: EdgeInsets.only(bottom: d.height(10)),
      child: Material(
        color: colors.card,
        borderRadius: BorderRadius.circular(d.scale(14)),
        child: InkWell(
          borderRadius: BorderRadius.circular(d.scale(14)),
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(d.scale(14)),
              border: Border.all(color: colors.border),
            ),
            padding: EdgeInsets.symmetric(
              horizontal: d.width(14),
              vertical: d.height(12),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// A plain white card used for the profile and balance blocks.
class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding});

  final Widget child;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(d.scale(16)),
        border: Border.all(color: colors.border),
      ),
      padding: padding ?? EdgeInsets.all(d.width(16)),
      child: child,
    );
  }
}

/// Small grey pill beside a payment's method, carrying the instrument
/// reference the user entered (cheque/UPI/bank ref).
class _InstrumentChip extends StatelessWidget {
  const _InstrumentChip({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: d.width(120)),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: d.width(8),
          vertical: d.height(2),
        ),
        decoration: BoxDecoration(
          color: colors.surfaceLight,
          borderRadius: BorderRadius.circular(AppRadii.full),
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: colors.textSecondary,
            fontSize: d.font(11),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _EmptyTab extends StatelessWidget {
  const _EmptyTab({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(d.scale(14)),
        border: Border.all(color: colors.border),
      ),
      padding: EdgeInsets.all(d.width(16)),
      child: Text(text, style: TextStyle(color: colors.textSecondary)),
    );
  }
}

// ── Bottom row ───────────────────────────────────────────────────────────────

class _BottomRow extends StatelessWidget {
  const _BottomRow({required this.controller});

  final PagedListController<LedgerEntry> controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c.isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (c.error != null && !c.isLoadingFirst) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: (Dimensions.height10)),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'Could not load more',
              style: TextStyle(
                color: context.colors.textSecondary,
                fontSize: (Dimensions.font16 * 0.8125),
              ),
            ),
            SizedBox(width: (Dimensions.width10)),
            TextButton(onPressed: c.retry, child: const Text('Retry')),
          ],
        ),
      );
    }
    if (!c.hasMore) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: (Dimensions.height10)),
        child: Center(
          child: Text(
            '— end of list —',
            style: TextStyle(
              color: context.colors.textTertiary,
              fontSize: (Dimensions.font16 * 0.75),
            ),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}
