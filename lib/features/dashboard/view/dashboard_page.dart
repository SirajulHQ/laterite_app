import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/coalescer.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/quarry_time.dart';
import '../../../core/utils/startup_probe.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/controller/auth_scope.dart';
import '../../auth/model/auth_session.dart';
import '../../auth/model/permissions.dart';
import '../../customers/view/customer_detail_page.dart';
import '../../expenses/view/expense_form_page.dart';
import '../../loading/controller/quarry_repository.dart';
import '../../loading/controller/repository_scope.dart';
import '../../loading/model/load_entry.dart';
import '../../payments/view/payment_form_page.dart';
import '../../sales/view/load_form_page.dart';
import '../../sales/view/sales_history_page.dart';
import '../../sales/widgets/load_list_tile.dart';
import '../widgets/assigned_quarry_sheet.dart';

/// Owner's daily dashboard overview.
class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key, this.onSeeAll, this.onViewCustomers});

  final VoidCallback? onSeeAll;
  final VoidCallback? onViewCustomers;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  static const _repoChangeWindow = Duration(seconds: 1);
  static const _recentLoadCount = 6;

  Map<String, dynamic>? _summary;
  Map<String, dynamic>? _totals;
  int _overdueCustomers = 0;
  List<Map<String, dynamic>> _productBreakdown = const [];
  List<MapEntry<DateTime, double>> _trend = const [];
  List<Map<String, dynamic>> _topCustomers = const [];
  List<LoadEntry> _recent = const [];
  double? _todayChangePercent;
  double? _weekChangePercent;
  String? _error;
  bool _loading = false;
  int _requestSeq = 0;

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
      _loadData();
    }
  }

  void _onRepositoryChanged() => _reloadOnChange.trigger();

  void _reloadQuietly() {
    if (mounted) _loadData();
  }

  @override
  void dispose() {
    _reloadOnChange.dispose();
    _repository?.removeListener(_onRepositoryChanged);
    super.dispose();
  }

  Future<Object?> _loadData() async {
    final seq = ++_requestSeq;
    setState(() {
      _loading = true;
      _error = null;
    });

    final repo = RepositoryScope.read(context);
    // The quarry's (IST) today, even when the phone is in another timezone.
    final today = QuarryTime.today();
    try {
      final results = await Future.wait([
        repo.fetchDailySummary(today),
        repo.fetchProductBreakdown(today),
        // Fourteen bounded points provide this week and the previous week.
        repo.fetchSalesTrend(14),
        repo.fetchDashboardTotals(),
        repo.fetchLoadsPage(offset: 0, limit: _recentLoadCount),
        repo.fetchCustomerBalances(),
      ]);

      final allTrend = (results[2] as List<Map<String, dynamic>>).map((row) {
        final day =
            DateTime.tryParse(row['day'] as String? ?? '') ?? DateTime.now();
        return MapEntry(day, (row['total'] as num?)?.toDouble() ?? 0);
      }).toList();
      final currentTrend = allTrend.length <= 7
          ? allTrend
          : allTrend.sublist(allTrend.length - 7);
      final previousTrend = allTrend.length < 14
          ? const <MapEntry<DateTime, double>>[]
          : allTrend.sublist(allTrend.length - 14, allTrend.length - 7);
      final currentWeek = currentTrend.fold<double>(
        0,
        (sum, e) => sum + e.value,
      );
      final previousWeek = previousTrend.fold<double>(
        0,
        (sum, e) => sum + e.value,
      );
      final yesterday = currentTrend.length > 1
          ? currentTrend[currentTrend.length - 2].value
          : 0.0;
      final todaySales = currentTrend.isEmpty ? 0.0 : currentTrend.last.value;

      final totals = results[3] as Map<String, dynamic>;
      final overdueCustomers = QuarryRepository.overdueCustomersOf(totals);
      final balances =
          List<Map<String, dynamic>>.from(
            results[5] as List<Map<String, dynamic>>,
          )..sort((a, b) {
            final av = (a['total_billed'] as num?)?.toDouble() ?? 0;
            final bv = (b['total_billed'] as num?)?.toDouble() ?? 0;
            return bv.compareTo(av);
          });

      if (!mounted || seq != _requestSeq) return null;
      setState(() {
        _summary = results[0] as Map<String, dynamic>;
        _totals = totals;
        _overdueCustomers = overdueCustomers;
        _productBreakdown = results[1] as List<Map<String, dynamic>>;
        _trend = currentTrend;
        _recent = (results[4] as List<LoadEntry>)
            .take(_recentLoadCount)
            .toList();
        _topCustomers = balances
            .where(
              (row) => ((row['total_billed'] as num?)?.toDouble() ?? 0) > 0,
            )
            .take(3)
            .toList();
        _todayChangePercent = _changePercent(todaySales, yesterday);
        _weekChangePercent = _changePercent(currentWeek, previousWeek);
        _loading = false;
      });
      StartupProbe.mark('dashboard first data');
      return null;
    } catch (error) {
      if (!mounted || seq != _requestSeq) return null;
      setState(() {
        _loading = false;
        _error = friendlyErrorMessage(error);
      });
      return error;
    }
  }

  static double? _changePercent(double current, double previous) {
    if (previous <= 0) return null;
    return ((current - previous) / previous) * 100;
  }

  Future<void> _refresh() async {
    final error = await _loadData();
    if (error != null && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final repo = RepositoryScope.of(context);
    final colors = context.colors;
    final canWrite = Permissions.of(context).canWrite;
    final session = AuthScope.of(context).session;

    return Scaffold(
      backgroundColor: colors.background,
      appBar: _dashboardAppBar(context, session),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: _loading && _summary == null
            ? const Center(child: CircularProgressIndicator())
            : _error != null && _summary == null
            ? ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  SizedBox(height: dimensions.height(60)),
                  EmptyState(
                    icon: Icons.error_outline,
                    title: 'Could not load',
                    message: _error,
                  ),
                ],
              )
            : _buildBody(context, repo, colors, canWrite, session),
      ),
    );
  }

  PreferredSizeWidget _dashboardAppBar(
    BuildContext context,
    AuthSession? session,
  ) {
    final dimensions = context.dimensions;
    // Greeting and date follow the quarry's clock (IST), not the phone's.
    final now = QuarryTime.calendar(DateTime.now());
    final name = session?.name.trim().split(RegExp(r'\s+')).firstOrNull;
    final greeting = switch (now.hour) {
      < 12 => 'Good morning',
      < 17 => 'Good afternoon',
      _ => 'Good evening',
    };
    final role = session?.role.label ?? '';

    return SlateAppBar(
      title: '',
      toolbarHeight: dimensions.height(66, minScale: 0.9),
      leadingWidth: dimensions.width(44),
      leading: Align(
        alignment: Alignment.centerRight,
        child: Container(
          width: dimensions.scale(32),
          height: dimensions.scale(32),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.accent,
            borderRadius: BorderRadius.circular(dimensions.scale(8)),
          ),
          child: Image.asset(
            'assets/icons/container_icon.png',
            width: dimensions.width(21),
            height: dimensions.height(11),
            fit: BoxFit.contain,
          ),
        ),
      ),
      titleSpacing: dimensions.width(4),
      titleWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$greeting${name == null || name.isEmpty ? '' : ', $name'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white,
              fontSize: dimensions.font(14),
              fontWeight: FontWeight.w700,
            ),
          ),
          SizedBox(height: dimensions.height(1)),
          Text(
            '${Fmt.date(now)}${role.isEmpty ? '' : ' · $role'}',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: dimensions.font(11),
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: 'Notifications',
          onPressed: () => ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('No new notifications'))),
          icon: Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(
                Icons.notifications_none_rounded,
                size: dimensions.scale(23),
              ),
              Positioned(
                top: 0,
                right: 1,
                child: Container(
                  width: dimensions.scale(6),
                  height: dimensions.scale(6),
                  decoration: const BoxDecoration(
                    color: AppColors.accent,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(width: dimensions.width(4)),
      ],
    );
  }

  Widget _buildBody(
    BuildContext context,
    QuarryRepository repo,
    AppThemeColors colors,
    bool canWrite,
    AuthSession? session,
  ) {
    final dimensions = context.dimensions;
    final summary = _summary!;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      cacheExtent: dimensions.height(2000, minScale: 1, maxScale: 1.2),
      padding: dimensions.insets(left: 12, top: 10, right: 12, bottom: 30),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _quarryCard(session),
            SizedBox(height: dimensions.height(15)),
            _kpiStrip(context, repo, summary),
            if (canWrite) ...[
              SizedBox(height: dimensions.height(20)),
              _quickActions(context, repo),
            ],
            SizedBox(height: dimensions.height(20)),
            _trendCard(context),
            SizedBox(height: dimensions.height(20)),
            _topCustomersCard(context, repo),
            SizedBox(height: dimensions.height(20)),
            _recentLoads(context, repo, colors, canWrite),
          ],
        ),
      ],
    );
  }

  Widget _quarryCard(AuthSession? session) {
    final dimensions = context.dimensions;
    final quarryName = session?.quarryName?.trim();
    final radius = BorderRadius.circular(dimensions.scale(8));
    return Material(
      key: const ValueKey('dashboard-quarry-card'),
      color: context.colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: context.colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: session == null
            ? null
            : () => showAssignedQuarrySheet(context, session: session),
        child: Container(
          height: dimensions.touchHeight(48),
          padding: EdgeInsets.symmetric(horizontal: dimensions.width(12)),
          child: Row(
            children: [
              Icon(
                Icons.location_on_outlined,
                size: dimensions.scale(19),
                color: context.colors.textSecondary,
              ),
              SizedBox(width: dimensions.width(8)),
              Expanded(
                child: Text(
                  quarryName == null || quarryName.isEmpty
                      ? AppInfo.businessName
                      : quarryName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.colors.textPrimary,
                    fontSize: dimensions.font(13),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                color: context.colors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kpiStrip(
    BuildContext context,
    QuarryRepository repo,
    Map<String, dynamic> summary,
  ) {
    final dimensions = context.dimensions;
    final totalQuantity = _productBreakdown.fold<double>(
      0,
      (sum, row) => sum + ((row['quantity'] as num?)?.toDouble() ?? 0),
    );
    final totalSales = (summary['total_sales'] as num?)?.toDouble() ?? 0;
    final collected = (summary['total_collected'] as num?)?.toDouble() ?? 0;
    final totalOutstanding =
        (_totals?['total_outstanding'] as num?)?.toDouble() ??
        (summary['credit_outstanding'] as num?)?.toDouble() ??
        0;

    return SizedBox(
      height: dimensions.height(96),
      child: ListView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        children: [
          _KpiCard(
            width: dimensions.width(156),
            label: "Today's Sales",
            value: Fmt.money(totalSales),
            icon: Icons.trending_up_rounded,
            iconColor: AppColors.success,
            detail: _todayChangePercent == null
                ? 'Today'
                : '${_signedPercent(_todayChangePercent!)} vs yesterday',
            detailColor: _changeColor(_todayChangePercent),
          ),
          SizedBox(width: dimensions.width(8)),
          _KpiCard(
            width: dimensions.width(156),
            label: 'Loads Today',
            value: '${summary['total_loads'] ?? 0} loads',
            icon: Icons.local_shipping_outlined,
            detail: _quantityLabel(repo, totalQuantity),
          ),
          SizedBox(width: dimensions.width(8)),
          _KpiCard(
            width: dimensions.width(156),
            label: 'Collected',
            value: Fmt.money(collected),
            icon: Icons.payments_outlined,
            iconColor: AppColors.success,
            detail: totalOutstanding > 0
                ? '${Fmt.money(totalOutstanding)} across '
                      '$_overdueCustomers customers'
                : 'No amount due',
            detailColor: totalOutstanding > 0
                ? AppColors.error
                : AppColors.success,
          ),
        ],
      ),
    );
  }

  String _quantityLabel(QuarryRepository repo, double quantity) {
    final rowIds = _productBreakdown
        .map((row) => row['product_id'])
        .whereType<String>();
    final units = rowIds
        .map(repo.productById)
        .where((product) => product != null)
        .map((product) => product!.unit)
        .toSet();
    if (units.length == 1) {
      final unit = units.single;
      final label = unit == MeasurementUnit.tonnes ? 'tons' : unit.shortLabel;
      return '${Fmt.qty(quantity)} $label';
    }
    return '${Fmt.qty(quantity)} total quantity';
  }

  Widget _quickActions(BuildContext context, QuarryRepository repo) {
    final dimensions = context.dimensions;
    return Row(
      children: [
        Expanded(
          child: _DashboardAction(
            label: 'New Load',
            icon: Icons.add_circle_outline_rounded,
            emphasized: true,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const LoadFormPage()),
            ),
          ),
        ),
        SizedBox(width: dimensions.width(7)),
        Expanded(
          child: _DashboardAction(
            label: 'Add Payment',
            icon: Icons.payments_outlined,
            iconColor: AppColors.success,
            onTap: () => _addPayment(context, repo),
          ),
        ),
        SizedBox(width: dimensions.width(7)),
        Expanded(
          child: _DashboardAction(
            label: 'Add Expense',
            icon: Icons.receipt_long_outlined,
            iconColor: AppColors.error,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const ExpenseFormPage()),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _addPayment(BuildContext context, QuarryRepository repo) async {
    final customers = repo.customers.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    if (customers.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Add a customer first')));
      return;
    }

    final customerId = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        final dimensions = sheetContext.dimensions;
        final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.9;
        final sheetHeight = dimensions
            .height(548, minScale: 0.75, maxScale: 1.15)
            .clamp(320.0, maxHeight)
            .toDouble();
        return SafeArea(
          child: SizedBox(
            height: sheetHeight,
            child: Column(
              children: [
                SizedBox(height: dimensions.height(10)),
                Container(
                  width: dimensions.width(36),
                  height: dimensions.height(4),
                  decoration: BoxDecoration(
                    color: sheetContext.colors.border,
                    borderRadius: BorderRadius.circular(AppRadii.full),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.all(dimensions.width(16)),
                  child: Text(
                    'Payment from which customer?',
                    style: TextStyle(
                      fontSize: dimensions.font(16),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: customers.length,
                    itemBuilder: (_, index) {
                      final customer = customers[index];
                      return ListTile(
                        leading: InitialsAvatar(
                          name: customer.name,
                          size: dimensions.scale(38),
                        ),
                        title: Text(customer.name),
                        subtitle: customer.company.isEmpty
                            ? null
                            : Text(customer.company),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.pop(sheetContext, customer.id),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (customerId != null && context.mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PaymentFormPage(customerId: customerId),
        ),
      );
    }
  }

  Widget _trendCard(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final total = _trend.fold<double>(0, (sum, item) => sum + item.value);
    return _DashboardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '7-Day Sales',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: dimensions.font(13),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: dimensions.height(2)),
                    Text(
                      Fmt.money(total),
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: dimensions.font(18),
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              if (_weekChangePercent != null)
                _ChangeBadge(percent: _weekChangePercent!),
            ],
          ),
          SizedBox(height: dimensions.height(12)),
          _SalesChart(entries: _trend),
        ],
      ),
    );
  }

  Widget _topCustomersCard(BuildContext context, QuarryRepository repo) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return _DashboardCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          _SectionHeader(
            title: 'Top Customers',
            actionLabel: 'All',
            onPressed: widget.onViewCustomers,
          ),
          if (_topCustomers.isEmpty)
            Padding(
              padding: dimensions.insets(left: 14, right: 14, bottom: 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'No customer sales yet.',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: dimensions.font(13),
                  ),
                ),
              ),
            )
          else
            ..._topCustomers.indexed.map((entry) {
              final index = entry.$1;
              final row = entry.$2;
              final customerId = row['customer_id'] as String?;
              final customer = customerId == null
                  ? null
                  : repo.customerById(customerId);
              final name =
                  customer?.name ?? row['name'] as String? ?? 'Customer';
              final billed = (row['total_billed'] as num?)?.toDouble() ?? 0;
              final collected =
                  (row['total_collected'] as num?)?.toDouble() ?? 0;
              final outstanding = (row['outstanding'] as num?)?.toDouble() ?? 0;
              return InkWell(
                onTap: customerId == null
                    ? null
                    : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              CustomerDetailPage(customerId: customerId),
                        ),
                      ),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: dimensions.width(14),
                  ),
                  child: Column(
                    children: [
                      if (index > 0) Divider(height: 1, color: colors.border),
                      Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: dimensions.height(10),
                        ),
                        child: Row(
                          children: [
                            InitialsAvatar(
                              name: name,
                              size: dimensions.scale(34),
                            ),
                            SizedBox(width: dimensions.width(10)),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: colors.textPrimary,
                                      fontSize: dimensions.font(12),
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  SizedBox(height: dimensions.height(2)),
                                  Text(
                                    '${Fmt.money(collected)} collected · '
                                    '${Fmt.money(outstanding)} due',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: colors.textSecondary,
                                      fontSize: dimensions.font(10.5),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(width: dimensions.width(8)),
                            Text(
                              Fmt.money(billed),
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontSize: dimensions.font(12),
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _recentLoads(
    BuildContext context,
    QuarryRepository repo,
    AppThemeColors colors,
    bool canWrite,
  ) {
    final dimensions = context.dimensions;
    return Column(
      children: [
        _SectionHeader(
          title: 'Recent Loads',
          actionLabel: 'View all',
          outsideCard: true,
          onPressed:
              widget.onSeeAll ??
              () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SalesHistoryPage()),
              ),
        ),
        if (_recent.isEmpty)
          _DashboardCard(
            child: Text(
              canWrite
                  ? 'No loads recorded yet. Tap “New Load” to begin.'
                  : 'No loads recorded yet.',
              style: TextStyle(color: colors.textSecondary),
            ),
          )
        else
          ..._recent.map(
            (load) => Padding(
              padding: EdgeInsets.only(bottom: dimensions.height(8)),
              child: LoadListTile(load: load, dashboardStyle: true),
            ),
          ),
      ],
    );
  }

  static String _signedPercent(double value) =>
      '${value >= 0 ? '+' : ''}${value.toStringAsFixed(1)}%';

  static Color _changeColor(double? value) =>
      value == null || value >= 0 ? AppColors.success : AppColors.error;
}

class _DashboardCard extends StatelessWidget {
  const _DashboardCard({required this.child, this.padding});

  final Widget child;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Container(
      width: double.infinity,
      padding: padding ?? EdgeInsets.all(dimensions.width(14)),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(dimensions.scale(8)),
        border: Border.all(color: colors.border),
      ),
      child: child,
    );
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({
    required this.width,
    required this.label,
    required this.value,
    required this.icon,
    required this.detail,
    this.iconColor,
    this.detailColor,
  });

  final double width;
  final String label;
  final String value;
  final IconData icon;
  final String detail;
  final Color? iconColor;
  final Color? detailColor;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Container(
      width: width,
      padding: EdgeInsets.all(dimensions.scale(12)),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(dimensions.scale(8)),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: dimensions.font(11),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(
                icon,
                color: iconColor ?? colors.textSecondary,
                size: dimensions.scale(15),
              ),
            ],
          ),
          SizedBox(height: dimensions.height(5)),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: dimensions.font(16),
              fontWeight: FontWeight.w800,
            ),
          ),
          SizedBox(height: dimensions.height(2)),
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: detailColor ?? colors.textSecondary,
              fontSize: dimensions.font(10),
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _DashboardAction extends StatelessWidget {
  const _DashboardAction({
    required this.label,
    required this.icon,
    required this.onTap,
    this.emphasized = false,
    this.iconColor,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool emphasized;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Material(
      color: emphasized ? AppColors.accent : colors.card,
      borderRadius: BorderRadius.circular(dimensions.scale(8)),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(dimensions.scale(8)),
        child: Container(
          height: dimensions.touchHeight(48),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(dimensions.scale(8)),
            border: emphasized ? null : Border.all(color: colors.textTertiary),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: dimensions.scale(17),
                color: emphasized
                    ? AppColors.onAccent
                    : iconColor ?? colors.textPrimary,
              ),
              SizedBox(height: dimensions.height(3)),
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  color: emphasized ? AppColors.onAccent : colors.textPrimary,
                  fontSize: dimensions.font(10.5),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChangeBadge extends StatelessWidget {
  const _ChangeBadge({required this.percent});

  final double percent;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final positive = percent >= 0;
    final foreground = positive ? AppColors.success : AppColors.error;
    final background = positive
        ? AppColors.successContainer
        : AppColors.errorContainer;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: dimensions.width(9),
        vertical: dimensions.height(4),
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadii.full),
      ),
      child: Text(
        '${positive ? '+' : ''}${percent.toStringAsFixed(1)}%',
        style: TextStyle(
          color: foreground,
          fontSize: dimensions.font(10),
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _SalesChart extends StatelessWidget {
  const _SalesChart({required this.entries});

  final List<MapEntry<DateTime, double>> entries;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final values = entries.map((e) => e.value).toList();
    return Column(
      children: [
        SizedBox(
          height: dimensions.height(78),
          width: double.infinity,
          child: CustomPaint(
            painter: _SalesChartPainter(
              values: values,
              lineColor: AppColors.primary,
              gridColor: colors.border,
              horizontalInset: dimensions.width(10),
              verticalInset: dimensions.height(8),
              dashStep: dimensions.width(7),
              dashLength: dimensions.width(3),
              lineWidth: dimensions.scale(2),
              pointRadius: dimensions.scale(2.5),
              finalRadius: dimensions.scale(4),
              ringWidth: dimensions.scale(1.5),
            ),
          ),
        ),
        SizedBox(height: dimensions.height(5)),
        Row(
          children: entries.indexed.map((entry) {
            final index = entry.$1;
            final day = entry.$2.key;
            return Expanded(
              child: Text(
                index == entries.length - 1 ? 'Today' : _weekday(day.weekday),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: index == entries.length - 1
                      ? colors.textPrimary
                      : colors.textTertiary,
                  fontSize: dimensions.font(9),
                  fontWeight: index == entries.length - 1
                      ? FontWeight.w700
                      : FontWeight.w500,
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  static String _weekday(int weekday) =>
      const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][weekday - 1];
}

class _SalesChartPainter extends CustomPainter {
  const _SalesChartPainter({
    required this.values,
    required this.lineColor,
    required this.gridColor,
    required this.horizontalInset,
    required this.verticalInset,
    required this.dashStep,
    required this.dashLength,
    required this.lineWidth,
    required this.pointRadius,
    required this.finalRadius,
    required this.ringWidth,
  });

  final List<double> values;
  final Color lineColor;
  final Color gridColor;
  final double horizontalInset;
  final double verticalInset;
  final double dashStep;
  final double dashLength;
  final double lineWidth;
  final double pointRadius;
  final double finalRadius;
  final double ringWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.7)
      ..strokeWidth = 1;
    for (var row = 0; row < 3; row++) {
      final y = row * size.height / 2;
      for (double x = 0; x < size.width; x += dashStep) {
        canvas.drawLine(
          Offset(x, y),
          Offset((x + dashLength).clamp(0, size.width), y),
          gridPaint,
        );
      }
    }
    if (values.isEmpty) return;

    final maxValue = values.fold<double>(1, (max, v) => v > max ? v : max);
    final usableWidth = (size.width - horizontalInset * 2).clamp(
      0.0,
      size.width,
    );
    final step = values.length == 1 ? 0.0 : usableWidth / (values.length - 1);
    final points = <Offset>[
      for (var i = 0; i < values.length; i++)
        Offset(
          horizontalInset + i * step,
          size.height - (values[i] / maxValue) * (size.height - verticalInset),
        ),
    ];

    final fillPath = Path()..moveTo(points.first.dx, size.height);
    for (final point in points) {
      fillPath.lineTo(point.dx, point.dy);
    }
    fillPath
      ..lineTo(points.last.dx, size.height)
      ..close();
    canvas.drawPath(
      fillPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AppColors.accent.withValues(alpha: 0.20),
            AppColors.accent.withValues(alpha: 0.02),
          ],
        ).createShader(Offset.zero & size),
    );

    final linePath = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      linePath.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(
      linePath,
      Paint()
        ..color = lineColor
        ..strokeWidth = lineWidth
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    final pointPaint = Paint()..color = lineColor;
    for (final point in points.take(points.length - 1)) {
      canvas.drawCircle(point, pointRadius, pointPaint);
    }
    canvas.drawCircle(
      points.last,
      finalRadius,
      Paint()
        ..color = AppColors.accent
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      points.last,
      finalRadius,
      Paint()
        ..color = lineColor
        ..strokeWidth = ringWidth
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _SalesChartPainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.lineColor != lineColor ||
      oldDelegate.gridColor != gridColor;
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.actionLabel,
    required this.onPressed,
    this.outsideCard = false,
  });

  final String title;
  final String actionLabel;
  final VoidCallback? onPressed;
  final bool outsideCard;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Padding(
      padding: dimensions.insets(
        left: outsideCard ? 0 : 14,
        top: outsideCard ? 0 : 8,
        right: outsideCard ? 0 : 4,
        bottom: outsideCard ? 4 : 2,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: dimensions.font(outsideCard ? 14 : 13),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (onPressed != null)
            TextButton(
              onPressed: onPressed,
              style: TextButton.styleFrom(
                minimumSize: Size(0, dimensions.touchHeight(36)),
                padding: EdgeInsets.symmetric(horizontal: dimensions.width(8)),
                visualDensity: VisualDensity.compact,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    actionLabel,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: dimensions.font(11),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  SizedBox(width: dimensions.width(2)),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: colors.textPrimary,
                    size: dimensions.scale(16),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
