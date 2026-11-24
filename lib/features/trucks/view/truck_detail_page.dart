import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/coalescer.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/paged_list_controller.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_controller.dart';
import '../../loading/controller/repository_provider.dart';
import '../../loading/model/load_entry.dart';
import '../../sales/view/load_detail_page.dart';
import '../model/truck_stats.dart';
import 'truck_form_page.dart';

/// Truck history: profile, load count, total sales handled and the loads.
///
/// Everything numeric comes from the server:
///  * "Total loads" and "Sales handled" are the truck's row in
///    `v_truck_stats` (live loads only), never a sum of the rows on screen. A
///    truck with no row has no loads, which reads as 0 and 0;
///  * "Load history" is the loads read filtered to this truck, newest first,
///    a page at a time, so a truck with thousands of loads costs one page.
///
/// While a number is being read it shows "…", and if it cannot be read it
/// shows "—": never a 0 that might be wrong.
///
/// The page stays correct when a load is added, edited or deleted from
/// anywhere: it listens to the repository (which notifies after every write)
/// and reloads the header and the list, gathered into one reload per second.
class TruckDetailPage extends StatefulWidget {
  const TruckDetailPage({super.key, required this.truckId});

  final String truckId;

  @override
  State<TruckDetailPage> createState() => _TruckDetailPageState();
}

class _TruckDetailPageState extends State<TruckDetailPage> {
  static const _repoChangeWindow = Duration(seconds: 1);

  late PagedListController<LoadEntry> _controller;
  final _scrollController = ScrollController();
  bool _initialised = false;

  /// This truck's `v_truck_stats` entry; null until the first read lands.
  TruckStats? _stats;

  /// True when the header numbers could not be read and there is nothing
  /// earlier to show.
  bool _statsFailed = false;

  /// Bumped by every [_loadStats]; a reply whose number is no longer the
  /// latest is stale and is discarded.
  int _statsSeq = 0;

  QuarryRepository? _repository;
  late final Coalescer _backgroundRefresh = Coalescer(
    window: _repoChangeWindow,
    onFire: _runBackgroundRefresh,
  );

