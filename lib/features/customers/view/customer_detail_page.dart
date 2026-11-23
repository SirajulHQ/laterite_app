import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/data/quarry_data_source.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/paged_list_controller.dart';
import '../model/customer.dart';
import '../model/ledger_entry.dart';
import '../model/ledger_filters.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import '../../loading/view/load_form_page.dart';
import '../../payments/view/payment_form_page.dart';
import '../../sales/view/load_detail_page.dart';
import 'customer_form_page.dart';

/// Customer ledger: profile, outstanding balance, loads and payments.
///
/// Everything numeric comes from the server:
///  * the header balance, billed and collected are the customer's
///    `v_customer_balances` row (the same view the customers list reads),
///    never a sum of the rows on screen;
///  * the ledger is `customer_ledger()` (migration 0024): this customer's loads
///    and payments already merged, newest first, fetched a page at a time.
///    Each row carries the customer's running balance after it, computed over
///    the whole ledger, so it is right at any scroll position and any filter.
///
/// Anything that can change the ledger (New Load, Record Payment, a load's
/// edit/delete from its detail page, editing the customer's opening balance)
/// is opened through [_open], which reloads the ledger from the top and
/// re-reads the balance when it comes back. The repository only updates its
/// in-memory state after the server accepts a write, so the reload shows what
/// was actually persisted.
class CustomerDetailPage extends StatefulWidget {
  const CustomerDetailPage({super.key, required this.customerId});

  final String customerId;

  @override
  State<CustomerDetailPage> createState() => _CustomerDetailPageState();
}

class _CustomerDetailPageState extends State<CustomerDetailPage> {
  late PagedListController<LedgerEntry> _controller;
  LedgerFilters _filters = const LedgerFilters();
  final _scrollController = ScrollController();
  bool _controllerInitialised = false;

