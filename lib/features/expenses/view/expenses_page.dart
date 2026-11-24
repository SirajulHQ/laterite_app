import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/paged_list_controller.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import '../model/expense.dart';
import '../model/expenses_filters.dart';
import 'expense_detail_page.dart';
import 'expense_form_page.dart';

/// Paginated, server-filtered list of every recorded operating expense, under
/// the "More" tab. Tap the FAB to add a new expense.
///
/// Pages of [kPageSize] expenses are fetched from the server newest-first
/// (spent_at desc, id desc) and every filter — date range, category, text
/// search — is applied server-side, so a filter describes all expenses rather
/// than the ones already scrolled past.
///
/// The "Total expenses" card is read from `expenses_summary()` with exactly the
/// same filters, never by adding up the loaded rows: at any scroll position it
/// is the true total for what the user is looking at. It sums `expenses.amount`,
/// the same column the dashboard and the reports sum. After anything that may
/// have written (the form, the detail page with its delete) the list reloads
/// from the top and the summary is re-read, so both show server-confirmed state.
class ExpensesPage extends StatefulWidget {
  const ExpensesPage({super.key});

  @override
  State<ExpensesPage> createState() => _ExpensesPageState();
}

class _ExpensesPageState extends State<ExpensesPage> {
  late PagedListController<Expense> _controller;
  ExpensesFilters _filters = const ExpensesFilters();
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

  PagedListController<Expense> _buildController() {
    final repo = RepositoryScope.read(context);
    return PagedListController<Expense>(
      idOf: (e) => e.id,
      fetch: ({required int offset, required int limit}) {
        final f = _filters;
        return repo.fetchExpensesPage(
          offset: offset,
          limit: limit,
          category: f.category?.name,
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
      final row = await repo.fetchExpensesSummary(
        category: f.category?.name,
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

  void _applyFilters(ExpensesFilters filters) {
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

  /// Reloads list and total from the server. Called after anything that may
  /// have written.
  Future<void> _reloadAll() async {
    await _controller.loadFirst();
    await _loadSummary();
  }

  /// Pull-to-refresh. Also refreshes the repository's in-memory copy, which
  /// the expense detail page and the CSV export still read: a row that was
  /// added elsewhere must be known there before it is opened.
  ///
  /// Keeps the list and the total on a failure and shows ONE toast: the first
  /// thing that fails ends the refresh, and the total is only read once the
  /// list has loaded.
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
    final summaryError = await _loadSummary(keepOnError: true);
    if (summaryError != null && mounted) {
      ToastificationHelper.showError(
        context,
        friendlyErrorMessage(summaryError),
      );
    }
  }

  /// Opens [page] and reloads from the top when it comes back. The form and
  /// the detail page (edit / delete) both write through the repository, which
  /// only updates in-memory state after the server accepts the change; the
  /// reload shows what was actually persisted.
  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) await _reloadAll();
  }

  @override
  Widget build(BuildContext context) {
    final canWrite = Permissions.of(context).canWrite;

    // The Scaffold sits inside the ListenableBuilder because whether the FAB
    // shows depends on the controller's state (see [_isTrulyEmpty]).
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: const Text('Expenses'),
          actions: [
            IconButton(
              tooltip: 'Filter',
              icon: Badge(
                isLabelVisible: !_filters.isEmpty,
                child: const Icon(Icons.filter_list_outlined),
              ),
              onPressed: () => _openFilterSheet(context),
            ),
          ],
        ),
        // Only show the bottom-right FAB once there are expenses to add more
        // to; when the list is empty the centered EmptyState button is the
        // single call to action. A filter that matches nothing is not an empty
        // list, so the FAB stays.
        floatingActionButton: (!canWrite || _isTrulyEmpty)
            ? null
            : FloatingActionButton.extended(
                heroTag: 'fab_add_expense',
                onPressed: () => _open(const ExpenseFormPage()),
                icon: const Icon(Icons.add),
                label: const Text('Expense'),
              ),
        body: _buildBody(context, canWrite),
      ),
    );
  }

