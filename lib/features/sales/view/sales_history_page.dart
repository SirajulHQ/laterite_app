import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/coalescer.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/quarry_time.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_search_field.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/paged_list_controller.dart';
import '../../../core/widgets/paged_list_footer.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../../core/enums/enums.dart';
import '../../auth/controller/auth_scope.dart';
import '../../auth/model/auth_session.dart';
import '../../auth/model/permissions.dart';
import '../../loading/model/load_entry.dart';
import '../../loading/controller/quarry_repository.dart';
import '../../loading/controller/repository_scope.dart';
import '../../sales/view/load_form_page.dart';
import '../model/loads_filters.dart';
import '../widgets/load_list_tile.dart';
import '../widgets/sales_filter_sheet.dart';

/// Paginated, server-filtered history of every load / sale.
class SalesHistoryPage extends StatefulWidget {
  const SalesHistoryPage({super.key});

  @override
  State<SalesHistoryPage> createState() => _SalesHistoryPageState();
}

class _SalesHistoryPageState extends State<SalesHistoryPage> {
  static const _searchDebounceDelay = Duration(milliseconds: 300);
  static const _repoChangeWindow = Duration(seconds: 1);

  late PagedListController<LoadEntry> _controller;
  LoadsFilters _filters = const LoadsFilters();
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  Timer? _searchDebounce;

  Map<String, dynamic>? _summary;
  String? _summaryError;
  int _summarySeq = 0;

