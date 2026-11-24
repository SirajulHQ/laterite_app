import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/coalescer.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/paged_list_controller.dart';
import '../../../core/enums/enums.dart';
import '../../auth/model/permissions.dart';
import '../../loading/model/load_entry.dart';
import '../../loading/controller/quarry_controller.dart';
import '../../loading/controller/repository_provider.dart';
import '../../loading/view/load_form_page.dart';
import '../model/loads_filters.dart';
import 'load_detail_page.dart';

/// Paginated, server-filtered history of every load / sale.
///
/// Pages of [kPageSize] loads are fetched from the server in newest-first
/// order (loaded_at desc, id desc). Filters are applied server-side. After
/// any write (save/edit/delete/restore) the controller reloads from the top
/// so the list always reflects confirmed server state.
class SalesHistoryPage extends StatefulWidget {
  const SalesHistoryPage({super.key});

  @override
  State<SalesHistoryPage> createState() => _SalesHistoryPageState();
}

class _SalesHistoryPageState extends State<SalesHistoryPage> {
  /// How long the search field waits after the last keystroke before it
  /// reloads, so a typist triggers one request, not one per letter.
  static const _searchDebounceDelay = Duration(milliseconds: 300);

  /// A save usually notifies the repository more than once in quick
  /// succession (the write, then a re-read of its payments). Everything inside
  /// this window collapses into ONE background refresh.
  static const _repoChangeWindow = Duration(seconds: 1);

  late PagedListController<LoadEntry> _controller;
  LoadsFilters _filters = const LoadsFilters();
  final _scrollController = ScrollController();
  Timer? _searchDebounce;

  /// This page is a tab, so it stays alive underneath every other screen. A
  /// load, payment or restore made anywhere else would leave it stale, and the
  /// screen that made the change cannot reach back here to say so. So the page
  /// listens to the repository (which notifies after every write and restore)
  /// and refreshes itself quietly, see [_onRepositoryChanged].
  QuarryRepository? _repository;
  late final Coalescer _backgroundRefresh = Coalescer(
    window: _repoChangeWindow,
    onFire: _runBackgroundRefresh,
  );