  /// No expenses at all: loaded, nothing came back, no error, no filter.
  bool get _isTrulyEmpty =>
      !_controller.isLoadingFirst &&
      _controller.items.isEmpty &&
      _controller.error == null &&
      _filters.isEmpty;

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
              hintText: 'Search description, notes',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: _onSearchChanged,
          ),
        ),

        // Active filter chips — only shown when at least one is active.
        if (!_filters.isEmpty)
          _ActiveFilterRow(
            filters: _filters,
            onClear: (updated) => _applyFilters(updated),
            onClearAll: () => _applyFilters(const ExpensesFilters()),
          ),

        // Total expenses — straight from the server for these filters.
        _TotalCard(summary: _summary, error: _summaryError),

        Expanded(child: _buildList(context, canWrite)),
      ],
    );
  }

  Widget _buildList(BuildContext context, bool canWrite) {
    final c = _controller;
    final colors = context.colors;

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
      final unfiltered = _filters.isEmpty;
      return RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          // AlwaysScrollableScrollPhysics lets the user pull even when the
          // list is empty so the RefreshIndicator is reachable.
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            EmptyState(
              icon: Icons.account_balance_wallet_outlined,
              title: unfiltered ? 'No expenses yet' : 'No matching expenses',
              message: !unfiltered
                  ? 'Adjust filters to see other expenses.'
                  : (canWrite
                        ? 'Record fuel, spares, food, tipper, JCB and other costs here.'
                        : null),
              action: (unfiltered && canWrite)
                  ? ElevatedButton.icon(
                      onPressed: () => _open(const ExpenseFormPage()),
                      icon: const Icon(Icons.add),
                      label: const Text('Add Expense'),
                    )
                  : null,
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
            (Dimensions.height10 * 1.2),
            (Dimensions.width10 * 1.6),
            (Dimensions.height10 * 9.6),
          ),
          itemCount: itemCount,
          separatorBuilder: (_, _) => SizedBox(height: Dimensions.height10),
          itemBuilder: (_, i) {
            if (i < c.items.length) {
              final expense = c.items[i];
              return _ExpenseTile(
                expense: expense,
                colors: colors,
                onTap: () => _open(
                  ExpenseDetailPage(expenseId: expense.id, initial: expense),
                ),
              );
            }
            return _BottomRow(controller: c);
          },
        ),
      ),
    );
  }

  Future<void> _openFilterSheet(BuildContext context) async {
    final result = await showModalBottomSheet<ExpensesFilters>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ExpensesFilterSheet(current: _filters),
    );
    if (result != null) _applyFilters(result);
  }
}

// ── Total expenses card ──────────────────────────────────────────────────────

/// The screen's one aggregate figure. [summary] is the server's
/// `{total_amount, total_count}` for the active filters; null means it has not
/// arrived yet (or failed), and the card says so rather than showing a sum of
/// the loaded rows, which would be a different number.
class _TotalCard extends StatelessWidget {
  const _TotalCard({required this.summary, required this.error});

  final Map<String, dynamic>? summary;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final amount = (summary?['total_amount'] as num?)?.toDouble();
    final count = (summary?['total_count'] as num?)?.toInt();

