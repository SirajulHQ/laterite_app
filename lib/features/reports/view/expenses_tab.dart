import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../model/daily_report.dart';
import '../widgets/report_tab_widgets.dart';

class ExpensesTab extends StatelessWidget {
  const ExpensesTab({super.key, required this.report, required this.onRefresh});

  final DailyReport report;

  /// Pull-to-refresh: re-reads the current range (owned by ReportsPage).
  final Future<void> Function() onRefresh;

  static const _donutColors = [
    AppColors.warn,
    AppColors.warning,
    AppColors.accent,
    AppColors.primary,
    AppColors.info,
    AppColors.success,
  ];

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final t = report.totals;
    final dayCount = report.days.length;
    final dailyAvg = dayCount > 0 ? t.totalExpenses / dayCount : 0.0;
    final activeDays = report.days.where((d) => d.totalExpenses > 0).toList()
      ..sort((a, b) => b.totalExpenses.compareTo(a.totalExpenses));
    final topDayLabel = activeDays.isEmpty
        ? '—'
        : Fmt.dayMonth(activeDays.first.day);

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        padding: d.insets(left: 16, top: 14, right: 16, bottom: 16),
        children: [
          ReportKpiRow(
            stats: [
              ReportKpiStat(
                'Total Spent',
                Fmt.moneyCompact(t.totalExpenses),
                valueColor: AppColors.warn,
              ),
              ReportKpiStat('Top Day', topDayLabel),
              ReportKpiStat('Daily Avg', Fmt.moneyCompact(dailyAvg)),
            ],
          ),
          SizedBox(height: d.height(14)),

          AppOutlinedCard(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: d.scale(110),
                  height: d.scale(110),
                  child: ExpenseDonutChart(
                    days: activeDays,
                    total: t.totalExpenses,
                  ),
                ),
                SizedBox(width: d.width(16)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'By Day',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: d.font(15),
                        ),
                      ),
                      SizedBox(height: d.height(10)),
                      if (activeDays.isEmpty)
                        Text(
                          'No expenses',
                          style: TextStyle(
                            color: context.colors.textSecondary,
                            fontSize: d.font(13),
                          ),
                        )
                      else
                        for (
                          var i = 0;
                          i < activeDays.length.clamp(0, 3);
                          i++
                        ) ...[
                          if (i > 0) SizedBox(height: d.height(4)),
                          Row(
                            children: [
                              Container(
                                width: d.scale(10),
                                height: d.scale(10),
                                decoration: BoxDecoration(
                                  color: _donutColors[i % _donutColors.length],
                                  shape: BoxShape.circle,
                                ),
                              ),
                              SizedBox(width: d.width(6)),
                              Expanded(
                                child: Text(
                                  Fmt.dayMonth(activeDays[i].day),
                                  style: TextStyle(
                                    fontSize: d.font(12.5),
                                    color: context.colors.textSecondary,
                                  ),
                                ),
                              ),
                              Text(
                                t.totalExpenses > 0
                                    ? '${(activeDays[i].totalExpenses / t.totalExpenses * 100).toStringAsFixed(0)}%'
                                    : '—',
                                style: TextStyle(
                                  fontSize: d.font(12.5),
                                  fontWeight: FontWeight.w700,
                                  color: context.colors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ],
                    ],
                  ),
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
                    ('Date', 4, TextAlign.start),
                    ('Entries', 3, TextAlign.center),
                    ('Amount', 5, TextAlign.end),
                  ],
                ),
                if (activeDays.isEmpty)
                  Padding(
                    padding: EdgeInsets.all(d.scale(16)),
                    child: Text(
                      'No expenses in this period.',
                      style: TextStyle(color: context.colors.textSecondary),
                    ),
                  )
                else
                  for (var i = 0; i < activeDays.length; i++)
                    ReportTableRow(
                      isLast: i == activeDays.length - 1,
                      cols: [
                        (
                          Fmt.dayMonth(activeDays[i].day),
                          4,
                          TextAlign.start,
                          null,
                        ),
                        (
                          '${activeDays[i].totalLoads}',
                          3,
                          TextAlign.center,
                          null,
                        ),
                        (
                          Fmt.money(activeDays[i].totalExpenses),
                          5,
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
}

// ── Expense donut chart ───────────────────────────────────────────────────────

class ExpenseDonutChart extends StatelessWidget {
  const ExpenseDonutChart({super.key, required this.days, required this.total});

  final List<DailyReportDay> days;
  final double total;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return CustomPaint(
      painter: _DonutPainter(
        days: days,
        total: total,
        centreLabel: Fmt.moneyCompact(total),
        centreLabelColor: AppColors.warn,
        centreFontSize: d.font(11),
        trackColor: context.colors.surfaceLight,
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter({
    required this.days,
    required this.total,
    required this.centreLabel,
    required this.centreLabelColor,
    required this.centreFontSize,
    required this.trackColor,
  });

  final List<DailyReportDay> days;
  final double total;
  final String centreLabel;
  final Color centreLabelColor;
  final double centreFontSize;
  final Color trackColor;

  static const _colors = [
    AppColors.warn,
    AppColors.warning,
    AppColors.accent,
    AppColors.primary,
    AppColors.info,
    AppColors.success,
  ];

  static const double _stroke = 18;
  static const double _gap = 0.03;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final radius = (size.shortestSide / 2) - _stroke / 2;
    const startOffset = -math.pi / 2;

    canvas.drawCircle(
      Offset(cx, cy),
      radius,
      Paint()
        ..color = trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke,
    );

    if (total <= 0 || days.isEmpty) {
      _drawLabel(canvas, Offset(cx, cy), centreLabel);
      return;
    }

    final slices = <(double, Color)>[];
    double rest = 0;
    for (var i = 0; i < days.length; i++) {
      if (i < _colors.length - 1) {
        slices.add((days[i].totalExpenses, _colors[i % _colors.length]));
      } else {
        rest += days[i].totalExpenses;
      }
    }
    if (rest > 0) slices.add((rest, _colors.last));

    double angle = startOffset;
    for (final (value, color) in slices) {
      final sweep = (value / total) * (2 * math.pi) - _gap;
      if (sweep <= 0) {
        angle += (value / total) * (2 * math.pi);
        continue;
      }
      canvas.drawArc(
        Rect.fromCircle(center: Offset(cx, cy), radius: radius),
        angle,
        sweep,
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = _stroke
          ..strokeCap = StrokeCap.butt,
      );
      angle += sweep + _gap;
    }

    _drawLabel(canvas, Offset(cx, cy), centreLabel);
  }

  void _drawLabel(Canvas canvas, Offset centre, String text) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: centreLabelColor,
          fontSize: centreFontSize,
          fontWeight: FontWeight.w800,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, centre - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) =>
      old.total != total || old.days != days;
}
