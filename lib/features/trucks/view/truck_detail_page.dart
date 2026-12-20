import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/coalescer.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/paged_list_controller.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../../expenses/model/expense.dart';
import '../../expenses/view/expense_detail_page.dart';
import '../../loading/controller/quarry_repository.dart';
import '../../loading/controller/repository_scope.dart';
import '../../loading/model/load_entry.dart';
import '../../reports/model/report_range.dart';
import '../../sales/view/load_detail_page.dart';
import '../model/truck.dart';
import '../model/truck_labels.dart';
import '../model/truck_period_stats.dart';
import '../widgets/truck_widgets.dart';
import 'truck_form_page.dart';

/// One truck, styled to the Quarry Manager reference: its profile, this
/// month's earnings and expenses, its trips and its vehicle expenses.
///
/// * The two stat cards come from one `truck_stats_range` read for the current
///   IST month, the same read the Trucks list uses.
/// * Recent Trips is the truck's whole load history, newest first, a few rows
///   at a time ("Show more trips").
/// * Vehicle Expenses lists this month's expenses linked to the truck.
class TruckDetailPage extends StatefulWidget {
  const TruckDetailPage({super.key, required this.truckId, this.clock});

  final String truckId;

  /// Source of "now" for the month. Defaults to [DateTime.now].
  final DateTime Function()? clock;

  @override
  State<TruckDetailPage> createState() => _TruckDetailPageState();
}

class _TruckDetailPageState extends State<TruckDetailPage> {
  static const _repoChangeWindow = Duration(seconds: 1);

  /// Rows the two embedded lists load at a time.
  static const cardPageSize = 5;

  late PagedListController<LoadEntry> _trips;
  late PagedListController<Expense> _expenses;
  bool _initialised = false;

  TruckPeriodStats? _stats;
  bool _statsFailed = false;
  int _statsSeq = 0;

  /// True while a pull-to-refresh reloads the repository, so its notification
  /// does not schedule a second round of reads.
  bool _refreshing = false;

  QuarryRepository? _repository;
  late final Coalescer _backgroundRefresh = Coalescer(
    window: _repoChangeWindow,
    onFire: _runBackgroundRefresh,
  );