    return Container(
      width: double.infinity,
      margin: EdgeInsets.fromLTRB(
        (Dimensions.width10 * 1.6),
        (Dimensions.height10 * 0.8),
        (Dimensions.width10 * 1.6),
        0,
      ),
      padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.primary, AppColors.primaryLight],
        ),
        borderRadius: BorderRadius.circular(Dimensions.radius20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Total expenses',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.85),
              fontSize: (Dimensions.font16 * 0.82),
            ),
          ),
          SizedBox(height: (Dimensions.height10 * 0.3)),
          Text(
            amount == null ? '—' : Fmt.money(amount),
            style: TextStyle(
              color: Colors.white,
              fontSize: (Dimensions.font26 * 0.95),
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(
            error != null
                ? 'Total unavailable'
                : (count == null
                      ? '…'
                      : '$count ${count == 1 ? 'entry' : 'entries'}'),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.85),
              fontSize: (Dimensions.font16 * 0.75),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Expense row ──────────────────────────────────────────────────────────────

class _ExpenseTile extends StatelessWidget {
  const _ExpenseTile({
    required this.expense,
    required this.colors,
    required this.onTap,
  });

  final Expense expense;
  final AppThemeColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
      onTap: onTap,
      child: SectionCard(
        padding: EdgeInsets.symmetric(
          horizontal: (Dimensions.width10 * 1.4),
          vertical: (Dimensions.height10 * 1.2),
        ),
        child: Row(
          children: [
            Container(
              width: (Dimensions.radius15 * 2.933333),
              height: (Dimensions.radius15 * 2.933333),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: expense.category.color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(
                  (Dimensions.radius15 * 0.8),
                ),
              ),
              child: Icon(expense.category.icon, color: expense.category.color),
            ),
            SizedBox(width: (Dimensions.width10 * 1.2)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        expense.category.label,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                      if (expense.hasBillImage) ...[
                        SizedBox(width: (Dimensions.width10 * 0.5)),
                        Icon(
                          Icons.attachment,
                          size: (Dimensions.iconSize16 * 0.9),
                          color: colors.textTertiary,
                        ),
                      ],
                    ],
                  ),
                  SizedBox(height: (Dimensions.height10 * 0.2)),
                  Text(
                    _subtitleFor(expense),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.78125),
                    ),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  Fmt.money(expense.amount),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
                SizedBox(height: (Dimensions.height10 * 0.2)),
                Text(
                  Fmt.shortDay(expense.spentAt),
                  style: TextStyle(
                    color: colors.textTertiary,
                    fontSize: (Dimensions.font16 * 0.72),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _subtitleFor(Expense expense) {
  if (expense.title.isNotEmpty) return expense.title;
  if (expense.category.hourlyRated) {
    return '${Fmt.qty(expense.hours)} hr × ${Fmt.money(expense.hourlyRate)}/hr';
  }
  return Fmt.dayLabel(expense.spentAt);
}

// ── Bottom row ───────────────────────────────────────────────────────────────

class _BottomRow extends StatelessWidget {
  const _BottomRow({required this.controller});

  final PagedListController<Expense> controller;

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
    required this.onClear,
    required this.onClearAll,
  });

  final ExpensesFilters filters;
  final void Function(ExpensesFilters) onClear;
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
    if (filters.category != null) {
      chips.add(
        _FilterChipData(
          label: filters.category!.label,
          onRemove: () => onClear(filters.copyWith(clearCategory: true)),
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

class _ExpensesFilterSheet extends StatefulWidget {
  const _ExpensesFilterSheet({required this.current});

  final ExpensesFilters current;

  @override
  State<_ExpensesFilterSheet> createState() => _ExpensesFilterSheetState();
}

class _ExpensesFilterSheetState extends State<_ExpensesFilterSheet> {
  late ExpensesFilters _draft;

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
                      setState(() => _draft = const ExpensesFilters()),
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

            // Category chips — every category, Padhaar included.
            _sectionLabel(context, 'Category'),
            SizedBox(height: (Dimensions.height10 * 0.6)),
            Wrap(
              spacing: (Dimensions.width10 * 0.8),
              children: [
                FilterChip(
                  label: const Text('Any'),
                  selected: _draft.category == null,
                  onSelected: (_) => setState(
                    () => _draft = _draft.copyWith(clearCategory: true),
                  ),
                ),
                ...ExpenseCategory.values.map(
                  (c) => FilterChip(
                    label: Text(c.label),
                    selected: _draft.category == c,
                    onSelected: (v) => setState(
                      () => _draft = _draft.copyWith(
                        category: v ? c : null,
                        clearCategory: !v,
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
