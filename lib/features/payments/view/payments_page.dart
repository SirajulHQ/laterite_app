import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/paged_list_controller.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_controller.dart';
import '../../loading/controller/repository_provider.dart';
import '../../customers/model/customer.dart';
import '../../customers/view/customer_detail_page.dart';
import '../model/payment.dart';
import '../model/payments_filters.dart';
import 'payment_form_page.dart';

/// Paginated, server-filtered list of every payment received.
///
/// Pages of [kPageSize] payments are fetched from the server newest-first
/// (paid_at desc, id desc) and every filter — date range, customer, method,
/// text search — is applied server-side, so a filter describes all payments
/// rather than the ones already scrolled past.
///
/// The "Total collected" card is read from `payments_summary()` with exactly
/// the same filters, never by adding up the loaded rows: at any scroll
/// position it is the true total for what the user is looking at. After any
/// write (record / delete) the list reloads from the top and the summary is
/// re-read, both only once the server has confirmed the change.
class PaymentsPage extends StatefulWidget {
  const PaymentsPage({super.key});

  @override
  State<PaymentsPage> createState() => _PaymentsPageState();
}

class _PaymentsPageState extends State<PaymentsPage> {
  late PagedListController<Payment> _controller;
  PaymentsFilters _filters = const PaymentsFilters();
  final _scrollController = ScrollController();

  bool _controllerInitialised = false;

  /// `{total_amount, total_count}` from the server for the active filters.
  Map<String, dynamic>? _summary;
  String? _summaryError;

