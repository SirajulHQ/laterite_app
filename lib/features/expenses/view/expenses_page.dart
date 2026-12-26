import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/quarry_time.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../../core/widgets/app_search_field.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/paged_list_controller.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/expense.dart';
import '../model/expenses_filters.dart';
import 'expense_detail_page.dart';
import 'expense_form_page.dart';

/// Paginated, server-filtered list of operating expenses.
class ExpensesPage extends StatefulWidget {
  const ExpensesPage({super.key});

  @override
  State<ExpensesPage> createState() => _ExpensesPageState();
}

class _ExpensesPageState extends State<ExpensesPage> {
  static const _searchDebounce = Duration(milliseconds: 300);

  late PagedListController<Expense> _controller;
  ExpensesFilters _filters = const ExpensesFilters();
  final _scrollController = ScrollController();
  final _search = TextEditingController();
  Timer? _searchTimer;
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
    _searchTimer?.cancel();
    _search.dispose();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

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

  /// Reloads list and total after the filters change. The search field debounces.
  void _applyFilters(ExpensesFilters filters) {
    if (filters == _filters) return;
    setState(() => _filters = filters);
    _controller.loadFirst();
    _loadSummary();
  }

  void _onSearchChanged(String value) {
    _searchTimer?.cancel();
    _searchTimer = Timer(_searchDebounce, () {
      if (!mounted) return;
      _applyFilters(_filters.copyWith(searchQuery: value));
    });
  }

  Future<void> _reloadAll() async {
    await _controller.loadFirst();
    await _loadSummary();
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
    final summaryError = await _loadSummary(keepOnError: true);
    if (summaryError != null && mounted) {
      ToastificationHelper.showError(
        context,
        friendlyErrorMessage(summaryError),
      );
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) await _reloadAll();
  }

  Future<void> _openFilterSheet() async {
    final filters = await showModalBottomSheet<ExpensesFilters>(
      context: context,
      builder: (ctx) => _FilterSheet(filters: _filters),
    );
    if (filters == null || !mounted) return;
    _search.text = filters.searchQuery;
    _applyFilters(filters);
  }