  /// The customer's `v_customer_balances` row; null until it arrives, or if
  /// it failed (see [_balanceError]).
  Map<String, dynamic>? _balance;
  bool _balanceError = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Build the controller once: the fetch fn captures the repository, so it
    // always uses the current session. Nothing here refetches on every
    // repository notification any more; changes are reloaded explicitly.
    if (!_controllerInitialised) {
      _controllerInitialised = true;
      _controller = _buildController();
      _controller.loadFirst();
      _loadBalance();
    }
  }

  PagedListController<LedgerEntry> _buildController() {
    final repo = RepositoryScope.read(context);
    return PagedListController<LedgerEntry>(
      idOf: (e) => e.key,
      fetch: ({required int offset, required int limit}) {
        final f = _filters;
        return repo.fetchCustomerLedgerPage(
          customerId: widget.customerId,
          offset: offset,
          limit: limit,
          type: f.type,
          dateFrom: f.dateRange?.start,
          dateTo: f.dateRange?.end,
        );
      },
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Reads this customer's balance row. Returns the error if the read failed
  /// (null on success), so a caller can decide whether to tell the user.
  ///
  /// With [keepOnError] a failure leaves the balance already on screen alone:
  /// right for a pull-to-refresh, where the old figure is still this
  /// customer's. Without it a failure shows "Balance unavailable" rather than
  /// a number that may be wrong (there is no fallback to the in-memory
  /// balance, which could differ from the server's).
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

  void _applyFilters(LedgerFilters filters) {
    if (filters == _filters) return;
    setState(() => _filters = filters);
    // Only the ledger is filtered; the header balance is the whole customer.
    _controller.loadFirst();
  }

  /// Pull-to-refresh. Also refreshes the repository's in-memory copy, which
  /// other screens (load detail, the payment form) still read.
  ///
  /// Keeps the ledger and the balance on screen on a failure and shows ONE
  /// toast: the first thing that fails ends the refresh.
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

  /// Opens [page] and reloads the ledger from the top, and the balance, when
  /// it comes back. Used for every action that can add, edit or delete a load
  /// or payment (or change the opening balance) from this screen.
  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) await _reloadAll();
  }

  Future<void> _openFilterSheet() async {
    final result = await showModalBottomSheet<LedgerFilters>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _LedgerFilterSheet(current: _filters),
    );
    if (result != null) _applyFilters(result);
  }

  Future<void> _confirmDelete(Customer customer) async {
    final repo = RepositoryScope.read(context);
    // The dialog counts the customer's loads and payments on the server (exact
    // counts, no rows transferred) and keeps Delete disabled until it knows,
    // or until the count has failed; see _DeleteCustomerDialog.
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _DeleteCustomerDialog(
        customerName: customer.name,
        countHistory: () => repo.countCustomerHistory(widget.customerId),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await repo.deleteCustomer(widget.customerId);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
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
      appBar: AppBar(
        title: const Text('Customer'),
        actions: [
          // Read-only users can still filter the ledger.
          IconButton(
            tooltip: 'Filter',
            icon: Badge(
              isLabelVisible: !_filters.isEmpty,
              child: const Icon(Icons.filter_list_outlined),
            ),
            onPressed: _openFilterSheet,
          ),
          if (canWrite) ...[
            IconButton(
              tooltip: 'Edit',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _open(CustomerFormPage(customer: customer)),
            ),
            IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _confirmDelete(customer),
            ),
          ],
        ],
      ),
      floatingActionButton: canWrite
          ? FloatingActionButton.extended(
              heroTag: 'fab_record_payment',
              onPressed: () =>
                  _open(PaymentFormPage(customerId: widget.customerId)),
              icon: const Icon(Icons.payments_outlined),
              label: const Text('Record Payment'),
            )
          : null,
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => _buildBody(context, customer, canWrite),
      ),
    );
  }

  Widget _buildBody(BuildContext context, Customer customer, bool canWrite) {
    final c = _controller;
    final colors = context.colors;

    // Everything above the ledger rows scrolls with them, as it always has.
    final top = <Widget>[
      _header(context, customer),
      SizedBox(height: (Dimensions.height10 * 1.6)),
      _balanceCard(context),
      if (canWrite) ...[
        SizedBox(height: (Dimensions.height10 * 1.6)),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () =>
                    _open(LoadFormPage(initialCustomerId: widget.customerId)),
                icon: Icon(
                  Icons.local_shipping_outlined,
                  size: (Dimensions.radius15 * 1.2),
                ),
                label: const Text('New Load'),
              ),
            ),
          ],
        ),
      ],
      SizedBox(height: (Dimensions.height10 * 1.6)),
      Text(
        'Ledger',
        style: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: (Dimensions.font16 * 0.9375),
          color: colors.textPrimary,
        ),
      ),
      SizedBox(height: (Dimensions.height10 * 0.8)),
      if (!_filters.isEmpty)
        _ActiveFilterRow(
          filters: _filters,
          onClear: _applyFilters,
          onClearAll: () => _applyFilters(const LedgerFilters()),
        ),
    ];

    // While there are no rows to show, one state widget stands in for them.
    Widget? state;
    if (c.isLoadingFirst) {
      state = Padding(
        padding: EdgeInsets.symmetric(vertical: (Dimensions.height10 * 4)),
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
      state = SectionCard(
        child: Text(
          _filters.isEmpty
              ? 'No transactions yet.'
              : 'No matching entries. Adjust filters to see other '
                    'transactions.',
          style: TextStyle(color: colors.textSecondary),
        ),
      );
    }

    final rowCount = state != null ? 1 : c.items.length + 1;

    return RefreshIndicator(
      onRefresh: _refresh,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n is ScrollEndNotification &&
              n.metrics.extentAfter < (Dimensions.height10 * 20)) {
            c.loadMore();
          }
          return false;
        },
        child: ListView.builder(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            (Dimensions.width10 * 1.6),
            (Dimensions.height10 * 1.6),
            (Dimensions.width10 * 1.6),
            (Dimensions.height10 * 9.6),
          ),
          itemCount: top.length + rowCount,
          itemBuilder: (_, i) {
            if (i < top.length) return top[i];
            if (state != null) return state;
            final j = i - top.length;
            if (j < c.items.length) return _ledgerTile(context, c.items[j]);
            return _BottomRow(controller: c);
          },
        ),
      ),
    );
  }

  Widget _header(BuildContext context, Customer c) {
    final colors = context.colors;
    return SectionCard(
      child: Row(
        children: [
          InitialsAvatar(name: c.name, size: (Dimensions.radius15 * 3.466667)),
          SizedBox(width: (Dimensions.width10 * 1.4)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.name,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: Dimensions.font16,
                    color: colors.textPrimary,
                  ),
                ),
                if (c.company.isNotEmpty)
                  Text(
                    c.company,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.8125),
                    ),
                  ),
                if (c.phone.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: (Dimensions.height10 * 0.4)),
                    child: Row(
                      children: [
                        Icon(
                          Icons.phone,
                          size: (Dimensions.radius15 * 0.933333),
                          color: colors.textTertiary,
                        ),
                        SizedBox(width: (Dimensions.width10 * 0.4)),
                        Text(
                          c.phone,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: (Dimensions.font16 * 0.8125),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (c.address.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: (Dimensions.height10 * 0.2)),
                    child: Text(
                      c.address,
                      style: TextStyle(
                        color: colors.textTertiary,
                        fontSize: (Dimensions.font16 * 0.78125),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _balanceCard(BuildContext context) {
    final colors = context.colors;
    final b = _balance;
    final outstanding = (b?['outstanding'] as num?)?.toDouble();
    final billed = (b?['total_billed'] as num?)?.toDouble();
    final collected = (b?['total_collected'] as num?)?.toDouble();
    final opening = (b?['opening_balance'] as num?)?.toDouble() ?? 0;
    final overdue = (outstanding ?? 0) > 0;

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Outstanding balance',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: (Dimensions.font16 * 0.8125),
                      ),
                    ),
                    SizedBox(height: (Dimensions.height10 * 0.4)),
                    Text(
                      outstanding == null ? '—' : Fmt.money(outstanding),
                      style: TextStyle(
                        fontSize: (Dimensions.font16 * 1.5),
                        fontWeight: FontWeight.w800,
                        color: outstanding == null
                            ? colors.textTertiary
                            : (overdue ? AppColors.warn : AppColors.ok),
                      ),
                    ),
                    if (_balanceError)
                      Text(
                        'Balance unavailable. Pull down to retry.',
                        style: TextStyle(
                          color: colors.textTertiary,
                          fontSize: (Dimensions.font16 * 0.75),
                        ),
                      ),
                  ],
                ),
              ),
              if (overdue)
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: Dimensions.width10,
                    vertical: (Dimensions.height10 * 0.6),
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.warn.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(Dimensions.radius20),
                  ),
                  child: Text(
                    'Due',
                    style: TextStyle(
                      color: AppColors.warn,
                      fontWeight: FontWeight.w600,
                      fontSize: (Dimensions.font16 * 0.75),
                    ),
                  ),
                ),
            ],
          ),
          if (b != null) ...[
            SizedBox(height: (Dimensions.height10 * 1.2)),
            Row(
              children: [
                if (opening != 0) _stat(context, 'Opening', opening),
                _stat(context, 'Billed', billed ?? 0),
                _stat(context, 'Collected', collected ?? 0),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _stat(BuildContext context, String label, double value) {
    final colors = context.colors;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: colors.textTertiary,
              fontSize: (Dimensions.font16 * 0.75),
            ),
          ),
          Text(
            Fmt.money(value),
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
              fontSize: (Dimensions.font16 * 0.875),
            ),
          ),
        ],
      ),
    );
  }

  /// The text under a row's title, after the date.
  String _detailFor(LedgerEntry e) {
    if (e.isLoad) {
      final unit = MeasurementUnit.fromName(e.unit);
      return [
        if (e.challanNumber.isNotEmpty) 'Challan ${e.challanNumber}',
        if (e.quantity != null && e.rate != null)
          '${Fmt.qty(e.quantity!)} ${unit.shortLabel} × ${Fmt.money(e.rate!)}',
      ].join(' · ');
    }
    return [
      e.reference.isEmpty ? e.notes : e.reference,
      if (e.challanNumber.isNotEmpty) 'against Challan ${e.challanNumber}',
    ].where((s) => s.isNotEmpty).join(' · ');
  }

  Widget _ledgerTile(BuildContext context, LedgerEntry e) {
    final colors = context.colors;
    final detail = _detailFor(e);
    final title = e.isLoad
        ? (e.productName.isEmpty ? 'Load' : e.productName)
        : 'Payment · ${e.method?.label ?? ''}';
    return Padding(
      padding: EdgeInsets.only(bottom: (Dimensions.height10 * 0.8)),
      child: InkWell(
        borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.8)),
        // Only loads open a detail page (edit / delete there); payments are
        // not tappable here, as before.
        onTap: e.isLoad ? () => _open(LoadDetailPage(loadId: e.entryId)) : null,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: (Dimensions.width10 * 1.4),
            vertical: (Dimensions.height10 * 1.2),
          ),
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.8)),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            children: [
              Icon(
                e.isDebit ? Icons.north_east : Icons.south_west,
                size: (Dimensions.radius15 * 1.2),
                color: e.isDebit ? AppColors.warn : AppColors.ok,
              ),
              SizedBox(width: (Dimensions.width10 * 1.2)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: colors.textPrimary,
                              fontSize: (Dimensions.font16 * 0.84375),
                            ),
                          ),
                        ),
                        if (e.paymentStatus != null) ...[
                          SizedBox(width: (Dimensions.width10 * 0.8)),
                          PaymentStatusChip(
                            status: e.paymentStatus!,
                            dense: true,
                          ),
                        ],
                      ],
                    ),
                    Text(
                      '${Fmt.date(e.at)}${detail.isNotEmpty ? ' · $detail' : ''}',
                      style: TextStyle(
                        color: colors.textTertiary,
                        fontSize: (Dimensions.font16 * 0.75),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(width: Dimensions.width10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${e.isDebit ? '+' : '-'}${Fmt.money(e.amount)}',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: e.isDebit ? colors.textPrimary : AppColors.ok,
                    ),
                  ),
                  // The customer's balance after this entry, from the server.
                  Text(
                    'Bal ${Fmt.money(e.balanceAfter)}',
                    style: TextStyle(
                      color: colors.textTertiary,
                      fontSize: (Dimensions.font16 * 0.6875),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Delete confirmation ──────────────────────────────────────────────────────

/// The "Delete customer?" confirmation. It says how many loads and payments
/// the customer has, and those numbers come from the server's exact counts.
///
///  * while counting: a small placeholder, and Delete is disabled (Cancel is
///    not), so nobody confirms on the strength of a number that is not there;
///  * counted: the sentence names the numbers;
///  * the count failed: Delete is enabled and the sentence drops the numbers.
///    It never says "0 loads" for a count it does not have.
///
/// Deleting a customer does not delete their loads or payments; they stay and
/// show no customer until the customer is restored.
class _DeleteCustomerDialog extends StatefulWidget {
  const _DeleteCustomerDialog({
    required this.customerName,
    required this.countHistory,
  });

  final String customerName;
  final Future<CustomerHistoryCounts> Function() countHistory;

  @override
  State<_DeleteCustomerDialog> createState() => _DeleteCustomerDialogState();
}

class _DeleteCustomerDialogState extends State<_DeleteCustomerDialog> {
  CustomerHistoryCounts? _counts;
  bool _countFailed = false;

  @override
  void initState() {
    super.initState();
    _count();
  }

  Future<void> _count() async {
    try {
      final counts = await widget.countHistory();
      if (!mounted) return;
      setState(() => _counts = counts);
    } catch (_) {
      if (!mounted) return;
      setState(() => _countFailed = true);
    }
  }

  bool get _counting => _counts == null && !_countFailed;

  @override
  Widget build(BuildContext context) {
    final name = widget.customerName;
    final counts = _counts;

    final Widget content;
    if (_counting) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Delete "$name"?'),
          const SizedBox(height: 12),
          const Row(
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 12),
              Expanded(child: Text('Checking their loads and payments…')),
            ],
          ),
        ],
      );
    } else if (counts != null && counts.hasHistory) {
      content = Text(
        'Delete "$name"? Their ${counts.loads} load(s) and '
        '${counts.payments} payment(s) will show no customer until '
        'restored. $recentlyDeletedNote',
      );
    } else if (counts != null) {
      content = Text('Delete "$name"? $recentlyDeletedNote');
    } else {
      // The count failed: no numbers, and nothing that reads as "none".
      content = Text(
        'Delete "$name"? Their loads and payments will show no customer '
        'until restored. $recentlyDeletedNote',
      );
    }

    return AlertDialog(
      title: const Text('Delete customer?'),
      content: content,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _counting ? null : () => Navigator.pop(context, true),
          style: TextButton.styleFrom(foregroundColor: AppColors.warn),
          child: const Text('Delete'),
        ),
      ],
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
    // hasMore but not loading and no error: scrolling triggers loadMore via
    // the NotificationListener.
    return const SizedBox.shrink();
  }
}

