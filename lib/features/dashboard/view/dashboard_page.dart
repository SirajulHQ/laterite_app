import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/utils/coalescer.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/startup_probe.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_controller.dart';
import '../../loading/controller/repository_provider.dart';
import '../../loading/model/load_entry.dart';
import '../../loading/view/load_form_page.dart';
import '../../sales/view/sales_history_page.dart';

/// Owner's at-a-glance view of the day (product plan §2).
///
/// Every figure on this page comes from the server, none from the
/// repository's in-memory lists: KPIs, product split, collections, outstanding
/// balance, the overdue-customer count and the 7-day sales trend from
/// server-side views/RPCs (v_daily_summary, v_product_daily_breakdown,
/// sales_trend, quarry_dashboard), and the six most recent loads from a
/// one-page loads read (newest first). All of them are fetched together by
/// [_DashboardPageState._loadData], so they share one latest-request-wins
/// guard and one failure path.
class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key, this.onSeeAll});

  final VoidCallback? onSeeAll;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  /// How long a burst of repository notifications is gathered into one reload.
  /// A single save can notify several times in a row; the dashboard needs to
  /// refetch once, not once per notification.
  static const _repoChangeWindow = Duration(seconds: 1);

  Map<String, dynamic>? _summary;
  List<Map<String, dynamic>> _productBreakdown = const [];
  List<MapEntry<DateTime, double>> _trend = const [];
  Map<String, dynamic>? _totals;

  /// Customers owing more than 0.5, from `quarry_dashboard().overdue_customers`.
  int _overdueCustomers = 0;

  /// The six newest loads, from the server.
  List<LoadEntry> _recent = const [];
  String? _error;
  bool _loading = false;

  /// Bumped by every [_loadData]; a reply whose number is no longer the latest
  /// is stale and is discarded.
  int _requestSeq = 0;

  /// How many recent loads the dashboard lists.
  static const _recentLoadCount = 6;

  /// The repository this page listens to. The page is a tab and stays alive
  /// under every other screen, so a load, payment or restore made elsewhere
  /// reaches it only as a repository notification.
  QuarryRepository? _repository;
  late final Coalescer _reloadOnChange = Coalescer(
    window: _repoChangeWindow,
    onFire: _reloadQuietly,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reading (not depending) on purpose: this runs again for every repository
    // notification because build() depends on the scope, and a notification is
    // handled by the listener below, through the coalescer. Only the first
    // call, or a different repository (a new session), loads straight away.
    final repo = RepositoryScope.read(context);
    if (!identical(repo, _repository)) {
      _repository?.removeListener(_onRepositoryChanged);
      _repository = repo..addListener(_onRepositoryChanged);
      _loadData();
    }
  }

  void _onRepositoryChanged() => _reloadOnChange.trigger();

  /// The reload that follows a repository change: nobody asked for it, so a
  /// failure keeps the figures on screen and says nothing.
  void _reloadQuietly() {
    if (!mounted) return;
    _loadData();
  }

  @override
  void dispose() {
    _reloadOnChange.dispose();
    _repository?.removeListener(_onRepositoryChanged);
    super.dispose();
  }

  /// Loads every dashboard figure. Returns the error if it failed (null on
  /// success, or if a newer request has taken over), so a pull-to-refresh can
  /// tell the user, while the quiet reloads that follow every repository
  /// change ignore it. Figures already on screen are kept when a reload fails.
  ///
  /// The latest request wins: a call while one is running is NOT dropped (that
  /// used to leave the dashboard on figures from before a change). It starts at
  /// once, and the older reply is thrown away when it arrives.
  Future<Object?> _loadData() async {
    final seq = ++_requestSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    final repo = RepositoryScope.read(context);
    final today = DateTime.now();
    try {
      final results = await Future.wait([
        repo.fetchDailySummary(today),
        repo.fetchProductBreakdown(today),
        repo.fetchSalesTrend(7),
        repo.fetchDashboardTotals(),
        // One page of the newest loads. The read returns up to limit + 1 rows
        // (for end-of-list detection elsewhere); only the first six are shown.
        repo.fetchLoadsPage(offset: 0, limit: _recentLoadCount),
      ]);
      final totals = results[3] as Map<String, dynamic>;
      // Throws if the server did not send it, which fails this whole reload
      // (figures already on screen stay) instead of showing "0 customers".
      final overdue = QuarryRepository.overdueCustomersOf(totals);
      if (!mounted || seq != _requestSeq) return null;
      setState(() {
        _summary = results[0] as Map<String, dynamic>;
        _productBreakdown = results[1] as List<Map<String, dynamic>>;
        _trend = (results[2] as List<Map<String, dynamic>>).map((row) {
          final day =
              DateTime.tryParse(row['day'] as String? ?? '') ?? DateTime.now();
          return MapEntry(day, (row['total'] as num?)?.toDouble() ?? 0);
        }).toList();
        _totals = totals;
        _overdueCustomers = overdue;
        _recent = (results[4] as List<LoadEntry>)
            .take(_recentLoadCount)
            .toList();
        _loading = false;
      });
      StartupProbe.mark('dashboard first data');
      return null;
    } catch (e) {
      if (!mounted || seq != _requestSeq) return null;
      setState(() {
        _loading = false;
        _error = friendlyErrorMessage(e);
      });
      return e;
    }
  }

  /// Pull-to-refresh: keeps the figures on screen on a failure and shows ONE
  /// toast.
  Future<void> _refresh() async {
    final error = await _loadData();
    if (error != null && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final today = DateTime.now();
    final colors = context.colors;
    final canWrite = Permissions.of(context).canWrite;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppInfo.businessName,
              style: TextStyle(
                fontSize: Dimensions.font16,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              Fmt.dayLabel(today),
              style: TextStyle(
                fontSize: (Dimensions.font16 * 0.75),
                color: colors.textSecondary,
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: canWrite
          ? FloatingActionButton.extended(
              heroTag: 'fab_new_load',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const LoadFormPage()),
              ),
              icon: const Icon(Icons.add),
              label: const Text('New Load'),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: _loading && _summary == null
            ? const Center(child: CircularProgressIndicator())
            : _error != null && _summary == null
            ? ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  SizedBox(height: Dimensions.height10 * 6),
                  EmptyState(
                    icon: Icons.error_outline,
                    title: 'Could not load',
                    message: _error,
                  ),
                ],
              )
            : _buildBody(context, repo, colors, canWrite, _recent),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    QuarryRepository repo,
    AppThemeColors colors,
    bool canWrite,
    List<LoadEntry> recent,
  ) {
    final summary = _summary!;
    final totals = _totals!;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        (Dimensions.width10 * 1.6),
        (Dimensions.height10 * 0.8),
        (Dimensions.width10 * 1.6),
        (Dimensions.height10 * 9.6),
      ),
      children: [
        Row(
          children: [
            Expanded(
              child: _kpi(
                context,
                "Today's Trucks",
                '${summary['total_loads'] ?? 0}',
                Icons.local_shipping,
                AppColors.primary,
              ),
            ),
            SizedBox(width: (Dimensions.width10 * 1.2)),
            Expanded(
              child: _kpi(
                context,
                "Today's Sales",
                Fmt.money((summary['total_sales'] as num?)?.toDouble() ?? 0),
                Icons.trending_up,
                AppColors.success,
              ),
            ),
          ],
        ),
        SizedBox(height: (Dimensions.height10 * 1.2)),
        _productSplit(context, repo),
        SizedBox(height: (Dimensions.height10 * 1.2)),
        _collections(context, summary),
        SizedBox(height: (Dimensions.height10 * 1.2)),
        _outstanding(context, totals),
        SizedBox(height: (Dimensions.height10 * 1.2)),
        _trendChart(context),
        SizedBox(height: (Dimensions.height10 * 1.6)),
        Row(
          children: [
            Expanded(
              child: Text(
                'Recent loads',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: (Dimensions.font16 * 0.9375),
                  color: colors.textPrimary,
                ),
              ),
            ),
            TextButton(
              onPressed:
                  widget.onSeeAll ??
                  () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const SalesHistoryPage()),
                  ),
              child: const Text('See all'),
            ),
          ],
        ),
        SizedBox(height: (Dimensions.height10 * 0.4)),
        if (recent.isEmpty)
          SectionCard(
            child: Text(
              canWrite
                  ? 'No loads recorded yet. Tap "New Load" to begin.'
                  : 'No loads recorded yet.',
              style: TextStyle(color: colors.textSecondary),
            ),
          )
        else
          ...recent.map(
            (l) => Padding(
              padding: EdgeInsets.only(bottom: Dimensions.height10),
              child: LoadListTile(load: l),
            ),
          ),
      ],
    );
  }

  Widget _kpi(
    BuildContext context,
    String label,
    String value,
    IconData icon,
    Color color,
  ) {
    final colors = context.colors;
    return SectionCard(
      padding: EdgeInsets.all((Dimensions.width10 * 1.4)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: (Dimensions.radius15 * 2.4),
            height: (Dimensions.radius15 * 2.4),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(
                (Dimensions.radius15 * 0.666667),
              ),
            ),
            child: Icon(icon, color: color, size: Dimensions.radius20),
          ),
          SizedBox(height: Dimensions.height10),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: Dimensions.font20,
              color: colors.textPrimary,
            ),
          ),
          Text(
            label,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: (Dimensions.font16 * 0.78125),
            ),
          ),
        ],
      ),
    );
  }

  Widget _productSplit(BuildContext context, QuarryRepository repo) {
    final colors = context.colors;
    final products = repo.products;
    final byId = {
      for (final row in _productBreakdown) row['product_id'] as String: row,
    };
    return SectionCard(
      title: "Today's product split",
      child: Column(
        children: products.map((p) {
          final b = byId[p.id];
          final loads = b != null ? (b['loads'] as num?)?.toInt() ?? 0 : 0;
          final amount = b != null ? (b['amount'] as num?)?.toDouble() ?? 0 : 0;
          return Padding(
            padding: EdgeInsets.symmetric(
              vertical: (Dimensions.height10 * 0.5),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: (Dimensions.font16 * 0.84375),
                    ),
                  ),
                ),
                Text(
                  '$loads loads',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: (Dimensions.font16 * 0.78125),
                  ),
                ),
                SizedBox(width: (Dimensions.width10 * 1.2)),
                Text(
                  Fmt.money(amount),
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _collections(BuildContext context, Map<String, dynamic> summary) {
    return SectionCard(
      title: "Today's collections",
      child: Row(
        children: [
          _collectionCell(
            context,
            'Cash',
            (summary['cash_collected'] as num?)?.toDouble() ?? 0,
            AppColors.ok,
          ),
          _collectionCell(
            context,
            'UPI',
            (summary['upi_collected'] as num?)?.toDouble() ?? 0,
            AppColors.info,
          ),
          _collectionCell(
            context,
            'Bank/Cheque',
            ((summary['bank_collected'] as num?)?.toDouble() ?? 0) +
                ((summary['cheque_collected'] as num?)?.toDouble() ?? 0),
            AppColors.primaryLight,
          ),
          _collectionCell(
            context,
            'Credit',
            (summary['credit_outstanding'] as num?)?.toDouble() ?? 0,
            AppColors.warn,
          ),
        ],
      ),
    );
  }

  Widget _collectionCell(
    BuildContext context,
    String label,
    double value,
    Color color,
  ) {
    final colors = context.colors;
    return Expanded(
      child: Column(
        children: [
          Text(
            Fmt.moneyCompact(value),
            style: TextStyle(fontWeight: FontWeight.w700, color: color),
          ),
          SizedBox(height: (Dimensions.height10 * 0.2)),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: (Dimensions.font16 * 0.71875),
            ),
          ),
        ],
      ),
    );
  }

  Widget _outstanding(BuildContext context, Map<String, dynamic> totals) {
    final total = (totals['total_outstanding'] as num?)?.toDouble() ?? 0;
    if (total <= 0.5) return const SizedBox.shrink();
    return Container(
      padding: EdgeInsets.all((Dimensions.width10 * 1.4)),
      decoration: BoxDecoration(
        color: AppColors.warn.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
        border: Border.all(color: AppColors.warn.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded, color: AppColors.warn),
          SizedBox(width: (Dimensions.width10 * 1.2)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Outstanding balance',
                  style: TextStyle(
                    color: context.colors.textSecondary,
                    fontSize: (Dimensions.font16 * 0.78125),
                  ),
                ),
                Text(
                  '${Fmt.money(total)} across $_overdueCustomers customers',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.warn,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _trendChart(BuildContext context) {
    final colors = context.colors;
    final maxVal = _trend.fold<double>(1, (m, e) => e.value > m ? e.value : m);
    return SectionCard(
      title: 'Sales · last 7 days',
      child: SizedBox(
        height: (Dimensions.height10 * 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: _trend.map((e) {
            final frac = (e.value / maxVal).clamp(0.0, 1.0);
            return Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    e.value > 0 ? Fmt.moneyCompact(e.value) : '',
                    style: TextStyle(
                      fontSize: (Dimensions.font16 * 0.53125),
                      color: colors.textTertiary,
                    ),
                  ),
                  SizedBox(height: (Dimensions.height10 * 0.2)),
                  Expanded(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: FractionallySizedBox(
                        heightFactor: e.value > 0 && frac < 0.05 ? 0.05 : frac,
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(
                              alpha: e.value > 0 ? 0.85 : 0.15,
                            ),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: (Dimensions.height10 * 0.4)),
                  Text(
                    Fmt.shortDay(e.key),
                    style: TextStyle(
                      fontSize: (Dimensions.font16 * 0.5625),
                      color: colors.textTertiary,
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}
