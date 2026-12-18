import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../model/daily_report.dart';

/// One day in the range. A day with no activity is shown dimmed (not hidden),
/// so the range reads as complete even across quiet days.
class ReportDayTile extends StatelessWidget {
  const ReportDayTile({super.key, required this.day});

  final DailyReportDay day;

  bool get _isQuiet =>
      day.totalLoads == 0 &&
      day.totalSales == 0 &&
      day.totalExpenses == 0 &&
      day.totalCollected == 0 &&
      day.creditOutstanding == 0;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final quiet = _isQuiet;
    final primary = quiet ? colors.textTertiary : colors.textPrimary;
    final secondary = quiet ? colors.textTertiary : colors.textSecondary;

    return Padding(
      padding: EdgeInsets.symmetric(vertical: dimensions.height(8)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  Fmt.dayLabel(day.day),
                  style: TextStyle(
                    color: primary,
                    fontSize: dimensions.font(13.5),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: dimensions.height(2)),
                Text(
                  quiet
                      ? 'No activity'
                      : '${day.totalLoads} ${day.totalLoads == 1 ? 'load' : 'loads'} · '
                            'collected ${Fmt.money(day.totalCollected)}',
                  style: TextStyle(
                    color: secondary,
                    fontSize: dimensions.font(11.5),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: dimensions.width(10)),
          Text(
            Fmt.money(day.totalSales),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: dimensions.font(14),
              color: quiet ? colors.textTertiary : AppColors.primary,
            ),
          ),
        ],
      ),
    );
  }
}