// ── Active filter chips ──────────────────────────────────────────────────────

class _ActiveFilterRow extends StatelessWidget {
  const _ActiveFilterRow({
    required this.filters,
    required this.onClear,
    required this.onClearAll,
  });

  final LedgerFilters filters;
  final void Function(LedgerFilters) onClear;
  final VoidCallback onClearAll;

  @override
  Widget build(BuildContext context) {
    final chips = <_FilterChipData>[];

    if (filters.dateRange != null) {
      chips.add(
        _FilterChipData(
          label:
              '${Fmt.shortDay(filters.dateRange!.start)}–${Fmt.shortDay(filters.dateRange!.end)}',
          onRemove: () => onClear(filters.copyWith(clearDateRange: true)),
        ),
      );
    }
    if (filters.type != null) {
      chips.add(
        _FilterChipData(
          label: filters.type == LedgerEntryType.load ? 'Loads' : 'Payments',
          onRemove: () => onClear(filters.copyWith(clearType: true)),
        ),
      );
    }

    return SizedBox(
      height: (Dimensions.height10 * 4.0),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          ...chips.map(
            (c) => Padding(
              padding: EdgeInsets.only(right: (Dimensions.width10 * 0.8)),
              child: InputChip(
                label: Text(c.label),
                onDeleted: c.onRemove,
                deleteIconColor: context.colors.textSecondary,
                backgroundColor: AppColors.primary.withValues(alpha: 0.1),
                labelStyle: TextStyle(
                  color: AppColors.primary,
                  fontSize: (Dimensions.font16 * 0.8125),
                ),
              ),
            ),
          ),
          if (chips.length > 1)
            TextButton(onPressed: onClearAll, child: const Text('Clear all')),
        ],
      ),
    );
  }
}