  ReportRange get _month => ReportRange.preset(
    ReportPreset.thisMonth,
    now: (widget.clock ?? DateTime.now)(),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialised) return;
    _initialised = true;
    final repo = RepositoryScope.read(context);
    _trips = PagedListController<LoadEntry>(
      idOf: (l) => l.id,
      pageSize: cardPageSize,
      fetch: ({required int offset, required int limit}) => repo.fetchLoadsPage(
        offset: offset,
        limit: limit,
        truckId: widget.truckId,
      ),
    );
    _expenses = PagedListController<Expense>(
      idOf: (e) => e.id,
      pageSize: cardPageSize,
      fetch: ({required int offset, required int limit}) {
        final month = _month;
        return repo.fetchExpensesPage(
          offset: offset,
          limit: limit,
          truckId: widget.truckId,
          dateFrom: DateTime(month.from.year, month.from.month, month.from.day),
          dateTo: DateTime(month.to.year, month.to.month, month.to.day),
        );
      },
    );
    _trips.loadFirst();
    _expenses.loadFirst();
    _loadStats();
    _repository = repo..addListener(_onRepositoryChanged);
  }

  @override
  void dispose() {
    _backgroundRefresh.dispose();
    _repository?.removeListener(_onRepositoryChanged);
    _trips.dispose();
    _expenses.dispose();
    super.dispose();
  }

  Future<Object?> _loadStats() async {
    final seq = ++_statsSeq;
    final repo = RepositoryScope.read(context);
    try {
      final all = await repo.fetchTruckStatsRange(_month);
      if (!mounted || seq != _statsSeq) return null;
      setState(() {
        _stats = TruckPeriodStats.forTruck(all, widget.truckId);
        _statsFailed = false;
      });
      return null;
    } catch (error) {
      if (!mounted || seq != _statsSeq) return null;
      // Keep the figures already on screen; only a screen with none says so.
      if (_stats == null) setState(() => _statsFailed = true);
      return error;
    }
  }

  void _onRepositoryChanged() {
    if (!_refreshing) _backgroundRefresh.trigger();
  }

  void _runBackgroundRefresh() {
    if (!mounted) return;
    _loadStats();
    for (final c in <PagedListController<Object?>>[_trips, _expenses]) {
      // A first page still loading will show the current data anyway.
      if (c.isLoadingFirst) continue;
      if (c.isLoading) {
        _backgroundRefresh.trigger();
        continue;
      }
      unawaited(c.refresh(keepLoaded: true).catchError((Object _) {}));
    }
  }

  Future<void> _refresh() async {
    _backgroundRefresh.cancel();
    _refreshing = true;
    try {
      await RepositoryScope.read(context).refresh();
      await _trips.refresh(keepLoaded: true);
      await _expenses.refresh(keepLoaded: true);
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

  Future<void> _edit(Truck truck) async {
    final result = await Navigator.push<Object?>(
      context,
      MaterialPageRoute(builder: (_) => TruckFormPage(truck: truck)),
    );
    // The truck was deleted from its form: this page has nothing left to show.
    if (result == TruckFormPage.deletedResult && mounted) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final truck = repo.truckById(widget.truckId);
    if (truck == null) {
      return Scaffold(
        backgroundColor: colors.background,
        appBar: const SlateAppBar(title: 'Truck', titleFontSize: 17),
        body: const Center(child: Text('Truck not found')),
      );
    }

    return Scaffold(
      backgroundColor: colors.background,
      appBar: SlateAppBar(
        title: truck.number,
        titleFontSize: 17,
        titleSpacing: 0,
        toolbarHeight: d.touchHeight(56),
        actions: canWrite
            ? [
                IconButton(
                  key: const ValueKey('truck-detail-edit'),
                  tooltip: 'Edit',
                  icon: Icon(
                    Icons.edit_outlined,
                    size: d.scale(20),
                    color: Colors.white,
                  ),
                  onPressed: () => _edit(truck),
                ),
                SizedBox(width: d.width(8)),
              ]
            : null,
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([_trips, _expenses]),
        builder: (context, _) => RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: d.insets(left: 16, top: 16, right: 16, bottom: 32),
            children: [
              _summaryCard(context, truck),
              SizedBox(height: d.height(16)),
              _statCards(context),
              SizedBox(height: d.height(16)),
              _tripsCard(context, repo),
              SizedBox(height: d.height(16)),
              _expensesCard(context),
            ],
          ),
        ),
      ),
    );
  }

  // ── Summary ─────────────────────────────────────────────────────────────

  Widget _summaryCard(BuildContext context, Truck truck) {
    final d = context.dimensions;
    final colors = context.colors;
    final muted = TextStyle(color: AppColors.textMuted, fontSize: d.font(14));
    final typeLine = TruckLabels.typeAndCapacityLong(truck);

    return FleetCard(
      key: const ValueKey('truck-detail-summary'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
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
                    fontSize: d.font(20),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SizedBox(width: d.width(8)),
              TruckStatusPill(status: truck.status),
            ],
          ),
          SizedBox(height: d.height(10)),
          if (typeLine.isNotEmpty) ...[
            Text(typeLine, style: muted),
            SizedBox(height: d.height(6)),
          ],
          Text(TruckLabels.people(truck, withPhone: true), style: muted),
        ],
      ),
    );
  }

  // ── Month stats ─────────────────────────────────────────────────────────

  /// "…" while the month is being read, "—" if it could not be.
  String _money(double Function(TruckPeriodStats s) pick) {
    final stats = _stats;
    if (stats == null) return _statsFailed ? '—' : '…';
    return Fmt.rupees(pick(stats));
  }

  Widget _statCards(BuildContext context) {
    final d = context.dimensions;
    final stats = _stats;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _StatCard(
              key: const ValueKey('truck-month-earnings'),
              label: 'Month Earnings',
              value: _money((s) => s.earnings),
              valueColor: (stats?.earnings ?? 0) > 0 ? AppColors.ok : null,
              detail: TruckLabels.monthTrips(stats, failed: _statsFailed),
            ),
          ),
          SizedBox(width: d.width(12)),
          Expanded(
            child: _StatCard(
              key: const ValueKey('truck-month-expenses'),
              label: 'Truck Expenses',
              value: _money((s) => s.expenseTotal),
              valueColor: (stats?.expenseTotal ?? 0) > 0
                  ? AppColors.warn
                  : null,
              detail: 'Diesel & service',
            ),
          ),
        ],
      ),
    );
  }

  // ── Recent trips ────────────────────────────────────────────────────────

  Widget _tripsCard(BuildContext context, QuarryRepository repo) {
    final c = _trips;
    return _ListCard(
      key: const ValueKey('truck-recent-trips'),
      title: 'Recent Trips',
      controller: c,
      emptyText: 'No trips recorded for this truck yet.',
      failedText: 'Could not load trips',
      moreKey: const ValueKey('truck-trips-more'),
      moreLabel: 'Show more trips',
      rows: [
        for (final l in c.items)
          _ValueRow(
            title: [
              repo.customerById(l.customerId)?.name ?? 'Customer',
              TruckLabels.challan(l.challanNumber),
            ].where((p) => p.isNotEmpty).join(' · '),
            subtitle: [
              Fmt.quarryDate(l.loadedAt),
              TruckLabels.quantity(l.quantity, l.unit),
            ].where((p) => p.isNotEmpty).join(' · '),
            amount: Fmt.rupees(l.totalAmount),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => LoadDetailPage(loadId: l.id, initial: l),
              ),
            ),
          ),
      ],
    );
  }

  // ── Vehicle expenses ────────────────────────────────────────────────────

  Widget _expensesCard(BuildContext context) {
    final c = _expenses;
    return _ListCard(
      key: const ValueKey('truck-vehicle-expenses'),
      title: 'Vehicle Expenses',
      controller: c,
      emptyText: 'No expenses this month',
      failedText: 'Could not load expenses',
      moreKey: const ValueKey('truck-expenses-more'),
      moreLabel: 'Show more expenses',
      rows: [
        for (final e in c.items)
          _ValueRow(
            title: e.title.trim().isNotEmpty
                ? e.title.trim()
                : e.category.label,
            subtitle: [
              Fmt.quarryDate(e.spentAt),
              e.notes.trim().split('\n').first.trim(),
            ].where((p) => p.isNotEmpty).join(' · '),
            amount: '- ${Fmt.rupees(e.amount)}',
            amountColor: AppColors.warn,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ExpenseDetailPage(expenseId: e.id, initial: e),
              ),
            ),
          ),
      ],
    );
  }
}