  /// "Dec 2026" — the month the current filter window starts in.
  String get _appBarMonth {
    final date = _filters.dateRange?.start ?? QuarryTime.today();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[date.month - 1]} ${date.year}';
  }

  /// The FAB sits over rows; a list with nothing in it at all gets the
  /// centred Add button in the empty state instead.
  bool get _showFab {
    if (!Permissions.of(context).canWrite) return false;
    return _controller.items.isNotEmpty || !_filters.isEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;

    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => Scaffold(
        backgroundColor: context.colors.background,
        appBar: SlateAppBar(
          title: 'Expenses',
          titleFontSize: 17,
          titleSpacing: 0,
          toolbarHeight: d.touchHeight(56),
          actions: [
            IconButton(
              key: const ValueKey('expenses-filter'),
              tooltip: 'Filter expenses',
              icon: Icon(
                Icons.filter_list_outlined,
                color: Colors.white,
                size: d.scale(20),
              ),
              onPressed: _openFilterSheet,
            ),
            Center(
              child: Padding(
                padding: EdgeInsets.only(right: d.width(16)),
                child: Text(
                  _appBarMonth,
                  style: TextStyle(
                    color: AppColors.onPrimaryMuted,
                    fontSize: d.font(12.5),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
        floatingActionButton: _showFab
            ? FloatingActionButton(
                heroTag: 'fab_add_expense',
                tooltip: 'Add expense',
                elevation: 3,
                backgroundColor: AppColors.accent,
                foregroundColor: AppColors.onAccent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(d.scale(16)),
                ),
                onPressed: () => _open(const ExpenseFormPage()),
                child: Icon(Icons.add_rounded, size: d.scale(28)),
              )
            : null,
        body: _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final d = context.dimensions;
    final c = _controller;
    final showSearch = c.items.isNotEmpty || !_filters.isEmpty;

    return Column(
      children: [
        // Summary card with the month total and a category donut.
        Padding(
          padding: d.insets(left: 16, top: 14, right: 16),
          child: _SummaryCard(
            summary: _summary,
            error: _summaryError,
            items: c.items,
          ),
        ),

        // Search, once there is anything to search through.
        if (showSearch) ...[
          SizedBox(height: d.height(12)),
          Padding(
            padding: d.insets(left: 16, right: 16),
            child: AppSearchField(
              fieldKey: const ValueKey('expenses-search'),
              controller: _search,
              hint: 'Search vendor or notes...',
              onChanged: _onSearchChanged,
            ),
          ),
        ],

        // Category filter pills.
        SizedBox(height: d.height(12)),
        SizedBox(
          height: d.height(40),
          // A horizontal SingleChildScrollView, not a ListView: the main list
          // must stay the first ListView in the tree so pull-to-refresh
          // gestures (and tests) reach the RefreshIndicator under it.
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: d.insets(left: 16, right: 16),
            child: Row(
              children: [
                _CategoryPill(
                  label: 'All',
                  selected: _filters.category == null,
                  onTap: () =>
                      _applyFilters(_filters.copyWith(clearCategory: true)),
                ),
                ...ExpenseCategory.values.map(
                  (c) => Padding(
                    padding: EdgeInsets.only(left: d.width(8)),
                    child: _CategoryPill(
                      // "Salary" expenses are created by Pay Wages and
                      // shown as "Wages" to the user.
                      label: c == ExpenseCategory.salary ? 'Wages' : c.label,
                      selected: _filters.category == c,
                      onTap: () =>
                          _applyFilters(_filters.copyWith(category: c)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: d.height(8)),

        Expanded(child: _buildList(context)),
      ],
    );
  }

  Widget _buildList(BuildContext context) {
    final d = context.dimensions;
    final c = _controller;

    if (c.isLoadingFirst) {
      return const Center(child: CircularProgressIndicator());
    }

    if (c.items.isEmpty && c.error != null) {
      return RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(height: d.height(40)),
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

    if (c.items.isEmpty) {
      final unfiltered = _filters.isEmpty;
      final canWrite = Permissions.of(context).canWrite;
      return RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            unfiltered
                ? EmptyState(
                    icon: Icons.account_balance_wallet_outlined,
                    title: 'No expenses yet',
                    message: canWrite
                        ? 'Record fuel, spares, food and other costs here.'
                        : null,
                    action: (unfiltered && canWrite)
                        ? ElevatedButton.icon(
                            onPressed: () => _open(const ExpenseFormPage()),
                            icon: const Icon(Icons.add),
                            label: const Text('Add Expense'),
                          )
                        : null,
                  )
                : NoMatchesState(
                    title: 'No matching expenses',
                    message: "Nothing matches '${_filters.searchQuery.trim()}'",
                    onClear: () {
                      _search.clear();
                      _applyFilters(
                        _filters.copyWith(searchQuery: '', clearCategory: true),
                      );
                    },
                  ),
          ],
        ),
      );
    }

    // Group items by IST date.
    final grouped = <DateTime, List<Expense>>{};
    for (final e in c.items) {
      final day = QuarryTime.dateOnly(QuarryTime.dayOfInstant(e.spentAt));
      grouped.putIfAbsent(day, () => []).add(e);
    }
    final days = grouped.keys.toList()..sort((a, b) => b.compareTo(a));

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
          padding: d.insets(left: 16, top: 8, right: 16, bottom: 96),
          itemCount: days.length + 1,
          itemBuilder: (context, sectionIndex) {
            if (sectionIndex == days.length) {
              return _BottomRow(controller: c);
            }
            final day = days[sectionIndex];
            final dayExpenses = grouped[day]!;
            final dayTotal = dayExpenses.fold<double>(
              0,
              (sum, e) => sum + e.amount,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (sectionIndex > 0) SizedBox(height: d.height(16)),
                Padding(
                  padding: EdgeInsets.only(bottom: d.height(8)),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          Fmt.date(day),
                          style: TextStyle(
                            color: context.colors.textSecondary,
                            fontSize: d.font(13),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        '- ${Fmt.money(dayTotal)}',
                        style: TextStyle(
                          color: AppColors.warn,
                          fontSize: d.font(13),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                ...dayExpenses.asMap().entries.map((entry) {
                  final expense = entry.value;
                  return Padding(
                    padding: EdgeInsets.only(
                      bottom: entry.key < dayExpenses.length - 1
                          ? d.height(10)
                          : 0,
                    ),
                    child: _ExpenseTile(
                      expense: expense,
                      onTap: () => _open(
                        ExpenseDetailPage(
                          expenseId: expense.id,
                          initial: expense,
                        ),
                      ),
                    ),
                  );
                }),
              ],
            );
          },
        ),
      ),
    );
  }
}

// ── Summary card with donut chart ────────────────────────────────────────────

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.summary,
    required this.error,
    required this.items,
  });

  final Map<String, dynamic>? summary;
  final String? error;
  final List<Expense> items;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final amount = (summary?['total_amount'] as num?)?.toDouble();
    final count = (summary?['total_count'] as num?)?.toInt();

    // Category shares from the loaded rows: real proportions, not decoration.
    final totals = <ExpenseCategory, double>{};
    for (final e in items) {
      totals[e.category] = (totals[e.category] ?? 0) + e.amount;
    }
    final ranked = totals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final grandTotal = ranked.fold<double>(0, (s, e) => s + e.value);
    final slices = <_DonutSlice>[
      for (final entry in ranked)
        _DonutSlice(value: entry.value, color: entry.key.color),
    ];
    final shareLine = ranked
        .take(3)
        .map(
          (e) =>
              '${e.key.label} ${grandTotal > 0 ? (100 * e.value / grandTotal).round() : 0}%',
        )
        .join('   ');

    return AppOutlinedCard(
      key: const ValueKey('expenses-summary-card'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Total expenses',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: d.font(12.5),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: d.height(4)),
                Text(
                  error != null
                      ? '—'
                      : (amount == null ? '…' : Fmt.money(amount)),
                  key: const ValueKey('expenses-summary-amount'),
                  style: TextStyle(
                    color: AppColors.warn,
                    fontSize: d.font(26),
                    fontWeight: FontWeight.w800,
                  ),
                ),
                SizedBox(height: d.height(4)),
                Text(
                  error != null
                      ? 'Total unavailable'
                      : (count == null ? '…' : _entryCount(count)),
                  key: const ValueKey('expenses-summary-count'),
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: d.font(11.5),
                  ),
                ),
                if (shareLine.isNotEmpty) ...[
                  SizedBox(height: d.height(2)),
                  Text(
                    shareLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: d.font(11.5),
                    ),
                  ),
                ],
              ],
            ),
          ),
          SizedBox(width: d.width(12)),
          SizedBox(
            width: d.scale(60),
            height: d.scale(60),
            child: _DonutChart(slices: slices),
          ),
        ],
      ),
    );
  }

  static String _entryCount(int count) =>
      count == 1 ? '1 entry' : '$count entries';
}