class _FilterChipData {
  _FilterChipData({required this.label, required this.onRemove});
  final String label;
  final VoidCallback onRemove;
}

// ── Filter bottom sheet ──────────────────────────────────────────────────────

class _LedgerFilterSheet extends StatefulWidget {
  const _LedgerFilterSheet({required this.current});

  final LedgerFilters current;

  @override
  State<_LedgerFilterSheet> createState() => _LedgerFilterSheetState();
}

class _LedgerFilterSheetState extends State<_LedgerFilterSheet> {
  late LedgerFilters _draft;

  @override
  void initState() {
    super.initState();
    _draft = widget.current;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          (Dimensions.width10 * 1.6),
          (Dimensions.height10 * 1.6),
          (Dimensions.width10 * 1.6),
          (Dimensions.height10 * 1.6),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              children: [
                Text(
                  'Filters',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: (Dimensions.font16 * 1.0625),
                    color: colors.textPrimary,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () =>
                      setState(() => _draft = const LedgerFilters()),
                  child: const Text('Clear all'),
                ),
              ],
            ),
            SizedBox(height: (Dimensions.height10 * 1.2)),

            // Date range.
            _sectionLabel(context, 'Date range'),
            SizedBox(height: (Dimensions.height10 * 0.6)),
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => _pickDateRange(context),
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: (Dimensions.width10 * 1.4),
                  vertical: (Dimensions.height10 * 1.0),
                ),
                decoration: BoxDecoration(
                  border: Border.all(color: colors.border),
                  borderRadius: BorderRadius.circular(10),
                  color: colors.card,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.event_outlined,
                      color: colors.textSecondary,
                      size: 18,
                    ),
                    SizedBox(width: (Dimensions.width10 * 0.8)),
                    Expanded(
                      child: Text(
                        _draft.dateRange == null
                            ? 'Any date'
                            : '${Fmt.date(_draft.dateRange!.start)} – ${Fmt.date(_draft.dateRange!.end)}',
                        style: TextStyle(
                          color: _draft.dateRange == null
                              ? colors.textTertiary
                              : colors.textPrimary,
                        ),
                      ),
                    ),
                    if (_draft.dateRange != null)
                      GestureDetector(
                        onTap: () => setState(
                          () => _draft = _draft.copyWith(clearDateRange: true),
                        ),
                        child: Icon(
                          Icons.close,
                          size: 16,
                          color: colors.textTertiary,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 1.4)),

            // Type chips.
            _sectionLabel(context, 'Show'),
            SizedBox(height: (Dimensions.height10 * 0.6)),
            Wrap(
              spacing: (Dimensions.width10 * 0.8),
              children: [
                FilterChip(
                  label: const Text('All'),
                  selected: _draft.type == null,
                  onSelected: (_) =>
                      setState(() => _draft = _draft.copyWith(clearType: true)),
                ),
                FilterChip(
                  label: const Text('Loads'),
                  selected: _draft.type == LedgerEntryType.load,
                  onSelected: (v) => setState(
                    () => _draft = _draft.copyWith(
                      type: v ? LedgerEntryType.load : null,
                      clearType: !v,
                    ),
                  ),
                ),
                FilterChip(
                  label: const Text('Payments'),
                  selected: _draft.type == LedgerEntryType.payment,
                  onSelected: (v) => setState(
                    () => _draft = _draft.copyWith(
                      type: v ? LedgerEntryType.payment : null,
                      clearType: !v,
                    ),
                  ),
                ),
              ],
            ),
            SizedBox(height: (Dimensions.height10 * 2.0)),

            // Apply button.
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context, _draft),
                child: const Text('Apply'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionLabel(BuildContext context, String label) => Text(
    label,
    style: TextStyle(
      fontWeight: FontWeight.w600,
      fontSize: (Dimensions.font16 * 0.8125),
      color: context.colors.textSecondary,
    ),
  );

  Future<void> _pickDateRange(BuildContext context) async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: now.add(const Duration(days: 1)),
      initialDateRange:
          _draft.dateRange ??
          DateTimeRange(start: now.subtract(const Duration(days: 7)), end: now),
    );
    if (picked != null) {
      setState(
        () => _draft = _draft.copyWith(
          dateRange: DateTimeRange(
            start: DateTime(
              picked.start.year,
              picked.start.month,
              picked.start.day,
            ),
            end: DateTime(picked.end.year, picked.end.month, picked.end.day),
          ),
        ),
      );
    }
  }
}