  /// [PagedListController.generation] as of the latest repository change. If
  /// the generation has moved by the time the coalescing window closes, a
  /// [PagedListController.loadFirst] started after the change and already read
  /// the new data, so there is nothing left to refresh.
  int _generationAtLastChange = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Build the controller once — the fetch fn captures the repo reference
    // so it always uses the current session.
    if (!_controllerInitialised) {
      _controllerInitialised = true;
      _controller = _buildController();
      _controller.loadFirst();
      _repository = RepositoryScope.read(context)
        ..addListener(_onRepositoryChanged);
    }
  }

  bool _controllerInitialised = false;

  PagedListController<LoadEntry> _buildController() {
    final repo = RepositoryScope.read(context);
    return PagedListController<LoadEntry>(
      idOf: (l) => l.id,
      fetch: ({required int offset, required int limit}) async {
        final f = _filters;
        // Resolve text search against in-memory master data.
        // For a text query we try to match against customer names, truck
        // numbers, and product names. If a match is found we pass the id as a
        // server-side filter. Challan/driver search is passed directly to the
        // server (ILIKE on challan_number/driver_name).
        String? resolvedCustomer = f.customerId;
        String? resolvedProduct = f.productId;
        final queryText = f.searchQuery.trim();
        String? searchQuery = queryText.isNotEmpty ? queryText : null;

        if (searchQuery != null && resolvedCustomer == null) {
          final match = repo.customers
              .where(
                (c) =>
                    c.name.toLowerCase().contains(searchQuery!.toLowerCase()) ||
                    c.phone.contains(searchQuery),
              )
              .toList();
          if (match.length == 1) {
            resolvedCustomer = match.first.id;
            searchQuery = null; // Resolved to ID, don't send to server.
          }
        }
        if (searchQuery != null && resolvedProduct == null) {
          final match = repo.products
              .where(
                (p) =>
                    p.name.toLowerCase().contains(searchQuery!.toLowerCase()),
              )
              .toList();
          if (match.length == 1) {
            resolvedProduct = match.first.id;
            searchQuery = null; // Resolved to ID, don't send to server.
          }
        }

        final rows = await repo.fetchLoadsPage(
          offset: offset,
          limit: limit,
          customerId: resolvedCustomer,
          productId: resolvedProduct,
          paymentStatus: f.paymentStatus?.name,
          dateFrom: f.dateRange?.start,
          dateTo: f.dateRange?.end,
          searchQuery: searchQuery,
        );

        return rows;
      },
    );
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _backgroundRefresh.dispose();
    _repository?.removeListener(_onRepositoryChanged);
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _applyFilters(LoadsFilters filters) {
    if (filters == _filters) return;
    setState(() => _filters = filters);
    // Supersedes any load still in flight (see PagedListController), so the
    // list always ends up matching the filters on screen.
    _controller.loadFirst();
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(_searchDebounceDelay, () {
      if (!mounted) return;
      _applyFilters(_filters.copyWith(searchQuery: value));
    });
  }

  /// The repository changed (a load, payment, expense or restore was saved
  /// somewhere). Start, or join, a coalescing window; one background refresh
  /// follows when it closes.
  void _onRepositoryChanged() {
    _generationAtLastChange = _controller.generation;
    _backgroundRefresh.trigger();
  }

  void _runBackgroundRefresh() {
    if (!mounted) return;

    // A loadFirst started after the change, so it already read the new data
    // (this is the "skip while a user-driven load is running" case).
    if (_controller.generation != _generationAtLastChange) return;

    // A page load that began BEFORE the change is still running (a scroll to
    // the next page, say). It may not include the change, and a refresh now
    // would knock it aside, so wait for it and look again: still one refresh.
    if (_controller.isLoading) {
      _backgroundRefresh.trigger();
      return;
    }

    // Quiet by design: no spinner, no toast, and the list stays as it is if
    // this fails. It reads only; it never writes to the repository, so it
    // cannot cause another notification and cannot trigger itself.
    unawaited(_controller.refresh().catchError((Object _) {}));
  }

  /// Pull-to-refresh: keeps the list on failure and shows ONE toast.
  Future<void> _refresh() async {
    try {
      await _controller.refresh();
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

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sales History'),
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
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => _buildBody(context, canWrite),
      ),
    );
  }

  Widget _buildBody(BuildContext context, bool canWrite) {
    final c = _controller;

    // Active filter chips.
    final hasFilters = !_filters.isEmpty;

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
              hintText: 'Search customer, truck, product, challan',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: _onSearchChanged,
          ),
        ),

        // Active filter chips — only shown when at least one is active.
        if (hasFilters)
          _ActiveFilterRow(
            filters: _filters,
            repository: RepositoryScope.read(context),
            onClear: (updated) => _applyFilters(updated),
            onClearAll: () => _applyFilters(const LoadsFilters()),
          ),

        // Count + total row.
        if (!c.isLoadingFirst)
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: (Dimensions.width10 * 1.6),
              vertical: (Dimensions.height10 * 0.6),
            ),
            child: Row(
              children: [
                Text(
                  '${c.items.length}${c.hasMore ? '+' : ''} loads',
                  style: TextStyle(
                    color: context.colors.textSecondary,
                    fontSize: (Dimensions.font16 * 0.8125),
                  ),
                ),
                const Spacer(),
                Text(
                  Fmt.money(c.items.fold(0.0, (s, l) => s + l.totalAmount)),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),
          ),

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

    // First load failed — error with retry.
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
              icon: Icons.history,
              title: 'No matching loads',
              message: canWrite
                  ? 'Adjust filters or record a new load.'
                  : 'Adjust filters to see other loads.',
              action: canWrite
                  ? ElevatedButton.icon(
                      onPressed: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const LoadFormPage(),
                          ),
                        );
                        c.reload();
                      },
                      icon: const Icon(Icons.add),
                      label: const Text('New Load'),
                    )
                  : null,
            ),
          ],
        ),
      );
    }

    // The main list: items + optional bottom row (loading / retry / end).
    final itemCount = c.items.length + 1; // +1 for the bottom sentinel row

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
              return LoadListTile(load: c.items[i], onMutated: c.reload);
            }
            // Bottom sentinel row.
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
    final result = await showModalBottomSheet<LoadsFilters>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _LoadsFilterSheet(current: _filters, repository: repo),
    );
    if (result != null) _applyFilters(result);
  }
}

// ── Bottom row ───────────────────────────────────────────────────────────────

class _BottomRow extends StatelessWidget {
  const _BottomRow({required this.controller});

  final PagedListController<LoadEntry> controller;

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
    // hasMore but not loading and no error — invisible spacer (scroll will
    // trigger loadMore via the NotificationListener).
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