/// A Month Earnings / Truck Expenses card.
class _StatCard extends StatelessWidget {
  const _StatCard({
    super.key,
    required this.label,
    required this.value,
    required this.detail,
    this.valueColor,
  });

  final String label;
  final String value;
  final String detail;

  /// Green earnings or red expenses; plain text for ₹ 0 and placeholders.
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return FleetCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: d.font(13),
              fontWeight: FontWeight.w600,
            ),
          ),
          SizedBox(height: d.height(4)),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: TextStyle(
                color: valueColor ?? colors.textPrimary,
                fontSize: d.font(22),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          SizedBox(height: d.height(2)),
          Text(
            detail,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: d.font(13),
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// A titled card listing [rows] from [controller], with its own loading,
/// empty, failure and "show more" states.
class _ListCard extends StatelessWidget {
  const _ListCard({
    super.key,
    required this.title,
    required this.controller,
    required this.rows,
    required this.emptyText,
    required this.failedText,
    required this.moreKey,
    required this.moreLabel,
  });

  final String title;
  final PagedListController<Object?> controller;
  final List<Widget> rows;
  final String emptyText;
  final String failedText;
  final Key moreKey;
  final String moreLabel;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final c = controller;
    final muted = TextStyle(color: AppColors.textMuted, fontSize: d.font(14));

    final List<Widget> body;
    if (c.isLoadingFirst) {
      body = [
        Padding(
          padding: EdgeInsets.symmetric(vertical: d.height(16)),
          child: const Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      ];
    } else if (c.items.isEmpty && c.error != null) {
      body = [_retryRow(context, failedText, muted)];
    } else if (c.items.isEmpty) {
      body = [
        Padding(
          padding: EdgeInsets.symmetric(vertical: d.height(10)),
          child: Text(emptyText, style: muted),
        ),
      ];
    } else {
      body = [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const FleetDivider(),
          rows[i],
        ],
        if (c.isLoading)
          Padding(
            padding: EdgeInsets.symmetric(vertical: d.height(10)),
            child: const Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else if (c.error != null)
          _retryRow(context, 'Could not load more', muted)
        else if (c.hasMore)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: moreKey,
              onPressed: c.loadMore,
              style: TextButton.styleFrom(
                foregroundColor: colors.textPrimary,
                padding: EdgeInsets.zero,
                textStyle: TextStyle(
                  fontSize: d.font(14),
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Text(moreLabel),
            ),
          ),
      ];
    }

    return FleetCard(
      padding: d.insets(left: 16, top: 16, right: 16, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: d.font(18),
              fontWeight: FontWeight.w700,
            ),
          ),
          SizedBox(height: d.height(2)),
          ...body,
        ],
      ),
    );
  }

  Widget _retryRow(BuildContext context, String text, TextStyle style) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: context.dimensions.height(4)),
      child: Row(
        children: [
          Expanded(child: Text(text, style: style)),
          TextButton(onPressed: controller.retry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

/// A row with a bold title, a grey subtitle and a bold amount on the right.
class _ValueRow extends StatelessWidget {
  const _ValueRow({
    required this.title,
    required this.subtitle,
    required this.amount,
    required this.onTap,
    this.amountColor,
  });

  final String title;
  final String subtitle;
  final String amount;
  final VoidCallback onTap;
  final Color? amountColor;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: d.height(8)),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: d.font(15),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: d.height(1)),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.textMuted,
                      fontSize: d.font(14),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: d.width(12)),
            Text(
              amount,
              style: TextStyle(
                color: amountColor ?? colors.textPrimary,
                fontSize: d.font(16),
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