class _DonutChart extends StatelessWidget {
  const _DonutChart({required this.slices});

  final List<_DonutSlice> slices;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _DonutPainter(slices: slices));
  }
}

class _DonutSlice {
  const _DonutSlice({required this.value, required this.color});
  final double value;
  final Color color;
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter({required this.slices});
  final List<_DonutSlice> slices;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2;
    const strokeWidth = 10.0;
    final track = Paint()
      ..color = const Color(0xFFE6E8EC)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius - strokeWidth / 2, track);

    final total = slices.fold<double>(0, (s, sl) => s + sl.value);
    if (total <= 0) return;
    var startAngle = -math.pi / 2;
    for (final slice in slices) {
      final sweep = 2 * math.pi * (slice.value / total);
      final paint = Paint()
        ..color = slice.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius - strokeWidth / 2),
        startAngle,
        math.max(sweep - 0.04, 0.01),
        false,
        paint,
      );
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) => false;
}

// ── Category filter pill ─────────────────────────────────────────────────────

class _CategoryPill extends StatelessWidget {
  const _CategoryPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: d.height(38),
        padding: EdgeInsets.symmetric(horizontal: d.width(16)),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : colors.card,
          borderRadius: BorderRadius.circular(d.scale(99)),
          border: Border.all(
            color: selected ? AppColors.primary : colors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : colors.textPrimary,
            fontSize: d.font(13),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

// ── Filter sheet (every category, search text) ──────────────────────────────

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.filters});

  final ExpensesFilters filters;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late ExpenseCategory? _category = widget.filters.category;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return SafeArea(
      child: Padding(
        padding: d.insets(left: 20, top: 16, right: 20, bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Filter expenses',
              style: TextStyle(
                fontSize: d.font(16),
                fontWeight: FontWeight.w800,
              ),
            ),
            SizedBox(height: d.height(4)),
            Text(
              'Pick a category to narrow the list.',
              style: TextStyle(
                color: AppColors.textMuted,
                fontSize: d.font(13),
              ),
            ),
            SizedBox(height: d.height(14)),
            Wrap(
              spacing: d.width(8),
              runSpacing: d.height(6),
              children: [
                FilterChip(
                  label: const Text('All'),
                  selected: _category == null,
                  onSelected: (_) => setState(() => _category = null),
                ),
                for (final c in ExpenseCategory.values)
                  FilterChip(
                    label: Text(
                      c == ExpenseCategory.salary ? 'Wages' : c.label,
                    ),
                    selected: _category == c,
                    onSelected: (_) => setState(() => _category = c),
                  ),
              ],
            ),
            SizedBox(height: d.height(14)),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.pop(
                      context,
                      widget.filters.copyWith(clearCategory: true),
                    ),
                    child: const Text('Reset'),
                  ),
                ),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(
                      context,
                      widget.filters.copyWith(
                        category: _category,
                        clearCategory: _category == null,
                      ),
                    ),
                    child: const Text('Apply'),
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

// ── Expense tile ─────────────────────────────────────────────────────────────

class _ExpenseTile extends StatelessWidget {
  const _ExpenseTile({required this.expense, required this.onTap});

  final Expense expense;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final vendor = expense.title.isNotEmpty
        ? expense.title
        : expense.category.label;
    final detail = [
      expense.category.label,
      if (expense.notes.isNotEmpty) expense.notes.split('\n').first,
    ].join(' · ');

    return AppOutlinedCard(
      onTap: onTap,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  vendor,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: d.font(15),
                    color: colors.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                SizedBox(height: d.height(3)),
                Text(
                  detail,
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: d.font(13),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          SizedBox(width: d.width(12)),
          Text(
            '- ${Fmt.money(expense.amount)}',
            style: TextStyle(
              color: AppColors.warn,
              fontSize: d.font(15),
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Bottom row (loading / retry / end) ───────────────────────────────────────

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
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'Could not load more',
              style: TextStyle(color: context.colors.textSecondary),
            ),
            TextButton(onPressed: c.retry, child: const Text('Retry')),
          ],
        ),
      );
    }
    if (!c.hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: Text(
            '— end of list —',
            style: TextStyle(color: context.colors.textTertiary, fontSize: 12),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}