  QuarryRepository? _repository;
  late final Coalescer _backgroundRefresh = Coalescer(
    window: _repoChangeWindow,
    onFire: _runBackgroundRefresh,
  );
  int _generationAtLastChange = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_controllerInitialised) {
      _controllerInitialised = true;
      _controller = _buildController();
      _controller.loadFirst();
      _loadSummary();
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
        final resolved = _resolve(repo, _filters);
        return repo.fetchLoadsPage(
          offset: offset,
          limit: limit,
          customerId: resolved.customerId,
          productId: resolved.productId,
          truckId: resolved.truckId,
          paymentStatus: _filters.paymentStatus?.name,
          dateFrom: _filters.dateRange?.start,
          dateTo: _filters.dateRange?.end,
          searchQuery: resolved.searchQuery,
        );
      },
    );
  }

  /// Turns [filters] into the server query: a search that matches exactly one
  /// customer or product becomes that id, as the list and the totals expect.
  static ({
    String? customerId,
    String? productId,
    String? truckId,
    String? searchQuery,
  })
  _resolve(QuarryRepository repo, LoadsFilters filters) {
    String? customerId = filters.customerId;
    String? productId = filters.productId;
    String? truckId;
    final queryText = filters.searchQuery.trim();
    String? searchQuery = queryText.isEmpty ? null : queryText;

    if (searchQuery != null && customerId == null) {
      final query = searchQuery.toLowerCase();
      final matches = repo.customers
          .where(
            (customer) =>
                customer.name.toLowerCase().contains(query) ||
                customer.phone.contains(searchQuery!),
          )
          .toList();
      if (matches.length == 1) {
        customerId = matches.first.id;
        searchQuery = null;
      }
    }
    if (searchQuery != null && productId == null) {
      final query = searchQuery.toLowerCase();
      final matches = repo.products
          .where((product) => product.name.toLowerCase().contains(query))
          .toList();
      if (matches.length == 1) {
        productId = matches.first.id;
        searchQuery = null;
      }
    }
    if (searchQuery != null) {
      final query = searchQuery.toLowerCase();
      final matches = repo.trucks
          .where((truck) => truck.number.toLowerCase().contains(query))
          .toList();
      if (matches.length == 1) {
        truckId = matches.first.id;
        searchQuery = null;
      }
    }
    return (
      customerId: customerId,
      productId: productId,
      truckId: truckId,
      searchQuery: searchQuery,
    );
  }

  /// How many loads [filters] would show, from the server's exact summary.
  /// Feeds the filter sheet's "Apply Filters (N)".
  static Future<int?> _countMatching(
    QuarryRepository repo,
    LoadsFilters filters,
  ) async {
    final resolved = _resolve(repo, filters);
    final summary = await repo.fetchLoadsSummary(
      customerId: resolved.customerId,
      productId: resolved.productId,
      truckId: resolved.truckId,
      paymentStatus: filters.paymentStatus?.name,
      dateFrom: filters.dateRange?.start,
      dateTo: filters.dateRange?.end,
      searchQuery: resolved.searchQuery,
    );
    return (summary['total_count'] as num?)?.toInt();
  }

  /// "Name · Address" for the signed-in quarry, or null without a name.
  static String? _quarryLabel(AuthSession? session) {
    final name = session?.quarryName?.trim() ?? '';
    if (name.isEmpty) return null;
    final address = session!.quarryAddress.trim().replaceAll(
      RegExp(r'\s*\n\s*'),
      ', ',
    );
    return address.isEmpty ? name : '$name · $address';
  }

  Future<Object?> _loadSummary({bool keepOnError = false}) async {
    final seq = ++_summarySeq;
    final repo = RepositoryScope.read(context);
    final resolved = _resolve(repo, _filters);
    try {
      final summary = await repo.fetchLoadsSummary(
        customerId: resolved.customerId,
        productId: resolved.productId,
        truckId: resolved.truckId,
        paymentStatus: _filters.paymentStatus?.name,
        dateFrom: _filters.dateRange?.start,
        dateTo: _filters.dateRange?.end,
        searchQuery: resolved.searchQuery,
      );
      if (!mounted || seq != _summarySeq) return null;
      setState(() {
        _summary = summary;
        _summaryError = null;
      });
      return null;
    } catch (error) {
      if (!mounted || seq != _summarySeq) return null;
      setState(() {
        if (!keepOnError) _summary = null;
        _summaryError = friendlyErrorMessage(error);
      });
      return error;
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _backgroundRefresh.dispose();
    _repository?.removeListener(_onRepositoryChanged);
    _controller.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _applyFilters(LoadsFilters filters) {
    if (filters == _filters) return;
    setState(() => _filters = filters);
    _controller.loadFirst();
    _loadSummary();
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(_searchDebounceDelay, () {
      if (!mounted) return;
      _applyFilters(_filters.copyWith(searchQuery: value));
    });
  }

  void _onRepositoryChanged() {
    _generationAtLastChange = _controller.generation;
    _backgroundRefresh.trigger();
  }

  void _runBackgroundRefresh() {
    if (!mounted) return;
    if (_controller.generation != _generationAtLastChange) return;

    if (_controller.isLoading) {
      _backgroundRefresh.trigger();
      return;
    }

    unawaited(
      Future.wait<Object?>([
        _controller.refresh().then<Object?>((_) => null),
        _loadSummary(keepOnError: true),
      ]).catchError((Object _) => <Object?>[]),
    );
  }

  /// Pull-to-refresh: keeps the list on failure and shows ONE toast.
  Future<void> _refresh() async {
    Object? listError;
    try {
      await _controller.refresh();
    } catch (error) {
      listError = error;
    }
    // The exact summary RPC was added after the paged list. A database that
    // has not received that migration may still refresh its rows normally;
    // keep the summary card unavailable without turning the whole gesture into
    // a failure or exposing a raw PostgREST "function not found" message.
    await _loadSummary(keepOnError: true);
    if (listError != null && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(listError));
    }
  }

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final quarryLabel = _quarryLabel(AuthScope.of(context).session);

    return Scaffold(
      backgroundColor: context.colors.background,
      appBar: SlateAppBar(
        title: 'Sales History',
        subtitle: quarryLabel ?? 'All quarry loads',
        toolbarHeight: dimensions.height(66, minScale: 0.9),
        titleSpacing: dimensions.width(16),
        actions: [
          SizedBox.square(
            dimension: dimensions.touchHeight(48),
            child: IconButton(
              tooltip: 'Filter',
              padding: EdgeInsets.zero,
              iconSize: dimensions.scale(24),
              icon: Badge(
                isLabelVisible: !_filters.isEmpty,
                backgroundColor: AppColors.accent,
                child: const Icon(Icons.tune_rounded),
              ),
              onPressed: () => _openFilterSheet(context, repo),
            ),
          ),
          SizedBox(width: dimensions.width(6)),
        ],
      ),
      floatingActionButton: canWrite
          ? FloatingActionButton(
              heroTag: 'sales_add_load',
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const LoadFormPage()),
                );
                await _controller.reload();
                await _loadSummary();
              },
              child: Icon(Icons.add, size: dimensions.scale(26)),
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
        Padding(
          padding: dimensions.insets(left: 16, top: 14, right: 16),
          child: AppSearchField(
            controller: _searchController,
            hint: 'Search challan, customer, KL plate…',
            onChanged: _onSearchChanged,
          ),
        ),
        SizedBox(height: dimensions.height(10)),
        _quickFilters(context),
        SizedBox(height: dimensions.height(12)),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: dimensions.width(16)),
          child: _filteredTotalCard(context),
        ),
        SizedBox(height: dimensions.height(10)),
        Expanded(child: _buildList(context, canWrite)),
      ],
    );
  }

  Widget _quickFilters(BuildContext context) {
    final dimensions = context.dimensions;
    final chipHeight = dimensions.height(44, minScale: 1, maxScale: 1.05);
    final dateLabel = _filters.dateRange == null
        ? 'All Dates'
        : LoadsDateRanges.compactLabel(_filters.dateRange!);
    return SizedBox(
      height: chipHeight,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: dimensions.width(16)),
        child: Row(
          children: [
            _QuickFilterChip(
              label: dateLabel,
              icon: Icons.calendar_today_outlined,
              selected: _filters.dateRange != null,
              onTap: () =>
                  _openFilterSheet(context, RepositoryScope.read(context)),
            ),
            SizedBox(width: dimensions.width(8)),
            _QuickFilterChip(
              label: 'All Status',
              selected: _filters.paymentStatus == null,
              onTap: () => _applyFilters(_filters.copyWith(clearStatus: true)),
            ),
            SizedBox(width: dimensions.width(8)),
            _QuickFilterChip(
              label: 'Paid',
              selected: _filters.paymentStatus == PaymentStatus.paid,
              onTap: () => _applyFilters(
                _filters.copyWith(paymentStatus: PaymentStatus.paid),
              ),
            ),
            SizedBox(width: dimensions.width(8)),
            _QuickFilterChip(
              label: 'Due',
              selected: _filters.paymentStatus == PaymentStatus.credit,
              onTap: () => _applyFilters(
                _filters.copyWith(paymentStatus: PaymentStatus.credit),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filteredTotalCard(BuildContext context) {
    final dimensions = context.dimensions;
    final summary = _summary;
    final count = (summary?['total_count'] as num?)?.toInt();
    final quantity = (summary?['total_quantity'] as num?)?.toDouble();
    final quantityUnit = summary?['quantity_unit'] as String?;
    final amount = (summary?['total_amount'] as num?)?.toDouble();

    return Container(
      padding: dimensions.insets(left: 15, top: 11, right: 15, bottom: 11),
      decoration: BoxDecoration(
        color: AppColors.primary,
        borderRadius: BorderRadius.circular(dimensions.scale(9)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Filtered Total',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.65),
                    fontSize: dimensions.font(11.5),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: dimensions.height(3)),
                Text(
                  summary == null
                      ? (_summaryError == null
                            ? 'Loading…'
                            : 'Total unavailable')
                      : '$count loads · ${_summaryQuantityLabel(quantity ?? 0, quantityUnit)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.88),
                    fontSize: dimensions.font(13),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: dimensions.width(12)),
          Flexible(
            child: Text(
              amount == null ? '—' : Fmt.money(amount),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: AppColors.accent,
                fontSize: dimensions.font(18),
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _summaryQuantityLabel(double quantity, String? unitName) {
    final unit = unitName == null ? null : MeasurementUnit.fromName(unitName);
    if (unit != null) {
      final label = switch (unit) {
        MeasurementUnit.tonnes => 'tons',
        MeasurementUnit.truckLoad => 'loads',
        _ => unit.shortLabel,
      };
      return '${Fmt.qty(quantity)} $label';
    }
    return '${Fmt.qty(quantity)} total quantity';
  }

  Widget _buildList(BuildContext context, bool canWrite) {
    final dimensions = context.dimensions;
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
            SizedBox(height: dimensions.height(40)),
            EmptyState(
              icon: Icons.error_outline,
              title: 'Could not load',
              message: c.error,
              action: ElevatedButton(
                onPressed: () {
                  c.retry();
                  _loadSummary();
                },
                child: const Text('Retry'),
              ),
            ),
          ],
        ),
      );
    }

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
                        await c.reload();
                        await _loadSummary();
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

    final itemCount = c.items.length + 1;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification is ScrollEndNotification &&
              notification.metrics.extentAfter < dimensions.height(200)) {
            c.loadMore();
          }
          return false;
        },
        child: ListView.builder(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: dimensions.insets(left: 16, right: 16, bottom: 84),
          itemCount: itemCount,
          itemBuilder: (context, index) {
            if (index == c.items.length) {
              return PagedListFooter(controller: c);
            }
            final load = c.items[index];
            final showHeader =
                index == 0 ||
                !_sameDay(c.items[index - 1].loadedAt, load.loadedAt);
            return Padding(
              padding: EdgeInsets.only(bottom: dimensions.height(10)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showHeader) ...[
                    if (index > 0) SizedBox(height: dimensions.height(6)),
                    _dateHeader(context, load.loadedAt, c.items),
                    SizedBox(height: dimensions.height(10)),
                  ],
                  LoadListTile(load: load, onMutated: c.reload),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _dateHeader(
    BuildContext context,
    DateTime day,
    List<LoadEntry> items,
  ) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final group = items.where((load) => _sameDay(load.loadedAt, day));
    final count = group.length;
    final amount = group.fold<double>(0, (sum, load) => sum + load.totalAmount);
    return Row(
      children: [
        Expanded(
          child: Text(
            Fmt.quarryDate(day),
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: dimensions.font(13),
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Flexible(
          child: Text(
            '$count ${count == 1 ? 'load' : 'loads'} · ${Fmt.money(amount)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: dimensions.font(11.5),
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }

  /// Same quarry (IST) day, whatever timezone the phone is in.
  static bool _sameDay(DateTime a, DateTime b) => QuarryTime.sameDay(a, b);

  Future<void> _openFilterSheet(
    BuildContext context,
    QuarryRepository repo,
  ) async {
    // The visible search may still be inside its 300 ms debounce. Freeze that
    // value into the sheet draft and cancel the timer so Apply/Reset cannot
    // overwrite it with an older query.
    _searchDebounce?.cancel();
    final visibleSearch = _searchController.text;
    final current = _filters.copyWith(searchQuery: visibleSearch);
    final result = await showSalesFilterSheet(
      context,
      current: current,
      products: repo.products,
      quarryLabel: _quarryLabel(AuthScope.read(context).session),
      countMatching: (filters) => _countMatching(repo, filters),
    );
    if (!mounted) return;
    if (result == null) {
      // Closing the sheet still flushes any search text that was pending when
      // it opened; it does not discard what the user typed on the page.
      _applyFilters(_filters.copyWith(searchQuery: visibleSearch));
      return;
    }
    // Search lives in the page field, outside this sheet; every sheet action
    // preserves it. Apply only commits date/status/product controls.
    _applyFilters(result.copyWith(searchQuery: visibleSearch));
  }
}

class _QuickFilterChip extends StatelessWidget {
  const _QuickFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final height = dimensions.height(44, minScale: 1, maxScale: 1.05);
    return SizedBox(
      height: height,
      child: Material(
        color: selected ? AppColors.primary : colors.card,
        shape: StadiumBorder(
          side: BorderSide(color: selected ? AppColors.primary : colors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: dimensions.width(14)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: dimensions.scale(16),
                    color: selected ? Colors.white : colors.textPrimary,
                  ),
                  SizedBox(width: dimensions.width(6)),
                ],
                Text(
                  label,
                  style: TextStyle(
                    color: selected ? Colors.white : colors.textPrimary,
                    fontSize: dimensions.font(12),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
