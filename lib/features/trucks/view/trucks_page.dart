import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/coalescer.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/list_filter_bar.dart';
import '../model/truck.dart';
import '../model/truck_stats.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_controller.dart';
import '../../loading/controller/repository_provider.dart';
import 'truck_detail_page.dart';
import '../model/truck_filters.dart';
import 'truck_form_page.dart';

/// Reusable truck & driver records, with search and a load filter.
class TrucksPage extends StatefulWidget {
  const TrucksPage({super.key});

  @override
  State<TrucksPage> createState() => _TrucksPageState();
}

class _TrucksPageState extends State<TrucksPage> {
  static const _repoChangeWindow = Duration(seconds: 1);

  final _search = TextEditingController();
  String _query = '';
  TruckFilter _filter = TruckFilter.all;

  List<TruckStats>? _stats;
  bool _statsFailed = false;
  int _statsSeq = 0;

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

  void _onRepositoryChanged() => _reloadOnChange.trigger();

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

  Future<Object?> _loadStats() async {
    final seq = ++_statsSeq;
    final repo = RepositoryScope.read(context);
    try {
      final stats = await repo.fetchTruckStats();
      if (!mounted || seq != _statsSeq) return null;
      setState(() {
        _stats = stats;
        _statsFailed = false;
      });
      return null;
    } catch (error) {
      if (!mounted || seq != _statsSeq) return null;
      if (_stats == null) setState(() => _statsFailed = true);
      return error;
    }
  }

  Future<void> _refresh() async {
    try {
      await RepositoryScope.read(context).refresh();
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

  String _countLabel(String truckId) {
    final stats = _stats;
    if (stats != null) {
      return '${TruckStats.forTruck(stats, truckId).loadCount} loads';
    }
    return _statsFailed ? '— loads' : '… loads';
  }

  void _clearFilters() {
    _search.clear();
    setState(() {
      _query = '';
      _filter = TruckFilter.all;
    });
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final all = repo.trucks;
    final stats = _stats;
    final trucks = TruckFilters.apply(
      trucks: all,
      stats: stats,
      query: _query,
      filter: _filter,
    );

    final statsTip = _statsFailed ? 'Stats unavailable' : 'Stats loading';

    return Scaffold(
      appBar: AppBar(title: const Text('Trucks & Drivers')),
      floatingActionButton: (!canWrite || all.isEmpty)
          ? null
          : FloatingActionButton.extended(
              heroTag: 'fab_add_truck',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const TruckFormPage()),
              ),
              icon: const Icon(Icons.add),
              label: const Text('Truck'),
            ),
      body: Column(
        children: [
          if (all.isNotEmpty)
            ListFilterBar<TruckFilter>(
              searchHint: 'Search number, driver, phone or owner',
              query: _query,
              searchController: _search,
              onSearchChanged: (v) => setState(() => _query = v),
              options: [
                const FilterOption(value: TruckFilter.all, label: 'All'),
                FilterOption(
                  value: TruckFilter.withLoads,
                  label: 'With loads',
                  enabled: stats != null,
                  disabledTooltip: statsTip,
                ),
                FilterOption(
                  value: TruckFilter.noLoads,
                  label: 'No loads',
                  enabled: stats != null,
                  disabledTooltip: statsTip,
                ),
              ],
              selected: _filter,
              allValue: TruckFilter.all,
              onSelected: (v) => setState(() => _filter = v),
              onClear: _clearFilters,
              shownCount: trucks.length,
              totalCount: all.length,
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
                                  onPressed: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => const TruckFormPage(),
                                    ),
                                  ),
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
                            _filter,
                          ),
                          onClear: _clearFilters,
                        ),
                      ],
                    )
                  : ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(
                        (Dimensions.width10 * 1.6),
                        (Dimensions.height10 * 0.4),
                        (Dimensions.width10 * 1.6),
                        (Dimensions.height10 * 9.6),
                      ),
                      itemCount: trucks.length,
                      separatorBuilder: (_, _) =>
                          SizedBox(height: Dimensions.height10),
                      itemBuilder: (context, i) => _TruckTile(
                        truck: trucks[i],
                        loadCountLabel: _countLabel(trucks[i].id),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TruckTile extends StatelessWidget {
  const _TruckTile({required this.truck, required this.loadCountLabel});

  final Truck truck;

  /// "12 loads", "… loads" while loading, or "— loads" if unavailable.
  final String loadCountLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => TruckDetailPage(truckId: truck.id)),
      ),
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
                color: AppColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(
                  (Dimensions.radius15 * 0.8),
                ),
              ),
              child: const Icon(Icons.local_shipping, color: AppColors.primary),
            ),
            SizedBox(width: (Dimensions.width10 * 1.2)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    truck.number,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                  SizedBox(height: (Dimensions.height10 * 0.2)),
                  Text(
                    truck.driverName.isNotEmpty
                        ? truck.driverName
                        : 'No driver assigned',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.78125),
                    ),
                  ),
                ],
              ),
            ),
            Text(
              loadCountLabel,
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
