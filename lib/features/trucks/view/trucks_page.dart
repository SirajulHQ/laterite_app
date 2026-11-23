import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/coalescer.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../model/truck.dart';
import '../model/truck_stats.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_controller.dart';
import '../../loading/controller/repository_provider.dart';
import 'truck_detail_page.dart';
import 'truck_form_page.dart';

/// Reusable truck & driver records.
class TrucksPage extends StatefulWidget {
  const TrucksPage({super.key});

  @override
  State<TrucksPage> createState() => _TrucksPageState();
}

class _TrucksPageState extends State<TrucksPage> {
  /// How long a burst of repository notifications is gathered into one reload
  /// of the load counts.
  static const _repoChangeWindow = Duration(seconds: 1);

  String _query = '';

  /// Load counts from `v_truck_stats`, one row per truck that has loads. Null
  /// until the first read lands. A truck missing from the list has no loads
  /// (see [TruckStats.forTruck]).
  List<TruckStats>? _stats;

  /// True when the counts could not be read and there is nothing earlier to
  /// show: the tiles then show a dash. Never replaced by a guessed 0.
  bool _statsFailed = false;

  /// Bumped by every [_loadStats]; a reply whose number is no longer the
  /// latest is stale and is discarded.
  int _statsSeq = 0;

  /// This screen is a tab and stays alive under every other one, so a load
  /// saved elsewhere reaches it only as a repository notification.
  QuarryRepository? _repository;
  late final Coalescer _reloadOnChange = Coalescer(
    window: _repoChangeWindow,
    onFire: _reloadQuietly,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reading, not depending: build() depends on the scope, which makes this
    // run again for every notification, and those are handled by the listener
    // (through the coalescer). Only the first call, or a different repository
    // (a new session), reads straight away.
    final repo = RepositoryScope.read(context);
    if (!identical(repo, _repository)) {
      _repository?.removeListener(_onRepositoryChanged);
      _repository = repo..addListener(_onRepositoryChanged);
      _loadStats();
    }
  }

  void _onRepositoryChanged() => _reloadOnChange.trigger();

  /// The reload that follows a repository change: nobody asked for it, so a
  /// failure keeps what is on screen and says nothing.
  void _reloadQuietly() {
    if (!mounted) return;
    _loadStats();
  }

  @override
  void dispose() {
    _reloadOnChange.dispose();
    _repository?.removeListener(_onRepositoryChanged);
    super.dispose();
  }

  /// Reads the per-truck counts. Returns the error if it failed (null on
  /// success, or if a newer read has taken over). Counts already on screen are
  /// kept when a later read fails; with nothing earlier to show the tiles show
  /// a dash.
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

  /// Pull-to-refresh: reloads the repository's masters and the counts, keeps
  /// what is on screen on a failure, and shows ONE toast (the first thing that
  /// fails ends the refresh).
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

  /// What a tile says about one truck's loads: a placeholder until the counts
  /// arrive, a dash if they could not be read, the number otherwise.
  String _countLabel(String truckId) {
    final stats = _stats;
    if (stats != null) {
      return '${TruckStats.forTruck(stats, truckId).loadCount} loads';
    }
    return _statsFailed ? '— loads' : '… loads';
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final q = _query.trim().toLowerCase();
    final trucks = repo.trucks.where((t) {
      if (q.isEmpty) return true;
      return t.number.toLowerCase().contains(q) ||
          t.driverName.toLowerCase().contains(q);
    }).toList()..sort((a, b) => a.number.compareTo(b.number));

    return Scaffold(
      appBar: AppBar(title: const Text('Trucks & Drivers')),
      // Hide the bottom-right FAB only when there are no trucks at all, so the
      // centered EmptyState button is the single call to action. Gated on the
      // unfiltered list so a no-match search still shows the FAB.
      floatingActionButton: (!canWrite || repo.trucks.isEmpty)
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
          Padding(
            padding: EdgeInsets.fromLTRB(
              (Dimensions.width10 * 1.6),
              (Dimensions.height10 * 0.8),
              (Dimensions.width10 * 1.6),
              (Dimensions.height10 * 0.8),
            ),
            child: TextField(
              decoration: const InputDecoration(
                hintText: 'Search truck number or driver',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: trucks.isEmpty
                ? RefreshIndicator(
                    onRefresh: _refresh,
                    child: ListView(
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
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _refresh,
                    child: ListView.separated(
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