  /// [PagedListController.generation] as of the latest repository change; see
  /// [_runBackgroundRefresh].
  int _generationAtLastChange = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialised) {
      _initialised = true;
      final repo = RepositoryScope.read(context);
      _controller = PagedListController<LoadEntry>(
        idOf: (l) => l.id,
        fetch: ({required int offset, required int limit}) =>
            repo.fetchLoadsPage(
              offset: offset,
              limit: limit,
              truckId: widget.truckId,
            ),
      );
      _controller.loadFirst();
      _loadStats();
      _repository = repo..addListener(_onRepositoryChanged);
    }
  }

  @override
  void dispose() {
    _backgroundRefresh.dispose();
    _repository?.removeListener(_onRepositoryChanged);
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Reads this truck's header numbers. Returns the error if it failed (null
  /// on success, or if a newer read has taken over). Numbers already on
  /// screen are kept when a later read fails; with nothing earlier to show the
  /// header shows a dash.
  Future<Object?> _loadStats() async {
    final seq = ++_statsSeq;
    final repo = RepositoryScope.read(context);
    try {
      final all = await repo.fetchTruckStats();
      if (!mounted || seq != _statsSeq) return null;
      setState(() {
        _stats = TruckStats.forTruck(all, widget.truckId);
        _statsFailed = false;
      });
      return null;
    } catch (error) {
      if (!mounted || seq != _statsSeq) return null;
      if (_stats == null) setState(() => _statsFailed = true);
      return error;
    }
  }

  /// The repository changed (a load was saved, edited or deleted somewhere).
  /// Start, or join, a coalescing window; one background reload follows when
  /// it closes.
  void _onRepositoryChanged() {
    _generationAtLastChange = _controller.generation;
    _backgroundRefresh.trigger();
  }

  void _runBackgroundRefresh() {
    if (!mounted) return;

    // The header always re-reads. Quiet by design: no toast, and the numbers
    // already shown stay if this fails.
    _loadStats();

    // A loadFirst started after the change, so the list already read the new
    // data.
    if (_controller.generation != _generationAtLastChange) return;

    // A page load that began BEFORE the change is still running: it may not
    // include the change, and a refresh now would knock it aside, so wait for
    // it and look again. Still one refresh.
    if (_controller.isLoading) {
      _backgroundRefresh.trigger();
      return;
    }

    unawaited(_controller.refresh().catchError((Object _) {}));
  }

  /// Pull-to-refresh: also reloads the repository's masters (the truck's own
  /// details), keeps everything on screen on a failure and shows ONE toast:
  /// the first thing that fails ends the refresh.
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
    final statsError = await _loadStats();
    if (statsError != null && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(statsError));
    }
  }

  /// A header number: "…" while it is being read, "—" if it could not be.
  String _statText(String Function(TruckStats stats) format) {
    final stats = _stats;
    if (stats != null) return format(stats);
    return _statsFailed ? '—' : '…';
  }

  /// The delete confirmation. The number of loads is the server's count; when
  /// that is not available the sentence drops it rather than claim zero.
  String _deleteMessage(String number) {
    final stats = _stats;
    if (stats == null) {
      return 'Delete "$number"? Its loads will show no truck until restored. '
          '$recentlyDeletedNote';
    }
    if (stats.loadCount > 0) {
      return 'Delete "$number"? Its ${stats.loadCount} load(s) will show no '
          'truck until restored. $recentlyDeletedNote';
    }
    return 'Delete "$number"? $recentlyDeletedNote';
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final truck = repo.truckById(widget.truckId);
    if (truck == null) {
      return const Scaffold(body: Center(child: Text('Truck not found')));
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Truck'),
        actions: canWrite
            ? [
                IconButton(
                  tooltip: 'Edit',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => TruckFormPage(truck: truck),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Delete',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final ok = await confirmDialog(
                      context,
                      title: 'Delete truck?',
                      message: _deleteMessage(truck.number),
                    );
                    if (!ok || !context.mounted) return;
                    try {
                      await RepositoryScope.read(
                        context,
                      ).deleteTruck(widget.truckId);
                      if (context.mounted) Navigator.pop(context);
                    } catch (error) {
                      if (context.mounted) {
                        ToastificationHelper.showError(
                          context,
                          friendlyErrorMessage(error),
                        );
                      }
                    }
                  },
                ),
              ]
            : null,
      ),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => _buildBody(context, repo),
      ),
    );
  }

  Widget _buildBody(BuildContext context, QuarryRepository repo) {
    final c = _controller;
    final colors = context.colors;
    final truck = repo.truckById(widget.truckId);
    // The truck was deleted since the page last built; build() shows "Truck
    // not found" on its next pass.
    if (truck == null) return const SizedBox.shrink();

    // Everything above the load rows scrolls with them.
    final top = <Widget>[
      SectionCard(
        child: Row(
          children: [
            Container(
              width: (Dimensions.radius15 * 3.466667),
              height: (Dimensions.radius15 * 3.466667),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(
                  (Dimensions.radius15 * 0.933333),
                ),
              ),
              child: const Icon(Icons.local_shipping, color: AppColors.primary),
            ),
            SizedBox(width: (Dimensions.width10 * 1.4)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    truck.number,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: (Dimensions.font16 * 1.0625),
                      color: colors.textPrimary,
                    ),
                  ),
                  if (truck.driverName.isNotEmpty)
                    Text(
                      'Driver: ${truck.driverName}'
                      '${truck.driverPhone.isNotEmpty ? ' · ${truck.driverPhone}' : ''}',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: (Dimensions.font16 * 0.8125),
                      ),
                    ),
                  if (truck.truckType.isNotEmpty || truck.capacity > 0)
                    Text(
                      [
                        if (truck.truckType.isNotEmpty) truck.truckType,
                        if (truck.capacity > 0) '${Fmt.qty(truck.capacity)} t',
                      ].join(' · '),
                      style: TextStyle(
                        color: colors.textTertiary,
                        fontSize: (Dimensions.font16 * 0.78125),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      SizedBox(height: (Dimensions.height10 * 1.2)),
      Row(
        children: [
          Expanded(
            child: _stat(
              context,
              'Total loads',
              _statText((s) => '${s.loadCount}'),
            ),
          ),
          SizedBox(width: (Dimensions.width10 * 1.2)),
          Expanded(
            child: _stat(
              context,
              'Sales handled',
              _statText((s) => Fmt.money(s.totalSales)),
            ),
          ),
        ],
      ),
      SizedBox(height: (Dimensions.height10 * 1.6)),
      Text(
        'Load history',
        style: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: (Dimensions.font16 * 0.9375),
          color: colors.textPrimary,
        ),
      ),
      SizedBox(height: (Dimensions.height10 * 0.8)),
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
          'No loads recorded for this truck yet.',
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
          padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
          itemCount: top.length + rowCount,
          itemBuilder: (_, i) {
            if (i < top.length) return top[i];
            if (state != null) return state;
            final j = i - top.length;
            if (j < c.items.length) return _loadTile(context, repo, c.items[j]);
            return _BottomRow(controller: c);
          },
        ),
      ),
    );
  }

  Widget _loadTile(BuildContext context, QuarryRepository repo, LoadEntry l) {
    final colors = context.colors;
    final product = repo.productById(l.productId);
    final customer = repo.customerById(l.customerId);
    return Padding(
      padding: EdgeInsets.only(bottom: (Dimensions.height10 * 0.8)),
      child: InkWell(
        borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.8)),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => LoadDetailPage(loadId: l.id, initial: l),
          ),
        ),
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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product?.name ?? 'Product',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                        fontSize: (Dimensions.font16 * 0.84375),
                      ),
                    ),
                    Text(
                      '${customer?.name ?? ''} · ${Fmt.date(l.loadedAt)}',
                      style: TextStyle(
                        color: colors.textTertiary,
                        fontSize: (Dimensions.font16 * 0.75),
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    Fmt.money(l.totalAmount),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                  PaymentStatusChip(status: l.paymentStatus, dense: true),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stat(BuildContext context, String label, String value) {
    final colors = context.colors;
    return SectionCard(
      padding: EdgeInsets.all((Dimensions.width10 * 1.4)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: (Dimensions.font16 * 0.78125),
            ),
          ),
          SizedBox(height: (Dimensions.height10 * 0.4)),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: (Dimensions.font16 * 1.125),
              color: colors.textPrimary,
            ),
          ),
        ],
      ),
    );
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
    // hasMore but not loading and no error: an invisible spacer. Scrolling
    // triggers the next page through the NotificationListener.
    return const SizedBox.shrink();
  }
}
