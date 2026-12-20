import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/coalescer.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_search_field.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_repository.dart';
import '../../loading/controller/repository_scope.dart';
import '../../reports/model/report_range.dart';
import '../model/truck.dart';
import '../model/truck_filters.dart';
import '../model/truck_labels.dart';
import '../model/truck_period_stats.dart';
import '../widgets/truck_widgets.dart';
import 'truck_detail_page.dart';
import 'truck_form_page.dart';

/// Trucks & Fleet, styled to the Quarry Manager reference: the fleet count in
/// the header, a search pill, and one card per truck with its status, people,
/// type, capacity and this month's trips.
///
/// The trip count comes from one bounded `truck_stats_range` read for the
/// current IST month, the same read the truck detail uses, so the two always
/// agree.
class TrucksPage extends StatefulWidget {
  const TrucksPage({super.key, this.clock});

  /// Source of "now" for the month's stats. Defaults to [DateTime.now].
  final DateTime Function()? clock;

  @override
  State<TrucksPage> createState() => _TrucksPageState();
}

class _TrucksPageState extends State<TrucksPage> {
  static const _repoChangeWindow = Duration(seconds: 1);

  final _search = TextEditingController();
  String _query = '';

  /// This month's per-truck stats. Null until the first read answers; once
  /// loaded it is only replaced by a newer read.
  List<TruckPeriodStats>? _stats;
  bool _statsFailed = false;
  int _statsSeq = 0;

  /// True while a pull-to-refresh reloads the repository. Its notification
  /// must not schedule a second stats read: the pull reads them itself.
  bool _refreshing = false;

  QuarryRepository? _repository;
  late final Coalescer _reloadOnChange = Coalescer(
    window: _repoChangeWindow,
    onFire: _reloadQuietly,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final repo = RepositoryScope.read(context);
    if (!identical(repo, _repository)) {
      _repository?.removeListener(_onRepositoryChanged);
      _repository = repo..addListener(_onRepositoryChanged);
      _loadStats();
    }
  }

  void _onRepositoryChanged() {
    if (!_refreshing) _reloadOnChange.trigger();
  }

  void _reloadQuietly() {
    if (!mounted) return;
    _loadStats();
  }

  @override
  void dispose() {
    _reloadOnChange.dispose();
    _repository?.removeListener(_onRepositoryChanged);
    _search.dispose();
    super.dispose();
  }

  ReportRange get _month => ReportRange.preset(
    ReportPreset.thisMonth,
    now: (widget.clock ?? DateTime.now)(),
  );

  Future<Object?> _loadStats() async {
    final seq = ++_statsSeq;
    final repo = RepositoryScope.read(context);
    try {
      final stats = await repo.fetchTruckStatsRange(_month);
      if (!mounted || seq != _statsSeq) return null;
      setState(() {
        _stats = stats;
        _statsFailed = false;
      });
      return null;
    } catch (error) {
      if (!mounted || seq != _statsSeq) return null;
      // Keep the counts already on screen; only a screen with none says so.
      if (_stats == null) setState(() => _statsFailed = true);
      return error;
    }
  }

  Future<void> _refresh() async {
    final repo = RepositoryScope.read(context);
    _reloadOnChange.cancel();
    _refreshing = true;
    try {
      await repo.refresh();
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
      return;
    } finally {
      _refreshing = false;
    }
    final statsError = await _loadStats();
    if (statsError != null && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(statsError));
    }
  }

  void _clearSearch() {
    _search.clear();
    setState(() => _query = '');
  }

  void _openForm() => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => const TruckFormPage()),
  );

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final all = repo.trucks;
    final trucks = TruckFilters.apply(
      trucks: all,
      stats: null,
      query: _query,
      filter: TruckFilter.all,
    );

    return Scaffold(
      backgroundColor: colors.background,
      appBar: SlateAppBar(
        title: 'Trucks & Fleet',
        titleFontSize: 17,
        titleSpacing: 0,
        toolbarHeight: d.touchHeight(56),
        actions: [
          Center(
            child: Padding(
              padding: EdgeInsets.only(right: d.width(16)),
              child: Text(
                TruckLabels.fleetCount(all.length),
                key: const ValueKey('trucks-count'),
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
      floatingActionButton: (!canWrite || all.isEmpty)
          ? null
          : FloatingActionButton(
              heroTag: 'fab_add_truck',
              tooltip: 'Add truck',
              elevation: 3,
              backgroundColor: AppColors.accent,
              foregroundColor: AppColors.onAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(d.scale(16)),
              ),
              onPressed: _openForm,
              child: Icon(Icons.add_rounded, size: d.scale(28)),
            ),
      body: Column(
        children: [
          if (all.isNotEmpty)
            Padding(
              padding: d.insets(left: 16, top: 16, right: 16),
              child: AppSearchField(
                controller: _search,
                hint: 'Search KL plate, driver, owner...',
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: all.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        EmptyState(
                          icon: Icons.local_shipping_outlined,
                          title: 'No trucks yet',
                          message: canWrite
                              ? 'Save trucks once to reuse them on every load.'
                              : null,
                          action: canWrite
                              ? ElevatedButton.icon(
                                  onPressed: _openForm,
                                  icon: const Icon(Icons.add),
                                  label: const Text('Add Truck'),
                                )
                              : null,
                        ),
                      ],
                    )
                  : trucks.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        NoMatchesState(
                          message: TruckFilters.noMatchesMessage(
                            _query,
                            TruckFilter.all,
                          ),
                          onClear: _clearSearch,
                        ),
                      ],
                    )
                  : ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: d.insets(
                        left: 16,
                        top: 18,
                        right: 16,
                        bottom: 96,
                      ),
                      itemCount: trucks.length,
                      separatorBuilder: (_, _) =>
                          SizedBox(height: d.height(12)),
                      itemBuilder: (context, i) {
                        final truck = trucks[i];
                        final stats = _stats;
                        return _TruckCard(
                          key: ValueKey('truck-card-${truck.id}'),
                          truck: truck,
                          tripsLabel: TruckLabels.trips(
                            stats == null
                                ? null
                                : TruckPeriodStats.forTruck(stats, truck.id),
                            failed: _statsFailed,
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TruckCard extends StatelessWidget {
  const _TruckCard({super.key, required this.truck, required this.tripsLabel});

  final Truck truck;

  /// "14 trips", "… trips" while loading, or "— trips" if unavailable.
  final String tripsLabel;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final muted = TextStyle(color: AppColors.textMuted, fontSize: d.font(14));

    return FleetCard(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => TruckDetailPage(truckId: truck.id)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  truck.number,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: d.font(17),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SizedBox(width: d.width(8)),
              TruckStatusPill(status: truck.status),
            ],
          ),
          SizedBox(height: d.height(4)),
          Text(
            TruckLabels.people(truck),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: muted,
          ),
          SizedBox(height: d.height(10)),
          const FleetDivider(),
          SizedBox(height: d.height(10)),
          Row(
            children: [
              Expanded(
                child: Text(
                  TruckLabels.typeAndCapacity(truck),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: muted,
                ),
              ),
              SizedBox(width: d.width(8)),
              Text(
                tripsLabel,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: d.font(14),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
