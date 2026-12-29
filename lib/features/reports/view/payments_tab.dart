import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../model/daily_report.dart';
import '../widgets/report_tab_widgets.dart';

class PaymentsTab extends StatelessWidget {
  const PaymentsTab({super.key, required this.report, required this.onRefresh});

  final DailyReport report;

  /// Pull-to-refresh: re-reads the current range (owned by ReportsPage).
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final t = report.totals;
    final total = t.totalCollected;
    final recovery = t.totalSales > 0
        ? (t.totalCollected / t.totalSales * 100)
        : 0.0;
    final totalEntries = report.days.fold(0, (s, d) => s + d.totalLoads);

    final modes = [
      (
        'UPI / Bank Transfer',
        t.upiCollected + t.bankCollected,
        AppColors.success,
      ),
      ('Cash Counter', t.cashCollected, AppColors.accent),
      ('Cheque / NEFT', t.chequeCollected, AppColors.primary),
    ];

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        padding: d.insets(left: 16, top: 14, right: 16, bottom: 16),
        children: [
          ReportKpiRow(
            stats: [
              ReportKpiStat(
                'Collected',
                Fmt.moneyCompact(t.totalCollected),
                valueColor: AppColors.success,
              ),
              ReportKpiStat(
                'Pending Due',
                Fmt.moneyCompact(t.creditOutstanding),
                valueColor: AppColors.warn,
              ),
              ReportKpiStat('Recovery', '${recovery.toStringAsFixed(1)}%'),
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
                        'Collections by Mode',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: d.font(15),
                        ),
                      ),
                    ),
                    Text(
                      '$totalEntries entries',
                      style: TextStyle(
                        color: context.colors.textSecondary,
                        fontSize: d.font(13),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: d.height(14)),
                for (final (label, amount, color) in modes)
                  PaymentModeBar(
                    label: label,
                    amount: amount,
                    total: total,
                    color: color,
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
                    ('Mode', 5, TextAlign.start),
                    ('Amount', 4, TextAlign.end),
                    ('Share', 3, TextAlign.end),
                  ],
                ),
                for (var i = 0; i < modes.length; i++) ...[
                  () {
                    final (label, amount, _) = modes[i];
                    final pct = total <= 0 ? 0.0 : (amount / total * 100);
                    return ReportTableRow(
                      isLast: i == modes.length - 1,
                      cols: [
                        (label, 5, TextAlign.start, null),
                        (
                          Fmt.money(amount),
                          4,
                          TextAlign.end,
                          amount > 0 ? AppColors.success : null,
                        ),
                        ('${pct.toStringAsFixed(1)}%', 3, TextAlign.end, null),
                      ],
                    );
                  }(),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