  /// Debounce for the search field: a reload per keystroke would also mean a
  /// summary round-trip per keystroke. (The controller itself makes the latest
  /// request win, so a fast typist cannot be left on an earlier query's rows.)
  Timer? _searchDebounce;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Build the controller once — the fetch fn captures the repo reference
    // so it always uses the current session.
    if (!_controllerInitialised) {
      _controllerInitialised = true;
      _controller = _buildController();
      _controller.loadFirst();
      _loadSummary();
    }
  }

  PagedListController<Payment> _buildController() {
    final repo = RepositoryScope.read(context);
    return PagedListController<Payment>(
      idOf: (p) => p.id,
      fetch: ({required int offset, required int limit}) {
        final f = _filters;
        // Customer-name search is resolved to ids inside the repository (it
        // owns the full-load customer list) and the same resolution feeds the
        // summary, so list and total cannot drift apart.
        return repo.fetchPaymentsPage(
          offset: offset,
          limit: limit,
          customerId: f.customerId,
          method: f.method?.name,
          dateFrom: f.dateRange?.start,
          dateTo: f.dateRange?.end,
          searchQuery: f.searchQuery.trim().isEmpty
              ? null
              : f.searchQuery.trim(),
        );
      },
    );
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Reads the server total for the current filters. Returns the error if the
  /// read failed (null on success or if the reply was no longer wanted), so a
  /// caller can decide whether to tell the user.
  ///
  /// With [keepOnError] a failure leaves the total already on screen alone
  /// instead of replacing it with "Total unavailable": right for a pull-to-
  /// refresh of the same filters, wrong after a filter change (the old total
  /// then belongs to different filters).
  Future<Object?> _loadSummary({bool keepOnError = false}) async {
    final f = _filters;
    final repo = RepositoryScope.read(context);
    try {
      final row = await repo.fetchPaymentsSummary(
        customerId: f.customerId,
        method: f.method?.name,
        dateFrom: f.dateRange?.start,
        dateTo: f.dateRange?.end,
        searchQuery: f.searchQuery.trim().isEmpty ? null : f.searchQuery.trim(),
      );
      if (!mounted) return null;
      // Ignore a reply that belongs to a filter set the user has already moved
      // on from, otherwise a slow response could overwrite a newer total.
      if (f != _filters) return null;
      setState(() {
        _summary = row;
        _summaryError = null;
      });
      return null;
    } catch (error) {
      if (!mounted) return null;
      if (f != _filters) return null;
      if (!keepOnError) {
        setState(() {
          _summary = null;
          _summaryError = friendlyErrorMessage(error);
        });
      }
      return error;
    }
  }

  void _applyFilters(PaymentsFilters filters) {
    if (filters == _filters) return;
    setState(() => _filters = filters);
    _controller.loadFirst();
    _loadSummary();
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      _applyFilters(_filters.copyWith(searchQuery: value));
    });
  }

  /// Reloads list and total from the server. Called after a confirmed write.
  Future<void> _reloadAll() async {
    await _controller.loadFirst();
    await _loadSummary();
  }

  /// Pull-to-refresh. Keeps the list and the total on a failure and shows ONE
  /// toast: if the list fails there is no point reading the total as well.
  Future<void> _refresh() async {
    try {
      await _controller.refresh();
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
      return;
    }
    final summaryError = await _loadSummary(keepOnError: true);
    if (summaryError != null && mounted) {
      ToastificationHelper.showError(
        context,
        friendlyErrorMessage(summaryError),
      );
    }
  }

  /// Lets the user pick a customer, then opens the payment form for them.
  /// A payment always belongs to a customer, so we choose one first.
  Future<void> _addPayment(BuildContext context) async {
    final repo = RepositoryScope.of(context);
    final customers = repo.customers.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    if (customers.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Add a customer first')));
      return;
    }

    final customerId = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          maxChildSize: 0.9,
          builder: (_, scrollController) {
            // A new sheet state per opening: the balances are read again
            // every time, never remembered from an earlier opening.
            return _CustomerPickerSheet(
              repository: repo,
              customers: customers,
              scrollController: scrollController,
              onPicked: (id) => Navigator.pop(sheetCtx, id),
            );
          },
        );
      },
    );

    if (customerId != null && context.mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PaymentFormPage(customerId: customerId),
        ),
      );
      // The form writes through the repository, which only updates in-memory
      // state after the server accepts the payment; reloading here picks up
      // whatever was actually persisted.
      await _reloadAll();
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Payments'),
        actions: [
          IconButton(
            tooltip: 'Filter',
            icon: Badge(
              isLabelVisible: !_filters.isEmpty,
              child: const Icon(Icons.filter_list_outlined),
            ),
            onPressed: () => _openFilterSheet(context, repo),
          ),
        ],
      ),
      floatingActionButton: canWrite
          ? FloatingActionButton.extended(
              heroTag: 'fab_add_payment',
              onPressed: () => _addPayment(context),
              icon: const Icon(Icons.add),
              label: const Text('Payment'),
            )
          : null,
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => _buildBody(context, canWrite),
      ),
    );
  }

  Widget _buildBody(BuildContext context, bool canWrite) {
    return Column(
      children: [
        // Search field.
        Padding(
          padding: EdgeInsets.fromLTRB(
            (Dimensions.width10 * 1.6),
            (Dimensions.height10 * 0.8),
            (Dimensions.width10 * 1.6),
            (Dimensions.height10 * 0.4),
          ),
          child: TextField(
            decoration: const InputDecoration(
              hintText: 'Search customer, note',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: _onSearchChanged,
          ),
        ),

        // Active filter chips — only shown when at least one is active.
        if (!_filters.isEmpty)
          _ActiveFilterRow(
            filters: _filters,
            repository: RepositoryScope.read(context),
            onClear: (updated) => _applyFilters(updated),
            onClearAll: () => _applyFilters(const PaymentsFilters()),
          ),

        // Total collected — straight from the server for these filters.
        _SummaryCard(summary: _summary, error: _summaryError),

        Expanded(child: _buildList(context, canWrite)),
      ],
    );
  }

  Widget _buildList(BuildContext context, bool canWrite) {
    final c = _controller;

    // First load — full-screen loading indicator.
    if (c.isLoadingFirst) {
      return const Center(child: CircularProgressIndicator());
    }

    // First load failed — error with retry, and pullable like everything else.
    if (c.items.isEmpty && c.error != null) {
      return RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(height: (Dimensions.height10 * 4)),
            EmptyState(
              icon: Icons.error_outline,
              title: 'Could not load',
              message: c.error,
              action: ElevatedButton(
                onPressed: c.retry,
                child: const Text('Retry'),
              ),
            ),
          ],
        ),
      );
    }

    // Empty (no items, no error).
    if (c.items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            EmptyState(
              icon: Icons.payments_outlined,
              title: _filters.isEmpty
                  ? 'No payments yet'
                  : 'No matching payments',
              message: _filters.isEmpty
                  ? 'Payments collected on loads appear here.'
                  : 'Adjust filters to see other payments.',
            ),
          ],
        ),
      );
    }

    // The main list: items + the bottom row (loading / retry / end of list).
    final itemCount = c.items.length + 1;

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
        child: ListView.separated(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            (Dimensions.width10 * 1.6),
            (Dimensions.height10 * 0.4),
            (Dimensions.width10 * 1.6),
            (Dimensions.height10 * 2.4),
          ),
          itemCount: itemCount,
          separatorBuilder: (_, _) => SizedBox(height: Dimensions.height10),
          itemBuilder: (_, i) {
            if (i < c.items.length) {
              return _PaymentListTile(
                payment: c.items[i],
                canWrite: canWrite,
                onDeleted: _reloadAll,
                onReturned: () async {
                  if (mounted) await _reloadAll();
                },
              );
            }
            return _BottomRow(controller: c);
          },
        ),
      ),
    );
  }

  Future<void> _openFilterSheet(
    BuildContext context,
    QuarryRepository repo,
  ) async {
    final result = await showModalBottomSheet<PaymentsFilters>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _PaymentsFilterSheet(current: _filters, repository: repo),
    );
    if (result != null) _applyFilters(result);
  }
}

