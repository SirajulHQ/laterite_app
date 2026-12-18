import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_widgets.dart';
import '../model/daily_report.dart';

/// Totals card over the whole range, showing exactly the figures
/// [DailyReportTotals] holds. The unpaid figure carries the precise label
/// "Unpaid on these sales (as of now)" so it is never read as a balance.
class ReportTotalsCard extends StatelessWidget {
  const ReportTotalsCard({super.key, required this.totals});

  final DailyReportTotals totals;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    return SectionCard(
      title: 'Totals for the range',
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _Stat(label: 'Loads', value: '${totals.totalLoads}'),
              ),
              SizedBox(width: dimensions.width(10)),
              Expanded(
                child: _Stat(
                  label: 'Sales',
                  value: Fmt.money(totals.totalSales),
                ),
              ),
            ],
          ),
          SizedBox(height: dimensions.height(10)),
          Row(
            children: [
              Expanded(
                child: _Stat(
                  label: 'Expenses',
                  value: Fmt.money(totals.totalExpenses),
                  valueColor: totals.totalExpenses > 0 ? AppColors.warn : null,
                ),
              ),
              SizedBox(width: dimensions.width(10)),
              Expanded(
                child: _Stat(
                  label: 'Net profit',
                  value: Fmt.money(totals.netProfit),
                  valueColor: totals.netProfit < 0
                      ? AppColors.warn
                      : AppColors.ok,
                ),
              ),
            ],
          ),
          Divider(height: dimensions.height(26)),
          _Line(label: 'Cash', value: totals.cashCollected),
          _Line(label: 'UPI', value: totals.upiCollected),
          _Line(label: 'Bank transfer', value: totals.bankCollected),
          _Line(label: 'Cheque', value: totals.chequeCollected),
          Divider(height: dimensions.height(26)),
          _Line(
            label: 'Total collected',
            value: totals.totalCollected,
            bold: true,
          ),
          _Line(
            label: 'Unpaid on these sales (as of now)',
            value: totals.creditOutstanding,
            color: AppColors.warn,
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, this.valueColor});

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Container(
      padding: dimensions.insets(left: 12, top: 10, right: 12, bottom: 10),
      decoration: BoxDecoration(
        color: colors.surfaceLight,
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: dimensions.font(12),
              fontWeight: FontWeight.w600,
            ),
          ),
          SizedBox(height: dimensions.height(4)),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: dimensions.font(18),
              color: valueColor ?? colors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({
    required this.label,
    required this.value,
    this.bold = false,
    this.color,
  });

  final String label;
  final double value;
  final bool bold;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: dimensions.height(4)),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: dimensions.font(13),
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
          SizedBox(width: dimensions.width(10)),
          Text(
            Fmt.money(value),
            style: TextStyle(
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: color ?? colors.textPrimary,
              fontSize: dimensions.font(14),
            ),
          ),
        ],
      ),
    );
  }
}