  final LoadsFilters filters;
  final dynamic repository; // QuarryRepository — avoid import cycle
  final void Function(LoadsFilters) onClear;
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
    if (filters.productId != null) {
      final name = repo.productById(filters.productId)?.name ?? 'Product';
      chips.add(
        _FilterChipData(
          label: name,
          onRemove: () => onClear(filters.copyWith(clearProduct: true)),
        ),
      );
    }
    if (filters.paymentStatus != null) {
      chips.add(
        _FilterChipData(
          label: filters.paymentStatus!.label,
          onRemove: () => onClear(filters.copyWith(clearStatus: true)),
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

class _LoadsFilterSheet extends StatefulWidget {
  const _LoadsFilterSheet({required this.current, required this.repository});

  final LoadsFilters current;

  /// Typed on purpose. Held as `dynamic`, the dropdown builders below lose
  /// their element type and throw a _TypeError when the sheet is built
  /// (a dropdown item of type Object is not a subtype of the String? one the
  /// dropdown expects), which shows as a blank grey sheet in a release build.
  final QuarryRepository repository;

  @override
  State<_LoadsFilterSheet> createState() => _LoadsFilterSheetState();
}

class _LoadsFilterSheetState extends State<_LoadsFilterSheet> {
  late LoadsFilters _draft;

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
                      setState(() => _draft = const LoadsFilters()),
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

            // Product.
            _sectionLabel(context, 'Product'),
            SizedBox(height: (Dimensions.height10 * 0.6)),
            DropdownButtonFormField<String?>(
              initialValue: _draft.productId,
              decoration: const InputDecoration(hintText: 'Any product'),
              items: [
                const DropdownMenuItem(value: null, child: Text('Any product')),
                ...repo.products.map<DropdownMenuItem<String?>>(
                  (p) => DropdownMenuItem(value: p.id, child: Text(p.name)),
                ),
              ],
              onChanged: (v) => setState(
                () => _draft = _draft.copyWith(
                  productId: v,
                  clearProduct: v == null,
                ),
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 1.4)),

            // Payment status chips.
            _sectionLabel(context, 'Payment status'),
            SizedBox(height: (Dimensions.height10 * 0.6)),
            Wrap(
              spacing: (Dimensions.width10 * 0.8),
              children: [
                FilterChip(
                  label: const Text('Any'),
                  selected: _draft.paymentStatus == null,
                  onSelected: (_) => setState(
                    () => _draft = _draft.copyWith(clearStatus: true),
                  ),
                ),
                ...PaymentStatus.values.map(
                  (s) => FilterChip(
                    label: Text(s.label),
                    selected: _draft.paymentStatus == s,
                    onSelected: (v) => setState(
                      () => _draft = _draft.copyWith(
                        paymentStatus: v ? s : null,
                        clearStatus: !v,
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

// ── LoadListTile (reusable, used in history and dashboard) ───────────────────

/// Reusable list tile for a load.
///
/// [onMutated] is called after a successful save/edit/delete so the parent
/// paged list can reload from the top. It is optional so the dashboard can
/// use the tile without pagination.
class LoadListTile extends StatelessWidget {
  const LoadListTile({super.key, required this.load, this.onMutated});

  final LoadEntry load;

  /// Called after a successful write that changes this load. When present,
  /// navigating to [LoadDetailPage] passes this callback so deletes/edits
  /// from the detail view trigger a reload of the parent list.
  final VoidCallback? onMutated;

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final colors = context.colors;
    final customer = repo.customerById(load.customerId);
    final truck = repo.truckById(load.truckId);
    final product = repo.productById(load.productId);
    final unit = MeasurementUnit.fromName(load.unit);

    return InkWell(
      borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => LoadDetailPage(loadId: load.id, initial: load),
          ),
        );
        onMutated?.call();
      },
      child: SectionCard(
        padding: EdgeInsets.symmetric(
          horizontal: (Dimensions.width10 * 1.4),
          vertical: (Dimensions.height10 * 1.2),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          customer?.name ?? 'Customer',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: colors.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      SizedBox(width: (Dimensions.width10 * 0.8)),
                      PaymentStatusChip(
                        status: load.paymentStatus,
                        dense: true,
                      ),
                    ],
                  ),
                  SizedBox(height: (Dimensions.height10 * 0.3)),
                  Text(
                    '${product?.name ?? ''} · ${Fmt.qty(load.quantity)} ${unit.shortLabel} · ${truck?.number ?? ''}',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.78125),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  SizedBox(height: (Dimensions.height10 * 0.3)),
                  Text(
                    Fmt.dateTime(load.loadedAt),
                    style: TextStyle(
                      color: colors.textTertiary,
                      fontSize: (Dimensions.font16 * 0.71875),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: Dimensions.width10),
            Text(
              Fmt.money(load.totalAmount),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: colors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
