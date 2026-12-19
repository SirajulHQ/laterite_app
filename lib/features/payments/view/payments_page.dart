import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/quarry_time.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/paged_list_controller.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_repository.dart';
import '../../loading/controller/repository_scope.dart';
import '../../customers/view/customer_detail_page.dart';
import '../model/payment.dart';
import '../model/payments_filters.dart';
import 'payment_form_page.dart';

/// Paginated, server-filtered list of payments received, grouped by day,
/// styled to the Quarry Manager reference.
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

  Map<String, dynamic>? _summary;
  String? _summaryError;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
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
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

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
    final normalized = filters.copyWith(
      searchQuery: filters.searchQuery.trim(),
    );
    if (normalized == _filters) return;
    setState(() {
      _filters = normalized;
      // Never show the previous financial total under new filter labels.
      _summary = null;
      _summaryError = null;
    });
    _controller.loadFirst();
    _loadSummary();
  }

  Future<void> _reloadAll() async {
    await _controller.loadFirst();
    await _loadSummary();
  }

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

  /// The form picks the customer itself, so the button opens it directly.
  Future<void> _addPayment() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const PaymentFormPage()),
    );
    if (mounted) await _reloadAll();
  }

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;

    return Scaffold(
      backgroundColor: context.colors.background,
      appBar: SlateAppBar(
        title: 'Payments',
        toolbarHeight: dimensions.touchHeight(56),
        actions: [
          IconButton(
            tooltip: 'Filter',
            icon: Badge(
              isLabelVisible: !_filters.isEmpty,
              backgroundColor: AppColors.accent,
              child: Icon(Icons.tune_rounded, size: dimensions.scale(23)),
            ),
            onPressed: () => _openFilterSheet(context, repo),
          ),
          SizedBox(width: dimensions.width(6)),
        ],
      ),
      floatingActionButton: canWrite
          ? FloatingActionButton(
              heroTag: 'fab_add_payment',
              tooltip: 'Record payment',
              backgroundColor: AppColors.accent,
              foregroundColor: AppColors.onAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(dimensions.scale(16)),
              ),
              onPressed: _addPayment,
              child: Icon(Icons.add_rounded, size: dimensions.scale(28)),
            )
          : null,
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => _buildBody(context, canWrite),
      ),
    );
  }

  Widget _buildBody(BuildContext context, bool canWrite) {
    final dimensions = context.dimensions;
    return Column(
      children: [
        // Active filter chips — only shown when at least one is active.
        if (!_filters.isEmpty)
          Padding(
            padding: EdgeInsets.only(top: dimensions.height(10)),
            child: _ActiveFilterRow(
              filters: _filters,
              repository: RepositoryScope.read(context),
              onClear: (updated) => _applyFilters(updated),
              onClearAll: () => _applyFilters(const PaymentsFilters()),
            ),
          ),

        // Total received — straight from the server for these filters.
        Padding(
          padding: dimensions.insets(left: 16, top: 16, right: 16, bottom: 6),
          child: _SummaryCard(
            summary: _summary,
            error: _summaryError,
            period: PaymentsLabels.period(_filters.dateRange, DateTime.now()),
          ),
        ),

        Expanded(child: _buildList(context, canWrite)),
      ],
    );
  }

  Widget _buildList(BuildContext context, bool canWrite) {
    final dimensions = context.dimensions;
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
            SizedBox(height: dimensions.height(40)),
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

    // The main list: day groups + the bottom row (loading / retry / end).
    final itemCount = c.items.length + 1;

    return RefreshIndicator(
      onRefresh: _refresh,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n is ScrollEndNotification &&
              n.metrics.extentAfter < dimensions.height(200)) {
            c.loadMore();
          }
          return false;
        },
        child: ListView.builder(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: dimensions.insets(left: 16, top: 4, right: 16, bottom: 96),
          itemCount: itemCount,
          itemBuilder: (_, i) {
            if (i == c.items.length) return _BottomRow(controller: c);
            final payment = c.items[i];
            final startsDay =
                i == 0 ||
                !QuarryTime.sameDay(c.items[i - 1].paidAt, payment.paidAt);
            return Padding(
              padding: EdgeInsets.only(bottom: dimensions.height(10)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (startsDay) ...[
                    if (i > 0) SizedBox(height: dimensions.height(6)),
                    _dayHeader(context, payment.paidAt),
                    SizedBox(height: dimensions.height(10)),
                  ],
                  _PaymentListTile(
                    payment: payment,
                    canWrite: canWrite,
                    onDeleted: _reloadAll,
                    onReturned: () async {
                      if (mounted) await _reloadAll();
                    },
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// "16 Dec 2026" with the day's total on the right. The total sums the
  /// loaded rows, so it is left out for the last day while more pages remain:
  /// that day may continue on the next page.
  Widget _dayHeader(BuildContext context, DateTime day) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final c = _controller;
    final dayRows = c.items.where((p) => QuarryTime.sameDay(p.paidAt, day));
    final isLastLoadedDay = QuarryTime.sameDay(c.items.last.paidAt, day);
    final complete = !(c.hasMore && isLastLoadedDay);
    final total = dayRows.fold<double>(0, (sum, p) => sum + p.amount);

    return Row(
      children: [
        Expanded(
          child: Text(
            Fmt.quarryDate(day),
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: dimensions.font(13.5),
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (complete)
          Text(
            '+ ${Fmt.moneyExact(total)}',
            style: TextStyle(
              color: AppColors.ok,
              fontSize: dimensions.font(12),
              fontWeight: FontWeight.w700,
            ),
          ),
      ],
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
    if (result != null) {
      _applyFilters(result.copyWith(searchQuery: result.searchQuery.trim()));
    }
  }
}

// ── Total received card ─────────────────────────────────────────────────────

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.summary,
    required this.error,
    required this.period,
  });

  final Map<String, dynamic>? summary;
  final String? error;
  final String period;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final amount = (summary?['total_amount'] as num?)?.toDouble();
    final count = (summary?['total_count'] as num?)?.toInt();
    final pill = error != null && summary == null
        ? 'Total unavailable'
        : (count == null ? '…' : PaymentsLabels.entries(count));

    return Container(
      key: const ValueKey('payments-total-card'),
      padding: dimensions.insets(left: 16, top: 14, right: 16, bottom: 14),
      decoration: BoxDecoration(
        color: AppColors.primary,
        borderRadius: BorderRadius.circular(dimensions.scale(10)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Total Received ($period)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                    fontSize: dimensions.font(12),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: dimensions.height(4)),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    amount == null ? '—' : Fmt.moneyExact(amount),
                    style: TextStyle(
                      color: AppColors.accent,
                      fontSize: dimensions.font(28),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: dimensions.width(10)),
          Container(
            padding: dimensions.insets(left: 10, top: 4, right: 10, bottom: 4),
            decoration: BoxDecoration(
              color: AppColors.successContainer,
              borderRadius: BorderRadius.circular(AppRadii.full),
            ),
            child: Text(
              pill,
              style: TextStyle(
                color: AppColors.success,
                fontSize: dimensions.font(12),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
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
  final Future<void> Function() onReturned;
  final Future<void> Function() onDeleted;

  /// "#CH-2047 · UPI-648291": the load it was against, then the instrument
  /// reference or, without one, the note. Falls back to the receipt number so
  /// a row is never blank.
  static String detailOf(Payment p) {
    final challan = p.loadChallanNumber.trim();
    final reference = p.reference.trim();
    final note = p.notes.trim();
    final parts = [
      if (challan.isNotEmpty) '#$challan',
      if (reference.isNotEmpty) reference else if (note.isNotEmpty) note,
    ];
    if (parts.isEmpty && p.receiptNumber.isNotEmpty) {
      return 'Receipt ${p.receiptNumber}';
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final repo = RepositoryScope.of(context);
    final colors = context.colors;
    final p = payment;
    final customer = repo.customerById(p.customerId);
    final detail = detailOf(p);
    final radius = BorderRadius.circular(dimensions.scale(10));

    final tile = Material(
      color: colors.card,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => CustomerDetailPage(customerId: p.customerId),
            ),
          );
          await onReturned();
        },
        child: Container(
          padding: dimensions.insets(left: 16, top: 13, right: 16, bottom: 13),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: colors.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      customer?.name ?? 'Customer',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: dimensions.font(15.5),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: dimensions.height(6)),
                    Row(
                      children: [
                        _MethodChip(label: p.method.shortLabel),
                        if (detail.isNotEmpty) ...[
                          SizedBox(width: dimensions.width(7)),
                          Flexible(
                            child: Text(
                              detail,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.textSecondary,
                                fontSize: dimensions.font(12.5),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              SizedBox(width: dimensions.width(10)),
              Text(
                '+ ${Fmt.moneyExact(p.amount)}',
                style: TextStyle(
                  color: AppColors.ok,
                  fontSize: dimensions.font(16),
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (!canWrite) return tile;

    return Dismissible(
      key: ValueKey(p.id),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) async {
        final ok = await confirmDialog(
          context,
          title: 'Delete payment?',
          message:
              'Delete the ${Fmt.moneyExact(p.amount)} payment from '
              '${customer?.name ?? 'this customer'}? Their '
              'outstanding balance will increase accordingly. '
              '$recentlyDeletedNote',
        );
        if (ok != true) return false;
        try {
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
        padding: EdgeInsets.only(right: dimensions.width(20)),
        decoration: BoxDecoration(
          color: AppColors.warn.withValues(alpha: 0.12),
          borderRadius: radius,
        ),
        child: const Icon(Icons.delete_outline, color: AppColors.warn),
      ),
      child: tile,
    );
  }
}

/// The small grey method pill on a payment row ("Bank", "Cash").
class _MethodChip extends StatelessWidget {
  const _MethodChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Container(
      padding: dimensions.insets(left: 7, top: 2, right: 7, bottom: 2),
      decoration: BoxDecoration(
        color: colors.surfaceLight,
        borderRadius: BorderRadius.circular(dimensions.scale(6)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: colors.textSecondary,
          fontSize: dimensions.font(11),
          fontWeight: FontWeight.w700,
        ),
      ),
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
  final QuarryRepository repository;
  final void Function(PaymentsFilters) onClear;
  final VoidCallback onClearAll;

  @override
  Widget build(BuildContext context) {
    final repo = repository;
    final chips = <_FilterChipData>[];

    final query = filters.searchQuery.trim();
    if (query.isNotEmpty) {
      chips.add(
        _FilterChipData(
          label: '“$query”',
          onRemove: () => onClear(filters.copyWith(searchQuery: '')),
        ),
      );
    }
    if (filters.dateRange != null) {
      chips.add(
        _FilterChipData(
          label:
              '${Fmt.shortDay(filters.dateRange!.start)}–${Fmt.shortDay(filters.dateRange!.end)}',
          onRemove: () => onClear(filters.copyWith(clearDateRange: true)),
        ),
      );
    }
    final customerId = filters.customerId;
    if (customerId != null) {
      final name = repo.customerById(customerId)?.name ?? 'Customer';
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
          label: filters.method!.shortLabel,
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

  // Typed explicitly so dropdown builders preserve their String? element type.
  final QuarryRepository repository;

  @override
  State<_PaymentsFilterSheet> createState() => _PaymentsFilterSheetState();
}

class _PaymentsFilterSheetState extends State<_PaymentsFilterSheet> {
  late PaymentsFilters _draft;
  late final TextEditingController _search;

  @override
  void initState() {
    super.initState();
    _draft = widget.current;
    _search = TextEditingController(text: widget.current.searchQuery);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repo = widget.repository;
    final colors = context.colors;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;

    return SafeArea(
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        padding: EdgeInsets.only(bottom: keyboard),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          child: SingleChildScrollView(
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
                      onPressed: () => setState(() {
                        _draft = const PaymentsFilters();
                        _search.clear();
                      }),
                      child: const Text('Clear all'),
                    ),
                  ],
                ),
                SizedBox(height: (Dimensions.height10 * 1.2)),

                // Search: customer name, phone digits or a note.
                TextField(
                  key: const ValueKey('payments-filter-search'),
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    hintText: 'Search customer, note',
                    prefixIcon: Icon(Icons.search_rounded),
                  ),
                  onChanged: (v) =>
                      setState(() => _draft = _draft.copyWith(searchQuery: v)),
                ),
                SizedBox(height: (Dimensions.height10 * 1.4)),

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
                              () => _draft = _draft.copyWith(
                                clearDateRange: true,
                              ),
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
                    ...receivedPaymentMethods.map(
                      (m) => FilterChip(
                        label: Text(m.shortLabel),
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
    final today = QuarryTime.today();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: today,
      initialDateRange:
          _draft.dateRange ??
          DateTimeRange(
            start: today.subtract(const Duration(days: 6)),
            end: today,
          ),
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
