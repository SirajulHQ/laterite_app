import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../loading/controller/quarry_repository.dart';
import '../model/daily_report.dart';
import '../model/product_report.dart';
import '../widgets/report_tab_widgets.dart';

class ProfitLossTab extends StatelessWidget {
  const ProfitLossTab({
    super.key,
    required this.report,
    required this.products,
    required this.repo,
    required this.onRefresh,
  });

  final DailyReport report;
  final ProductReport? products;
  final QuarryRepository repo;

  /// Pull-to-refresh: re-reads the current range (owned by ReportsPage).
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final t = report.totals;
    final margin = t.totalSales > 0 ? (t.netProfit / t.totalSales * 100) : 0.0;
    final rows = products?.rows ?? [];

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        padding: d.insets(left: 16, top: 14, right: 16, bottom: 16),
        children: [
          ReportKpiRow(
            stats: [
              ReportKpiStat('Sales', Fmt.moneyCompact(t.totalSales)),
              ReportKpiStat(
                'Expenses',
                Fmt.moneyCompact(t.totalExpenses),
                valueColor: AppColors.warn,
              ),
              ReportKpiStat(
                'Net Profit',
                Fmt.moneyCompact(t.netProfit),
                valueColor: t.netProfit >= 0
                    ? AppColors.success
                    : AppColors.warn,
              ),
            ],
          ),
          SizedBox(height: d.height(14)),

          AppOutlinedCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Weekly Revenue & Profit',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: d.font(15),
                        ),
                      ),
                    ),
                    SizedBox(width: d.width(8)),
                    Text(
                      '${margin.clamp(0, 999.9).toStringAsFixed(1)}% margin',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppColors.success,
                        fontSize: d.font(12.5),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: d.height(14)),
                WeeklyProfitChart(days: report.days),
              ],
            ),
          ),
          SizedBox(height: d.height(14)),

          AppOutlinedCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ReportTableHeader(
                  cols: const [
                    ('Category', 5, TextAlign.start),
                    ('Qty', 3, TextAlign.center),
                    ('Amount', 4, TextAlign.end),
                  ],
                ),
                if (rows.isEmpty)
                  Padding(
                    padding: EdgeInsets.all(d.scale(16)),
                    child: Text(
                      'No loads in this period.',
                      style: TextStyle(color: context.colors.textSecondary),
                    ),
                  )
                else
                  for (var i = 0; i < rows.length; i++)
                    ReportTableRow(
                      isLast: i == rows.length - 1,
                      cols: [
                        (
                          _productName(rows[i].productId),
                          5,
                          TextAlign.start,
                          null,
                        ),
                        (_qtyLabel(rows[i]), 3, TextAlign.center, null),
                        (
                          Fmt.money(rows[i].amount),
                          4,
                          TextAlign.end,
                          AppColors.warn,
                        ),
                      ],
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _productName(String id) =>
      repo.productById(id)?.name ?? 'Removed product';

  String _qtyLabel(ProductReportRow row) {
    if (row.quantityUnit == 'mixed') return 'mixed';
    final unit = row.quantityUnit.isEmpty
        ? (repo.productById(row.productId)?.unit.shortLabel ?? '')
        : row.quantityUnit;
    return '${Fmt.qty(row.quantity)}${unit.isEmpty ? '' : ' $unit'}';
  }
}