// ── Total collected card ─────────────────────────────────────────────────────

/// The screen's one aggregate figure. [summary] is the server's
/// `{total_amount, total_count}` for the active filters; null means it has not
/// arrived yet (or failed), and the card says so rather than showing a sum of
/// the loaded rows, which would be a different number.
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.summary, required this.error});

  final Map<String, dynamic>? summary;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final amount = (summary?['total_amount'] as num?)?.toDouble();
    final count = (summary?['total_count'] as num?)?.toInt();

    return Padding(
      padding: EdgeInsets.fromLTRB(
        (Dimensions.width10 * 1.6),
        (Dimensions.height10 * 0.6),
        (Dimensions.width10 * 1.6),
        (Dimensions.height10 * 0.6),
      ),
      child: SectionCard(
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Total collected',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.8125),
                    ),
                  ),
                  Text(
                    amount == null ? '—' : Fmt.money(amount),
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: (Dimensions.font16 * 1.375),
                      color: AppColors.ok,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              error != null
                  ? 'Total unavailable'
                  : (count == null ? '…' : '$count payments'),
              style: TextStyle(
                color: colors.textTertiary,
                fontSize: (Dimensions.font16 * 0.78125),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Customer picker ──────────────────────────────────────────────────────────

/// The "Payment from which customer?" sheet. It opens at once with every
/// customer's name (masters are always in memory); each row's outstanding
/// balance fills in when the server's `v_customer_balances` answers, matched to
/// the customer by id. If that read fails the rows keep a dash and choosing a
/// customer still works: the balance is information, not a requirement.
///
/// The read happens when the sheet is built, so every opening asks the server
/// afresh and shows what a payment recorded a moment ago left behind.
class _CustomerPickerSheet extends StatefulWidget {
  const _CustomerPickerSheet({
    required this.repository,
    required this.customers,
    required this.scrollController,
    required this.onPicked,
  });

  final QuarryRepository repository;
  final List<Customer> customers;
  final ScrollController scrollController;
  final ValueChanged<String> onPicked;

  @override
  State<_CustomerPickerSheet> createState() => _CustomerPickerSheetState();
}

class _CustomerPickerSheetState extends State<_CustomerPickerSheet> {
  /// Outstanding balance by customer id. Null until the read lands, and left
  /// null if it fails; both show a dash.
  Map<String, double>? _outstanding;

  @override
  void initState() {
    super.initState();
    _loadBalances();
  }

  Future<void> _loadBalances() async {
    try {
      final rows = await widget.repository.fetchCustomerBalances();
      final byId = <String, double>{
        for (final row in rows)
          if (row['customer_id'] is String && row['outstanding'] is num)
            row['customer_id'] as String: (row['outstanding'] as num)
                .toDouble(),
      };
      if (!mounted) return;
      setState(() => _outstanding = byId);
    } catch (_) {
      // Dashes stay; picking a customer is not blocked by a missing balance.
    }
  }

  @override
  Widget build(BuildContext context) {
    final customers = widget.customers;
    return Column(
      children: [
        SizedBox(height: Dimensions.height10),
        Padding(
          padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
          child: Text(
            'Payment from which customer?',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: (Dimensions.font16 * 0.9375),
              color: context.colors.textPrimary,
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            controller: widget.scrollController,
            itemCount: customers.length,
            itemBuilder: (_, i) {
              final c = customers[i];
              final outstanding = _outstanding?[c.id];
              return ListTile(
                leading: InitialsAvatar(name: c.name),
                title: Text(c.name),
                subtitle: Text(
                  'Outstanding: '
                  '${outstanding == null ? '—' : Fmt.money(outstanding)}',
                ),
                onTap: () => widget.onPicked(c.id),
              );
            },
          ),
        ),
      ],
    );
  }
}

// ── Payment row ──────────────────────────────────────────────────────────────

class _PaymentListTile extends StatelessWidget {
  const _PaymentListTile({
    required this.payment,
    required this.canWrite,
    required this.onDeleted,
    required this.onReturned,
  });

  final Payment payment;
  final bool canWrite;

  /// Called when the customer screen this tile opens is popped. That screen
  /// can record payments and loads, so the list and total are reloaded from
  /// the top rather than left showing what was true before it opened.
  final Future<void> Function() onReturned;

  /// Called once the server has confirmed the delete, so the parent can
  /// reload the page and the total together.
  final Future<void> Function() onDeleted;

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final colors = context.colors;
    final p = payment;
    final customer = repo.customerById(p.customerId);

    final tile = InkWell(
      borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => CustomerDetailPage(customerId: p.customerId),
          ),
        );
        await onReturned();
      },
      child: SectionCard(
        padding: EdgeInsets.symmetric(
          horizontal: (Dimensions.width10 * 1.4),
          vertical: (Dimensions.height10 * 1.2),
        ),
        child: Row(
          children: [
            Container(
              width: (Dimensions.radius15 * 2.666667),
              height: (Dimensions.radius15 * 2.666667),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.ok.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(
                  (Dimensions.radius15 * 0.666667),
                ),
              ),
              child: Icon(
                Icons.south_west,
                color: AppColors.ok,
                size: Dimensions.radius20,
              ),
            ),
            SizedBox(width: (Dimensions.width10 * 1.2)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    customer?.name ?? 'Customer',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                    ),
                  ),
                  Text(
                    '${p.method.label} · ${Fmt.date(p.paidAt)}',
                    style: TextStyle(
                      color: colors.textTertiary,
                      fontSize: (Dimensions.font16 * 0.75),
                    ),
                  ),
                ],
              ),
            ),
            Text(
              Fmt.money(p.amount),
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.ok,
              ),
            ),
          ],
        ),
      ),
    );

    // A read-only session gets the plain tile with no Dismissible wrapper at
    // all — not a Dismissible whose confirmDismiss is guarded, which would
    // still let the swipe gesture play out before refusing it. Removing the
    // widget from the tree is the only way to also remove the gesture itself.
    if (!canWrite) return tile;

    return Dismissible(
      key: ValueKey(p.id),
      direction: DismissDirection.endToStart,
      // The delete happens inside confirmDismiss, and the row is never
      // actually dismissed: the list is owned by a paged controller, so the
      // row disappears when the reload comes back without it. That keeps the
      // visible list and the server in step — if the delete is refused the row
      // simply stays, and nothing was removed on the strength of a swipe.
      confirmDismiss: (_) async {
        final ok = await confirmDialog(
          context,
          title: 'Delete payment?',
          message:
              'Delete the ${Fmt.money(p.amount)} payment from '
              '${customer?.name ?? 'this customer'}? Their '
              'outstanding balance will increase accordingly. '
              '$recentlyDeletedNote',
        );
        if (ok != true) return false;
        try {
          // `repo` was captured in build, before the dialog's await — reading
          // it off `context` again here is what trips
          // use_build_context_synchronously.
          await repo.deletePayment(p.id);
          await onDeleted();
        } catch (error) {
          if (context.mounted) {
            ToastificationHelper.showError(
              context,
              friendlyErrorMessage(error),
            );
          }
        }
        return false;
      },
      background: Container(
        alignment: Alignment.centerRight,
        padding: EdgeInsets.only(right: (Dimensions.width10 * 2)),
        decoration: BoxDecoration(
          color: AppColors.warn.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
        ),
        child: const Icon(Icons.delete_outline, color: AppColors.warn),
      ),
      child: tile,
    );
  }
}

