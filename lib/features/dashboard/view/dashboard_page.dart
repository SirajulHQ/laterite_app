import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_controller.dart';
import '../../loading/controller/repository_provider.dart';
import '../../loading/view/load_form_page.dart';
import '../../sales/view/sales_history_page.dart';

/// Owner's at-a-glance view of the day (product plan §2).
class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key, this.onSeeAll});

  /// Optional callback to switch to the sales tab in the app shell.
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final today = DateTime.now();
    final summary = repo.summaryFor(today);
    final colors = context.colors;
    final recent = repo.loads.take(6).toList();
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
      body: ListView(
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
                  '${summary.totalLoads}',
                  Icons.local_shipping,
                  AppColors.primary,
                ),
              ),
              SizedBox(width: (Dimensions.width10 * 1.2)),
              Expanded(
                child: _kpi(
                  context,
                  "Today's Sales",
                  Fmt.money(summary.totalSales),
                  Icons.trending_up,
                  AppColors.success,
                ),
              ),
            ],
          ),
          SizedBox(height: (Dimensions.height10 * 1.2)),
          _productSplit(context, repo, summary),
          SizedBox(height: (Dimensions.height10 * 1.2)),
          _collections(context, summary),
          SizedBox(height: (Dimensions.height10 * 1.2)),
          _outstanding(context, repo),
          SizedBox(height: (Dimensions.height10 * 1.2)),
          _trend(context, repo),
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
                    onSeeAll ??
                    () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const SalesHistoryPage(),
                      ),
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
      ),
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

  Widget _productSplit(
    BuildContext context,
    QuarryRepository repo,
    DailySummary summary,
  ) {
    final colors = context.colors;
    final products = repo.products;
    return SectionCard(
      title: "Today's product split",
      child: Column(
        children: products.map((p) {
          final b = summary.byProduct[p.id];
          final loads = b?.loads ?? 0;
          final amount = b?.amount ?? 0;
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

  Widget _collections(BuildContext context, DailySummary summary) {
    return SectionCard(
      title: "Today's collections",
      child: Row(
        children: [
          _collectionCell(context, 'Cash', summary.cashCollected, AppColors.ok),
          _collectionCell(context, 'UPI', summary.upiCollected, AppColors.info),
          _collectionCell(
            context,
            'Bank/Cheque',
            summary.bankCollected + summary.chequeCollected,
            AppColors.primaryLight,
          ),
          _collectionCell(
            context,
            'Credit',
            summary.creditOutstanding,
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

  Widget _outstanding(BuildContext context, QuarryRepository repo) {
    final total = repo.totalOutstanding;
    if (total <= 0.5) return const SizedBox.shrink();
    final overdue = repo.customers
        .where((c) => repo.outstandingBalance(c.id) > 0.5)
        .length;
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
                  '${Fmt.money(total)} across $overdue customers',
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

  Widget _trend(BuildContext context, QuarryRepository repo) {
    final trend = repo.salesTrend(7);
    final maxVal = trend.fold<double>(1, (m, e) => e.value > m ? e.value : m);
    final colors = context.colors;
    return SectionCard(
      title: 'Sales · last 7 days',
      child: SizedBox(
        height: (Dimensions.height10 * 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: trend.map((e) {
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
