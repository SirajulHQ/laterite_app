import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../loading/controller/quarry_repository.dart';
import '../model/daily_report.dart';
import '../model/product_report.dart';
import '../widgets/report_tab_widgets.dart';

class SalesTab extends StatelessWidget {
  const SalesTab({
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

  static const _monthNames = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static String _monthAbbr(int m) => _monthNames[m - 1];

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final t = report.totals;
    final rows = products?.rows ?? [];

    final dispatchedQty = rows.fold<double>(0, (s, r) => s + r.quantity);
    String qtyUnit = '';
    if (rows.length == 1) {
      final row = rows.first;
      final wireName = row.quantityUnit.isNotEmpty
          ? row.quantityUnit
          : (repo.productById(row.productId)?.unit.name ?? '');
      if (wireName.isNotEmpty && wireName != 'mixed') {
        qtyUnit = MeasurementUnit.fromName(wireName).shortLabel;
      }
    } else if (rows.length > 1) {
      final units = rows
          .map(
            (r) => r.quantityUnit.isNotEmpty
                ? r.quantityUnit
                : (repo.productById(r.productId)?.unit.name ?? ''),
          )
          .toSet();
      if (units.length == 1 && !units.contains('mixed')) {
        qtyUnit = MeasurementUnit.fromName(units.first).shortLabel;
      }
    }
    final dispatchedLabel = dispatchedQty == 0
        ? '0'
        : qtyUnit.isEmpty
        ? Fmt.qty(dispatchedQty)
        : '${Fmt.qty(dispatchedQty)} $qtyUnit';

    final allDays = report.days;
    final chartDays = allDays.length > 7
        ? allDays.sublist(allDays.length - 7)
        : allDays;

    final chartBadge = chartDays.isEmpty
        ? ''
        : chartDays.length == 1
        ? '${chartDays.first.day.day}'
        : '${chartDays.first.day.day}–${chartDays.last.day.day} ${_monthAbbr(chartDays.last.day.month)}';

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        padding: d.insets(left: 16, top: 14, right: 16, bottom: 16),
        children: [
          ReportKpiRow(
            stats: [
              ReportKpiStat('Total Sales', Fmt.moneyCompact(t.totalSales)),
              ReportKpiStat('Loads', t.totalLoads.toString()),
              ReportKpiStat(
                'Dispatched',
                dispatchedLabel,
                valueColor: AppColors.success,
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
                        'Daily Dispatch Sales',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: d.font(15),
                        ),
                      ),
                    ),
                    if (chartBadge.isNotEmpty)
                      Text(
                        chartBadge,
                        style: TextStyle(
                          color: AppColors.success,
                          fontSize: d.font(12.5),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                  ],
                ),
                SizedBox(height: d.height(14)),
                ReportBarChart(
                  days: chartDays,
                  valueOf: (day) => day.totalSales,
                  barColor: AppColors.primary,
                  highlightColor: AppColors.accent,
                ),
              ],
            ),
          ),
          SizedBox(height: d.height(14)),

          AppOutlinedCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ReportTableHeader(
                  cols: const [
                    ('Product', 5, TextAlign.start),
                    ('Loads', 3, TextAlign.center),
                    ('Sales', 4, TextAlign.end),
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
                          repo.productById(rows[i].productId)?.name ??
                              'Removed product',
                          5,
                          TextAlign.start,
                          null,
                        ),
                        (rows[i].loads.toString(), 3, TextAlign.center, null),
                        (Fmt.money(rows[i].amount), 4, TextAlign.end, null),
                      ],
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