// ── Bottom row ───────────────────────────────────────────────────────────────

class _BottomRow extends StatelessWidget {
  const _BottomRow({required this.controller});

  final PagedListController<Payment> controller;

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
    // hasMore but not loading and no error — invisible spacer (scrolling
    // triggers loadMore via the NotificationListener).
    return const SizedBox.shrink();
  }
}

// ── Active filter chips ──────────────────────────────────────────────────────

class _ActiveFilterRow extends StatelessWidget {
  const _ActiveFilterRow({
    required this.filters,
    required this.repository,
    required this.onClear,
    required this.onClearAll,
  });

  final PaymentsFilters filters;
  final dynamic repository; // QuarryRepository — avoid import cycle
  final void Function(PaymentsFilters) onClear;
  final VoidCallback onClearAll;

  @override
  Widget build(BuildContext context) {
    final repo = repository;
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
    if (filters.customerId != null) {
      final name = repo.customerById(filters.customerId)?.name ?? 'Customer';
      chips.add(
        _FilterChipData(
          label: name,
          onRemove: () => onClear(filters.copyWith(clearCustomer: true)),
        ),
      );
    }
    if (filters.method != null) {
      chips.add(
        _FilterChipData(
          label: filters.method!.label,
          onRemove: () => onClear(filters.copyWith(clearMethod: true)),
        ),
      );
    }

    return SizedBox(
      height: (Dimensions.height10 * 4.0),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: (Dimensions.width10 * 1.6)),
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

class _PaymentsFilterSheet extends StatefulWidget {
  const _PaymentsFilterSheet({required this.current, required this.repository});

  final PaymentsFilters current;

  /// Typed on purpose. Held as `dynamic`, the customer dropdown below loses
  /// its element type and throws a _TypeError when the sheet is built, which
  /// shows as a blank grey sheet in a release build.
  final QuarryRepository repository;

  @override
  State<_PaymentsFilterSheet> createState() => _PaymentsFilterSheetState();
}

class _PaymentsFilterSheetState extends State<_PaymentsFilterSheet> {
  late PaymentsFilters _draft;

  @override
  void initState() {
    super.initState();
    _draft = widget.current;
  }

  @override
  Widget build(BuildContext context) {
    final repo = widget.repository;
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
                      setState(() => _draft = const PaymentsFilters()),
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

            // Customer.
            _sectionLabel(context, 'Customer'),
            SizedBox(height: (Dimensions.height10 * 0.6)),
            DropdownButtonFormField<String?>(
              initialValue: _draft.customerId,
              decoration: const InputDecoration(hintText: 'Any customer'),
              items: [
                const DropdownMenuItem(
                  value: null,
                  child: Text('Any customer'),
                ),
                ...repo.customers.map<DropdownMenuItem<String?>>(
                  (c) => DropdownMenuItem(value: c.id, child: Text(c.name)),
                ),
              ],
              onChanged: (v) => setState(
                () => _draft = _draft.copyWith(
                  customerId: v,
                  clearCustomer: v == null,
                ),
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 1.4)),

            // Method chips.
            _sectionLabel(context, 'Method'),
            SizedBox(height: (Dimensions.height10 * 0.6)),
            Wrap(
              spacing: (Dimensions.width10 * 0.8),
              children: [
                FilterChip(
                  label: const Text('Any'),
                  selected: _draft.method == null,
                  onSelected: (_) => setState(
                    () => _draft = _draft.copyWith(clearMethod: true),
                  ),
                ),
                ...PaymentMethod.values.map(
                  (m) => FilterChip(
                    label: Text(m.label),
                    selected: _draft.method == m,
                    onSelected: (v) => setState(
                      () => _draft = _draft.copyWith(
                        method: v ? m : null,
                        clearMethod: !v,
                      ),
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
