import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../model/daily_report.dart';

// ── KPI stat box ──────────────────────────────────────────────────────────────

class ReportKpiStat {
  const ReportKpiStat(this.label, this.value, {this.valueColor});
  final String label;
  final String value;
  final Color? valueColor;
}

class ReportKpiRow extends StatelessWidget {
  const ReportKpiRow({super.key, required this.stats});
  final List<ReportKpiStat> stats;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Row(
      children: [
        for (var i = 0; i < stats.length; i++) ...[
          if (i > 0) SizedBox(width: d.width(10)),
          Expanded(child: ReportKpiBox(stat: stats[i])),
        ],
      ],
    );
  }
}

class ReportKpiBox extends StatelessWidget {
  const ReportKpiBox({super.key, required this.stat});
  final ReportKpiStat stat;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return Container(
      padding: d.insets(left: 12, top: 10, right: 12, bottom: 10),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(d.scale(12)),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            stat.label,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: d.font(12),
              fontWeight: FontWeight.w500,
            ),
          ),
          SizedBox(height: d.height(5)),
          Text(
            stat.value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: stat.valueColor ?? colors.textPrimary,
              fontSize: d.font(16),
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Section table header + rows ───────────────────────────────────────────────

/// [cols] is a list of `(label, flex, alignment)`.
class ReportTableHeader extends StatelessWidget {
  const ReportTableHeader({super.key, required this.cols});
  final List<(String, int, TextAlign)> cols;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return Container(
      color: colors.surfaceLight,
      padding: d.insets(left: 16, top: 10, right: 16, bottom: 10),
      child: Row(
        children: [
          for (final (label, flex, align) in cols)
            Expanded(
              flex: flex,
              child: Text(
                label,
                textAlign: align,
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: d.font(12.5),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// [cols] is a list of `(text, flex, alignment, color?)`.
class ReportTableRow extends StatelessWidget {
  const ReportTableRow({
    super.key,
    required this.cols,
    this.isLast = false,
  });
  final List<(String, int, TextAlign, Color?)> cols;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return Column(
      children: [
        Padding(
          padding: d.insets(left: 16, top: 14, right: 16, bottom: 14),
          child: Row(
            children: [
              for (final (text, flex, align, color) in cols)
                Expanded(
                  flex: flex,
                  child: Text(
                    text,
                    textAlign: align,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color ?? colors.textPrimary,
                      fontSize: d.font(14),
                      fontWeight: color != null
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (!isLast) const AppOutlinedDivider(),
      ],
    );
  }
}

// ── Bar chart (day-level sparkbar) ────────────────────────────────────────────

class ReportBarChart extends StatelessWidget {
  const ReportBarChart({
    super.key,
    required this.days,
    required this.valueOf,
    this.barColor = AppColors.primary,
    this.highlightColor = AppColors.accent,
  });

  final List<DailyReportDay> days;
  final double Function(DailyReportDay) valueOf;
  final Color barColor;
  final Color highlightColor;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    if (days.isEmpty) {
      return SizedBox(
        height: d.height(140),
        child: Center(
          child: Text(
            'No data',
            style: TextStyle(color: context.colors.textTertiary),
          ),
        ),
      );
    }
    final values = days.map(valueOf).toList();
    final maxVal = values.reduce(math.max);
    final step = math.max(1, (days.length / 7).ceil());

    return SizedBox(
      height: d.height(140),
      child: CustomPaint(
        painter: _BarChartPainter(
          values: values,
          days: days,
          step: step,
          maxVal: maxVal <= 0 ? 1 : maxVal,
          highlightIndex: days.length - 1,
          barColor: barColor,
          highlightColor: highlightColor,
          labelColor: context.colors.textTertiary,
          labelFontSize: d.font(10),
        ),
        size: Size.infinite,
      ),
    );
  }
}

class _BarChartPainter extends CustomPainter {
  _BarChartPainter({
    required this.values,
    required this.days,
    required this.step,
    required this.maxVal,
    required this.highlightIndex,
    required this.barColor,
    required this.highlightColor,
    required this.labelColor,
    required this.labelFontSize,
  });

  final List<double> values;
  final List<DailyReportDay> days;
  final int step;
  final double maxVal;
  final int highlightIndex;
  final Color barColor;
  final Color highlightColor;
  final Color labelColor;
  final double labelFontSize;

  static const double _labelH = 16;
  static const double _barSpacing = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final chartH = size.height - _labelH;
    final n = values.length;
    final barW = (size.width - _barSpacing * (n - 1)) / n;

    for (var i = 0; i < n; i++) {
      final x = i * (barW + _barSpacing);
      final ratio = values[i] / maxVal;
      final barH = ratio * chartH * 0.85;
      final top = chartH - barH;
      final paint = Paint()
        ..color = i == highlightIndex ? highlightColor : barColor
        ..style = PaintingStyle.fill;
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(x, top, barW, barH),
          topLeft: const Radius.circular(3),
          topRight: const Radius.circular(3),
        ),
        paint,
      );

      if (i % step == 0 || i == n - 1) {
        final label = '${days[i].day.day}';
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: TextStyle(
              color: i == highlightIndex ? highlightColor : labelColor,
              fontSize: labelFontSize,
              fontWeight: i == highlightIndex
                  ? FontWeight.w700
                  : FontWeight.w400,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x + barW / 2 - tp.width / 2, chartH + 2));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BarChartPainter old) =>
      old.values != values || old.highlightIndex != highlightIndex;
}

// ── Weekly profit chart ───────────────────────────────────────────────────────

class WeeklyProfitChart extends StatelessWidget {
  const WeeklyProfitChart({super.key, required this.days});
  final List<DailyReportDay> days;

  static List<({String label, double sales, double profit})> aggregate(
    List<DailyReportDay> days,
  ) {
    if (days.isEmpty) return [];
    final sorted = [...days]..sort((a, b) => a.day.compareTo(b.day));
    final first = sorted.first.day;
    final weekdayOffset = first.weekday - 1;
    final weekStart = first.subtract(Duration(days: weekdayOffset));

    final buckets = <int, (double sales, double profit)>{};
    for (final d in sorted) {
      final diff = d.day.difference(weekStart).inDays;
      final wk = diff ~/ 7;
      final prev = buckets[wk] ?? (0.0, 0.0);
      buckets[wk] = (prev.$1 + d.totalSales, prev.$2 + d.netProfit);
    }
    final keys = buckets.keys.toList()..sort();
    return [
      for (var i = 0; i < keys.length; i++)
        (
          label: 'Wk ${i + 1}',
          sales: buckets[keys[i]]!.$1,
          profit: buckets[keys[i]]!.$2,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final weeks = aggregate(days);

    if (weeks.isEmpty) {
      return SizedBox(
        height: d.height(140),
        child: Center(
          child: Text(
            'No data',
            style: TextStyle(color: context.colors.textTertiary),
          ),
        ),
      );
    }

    final salesVals = weeks.map((w) => w.sales).toList();
    final profitVals = weeks.map((w) => w.profit).toList();
    final labels = weeks.map((w) => w.label).toList();
    final maxVal = salesVals.reduce(math.max);

    return SizedBox(
      height: d.height(140),
      child: CustomPaint(
        painter: _WeeklyChartPainter(
          salesValues: salesVals,
          profitValues: profitVals,
          labels: labels,
          maxVal: maxVal <= 0 ? 1 : maxVal,
          barColor: AppColors.primary,
          highlightColor: AppColors.accent,
          lineColor: AppColors.success,
          labelColor: context.colors.textTertiary,
          highlightLabelColor: AppColors.accent,
          labelFontSize: d.font(10),
        ),
        size: Size.infinite,
      ),
    );
  }
}

class _WeeklyChartPainter extends CustomPainter {
  const _WeeklyChartPainter({
    required this.salesValues,
    required this.profitValues,
    required this.labels,
    required this.maxVal,
    required this.barColor,
    required this.highlightColor,
    required this.lineColor,
    required this.labelColor,
    required this.highlightLabelColor,
    required this.labelFontSize,
  });

  final List<double> salesValues;
  final List<double> profitValues;
  final List<String> labels;
  final double maxVal;
  final Color barColor;
  final Color highlightColor;
  final Color lineColor;
  final Color labelColor;
  final Color highlightLabelColor;
  final double labelFontSize;

  static const double _labelH = 20;
  static const double _barSpacing = 12;

  @override
  void paint(Canvas canvas, Size size) {
    final chartH = size.height - _labelH;
    final n = salesValues.length;
    if (n == 0) return;
    final barW = (size.width - _barSpacing * (n - 1)) / n;
    final lastIndex = n - 1;

    for (var i = 0; i < n; i++) {
      final x = i * (barW + _barSpacing);
      final ratio = salesValues[i] / maxVal;
      final barH = ratio * chartH * 0.85;
      final top = chartH - barH;

      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(x, top, barW, barH),
          topLeft: const Radius.circular(4),
          topRight: const Radius.circular(4),
        ),
        Paint()
          ..color = i == lastIndex ? highlightColor : barColor
          ..style = PaintingStyle.fill,
      );

      final label = labels[i];
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: i == lastIndex ? highlightLabelColor : labelColor,
            fontSize: labelFontSize,
            fontWeight: i == lastIndex ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + barW / 2 - tp.width / 2, chartH + 4));
    }

    if (profitValues.length == n) {
      final linePaint = Paint()
        ..color = lineColor
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      final path = Path();
      for (var i = 0; i < n; i++) {
        final barW2 = (size.width - _barSpacing * (n - 1)) / n;
        final cx = i * (barW2 + _barSpacing) + barW2 / 2;
        final cy = chartH - (profitValues[i] / maxVal) * chartH * 0.85;
        if (i == 0) {
          path.moveTo(cx, cy);
        } else {
          path.lineTo(cx, cy);
        }
        canvas.drawCircle(Offset(cx, cy), 4, Paint()..color = lineColor);
        canvas.drawCircle(Offset(cx, cy), 2, Paint()..color = Colors.white);
      }
      canvas.drawPath(path, linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _WeeklyChartPainter old) =>
      old.salesValues != salesValues || old.profitValues != profitValues;
}

// ── Payment mode horizontal progress bar ─────────────────────────────────────

class PaymentModeBar extends StatelessWidget {
  const PaymentModeBar({
    super.key,
    required this.label,
    required this.amount,
    required this.total,
    required this.color,
  });

  final String label;
  final double amount;
  final double total;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final ratio = total <= 0 ? 0.0 : (amount / total).clamp(0.0, 1.0);
    final pct = total <= 0 ? 0.0 : (amount / total * 100);

    return Padding(
      padding: EdgeInsets.only(bottom: d.height(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: d.font(13.5),
                    color: colors.textPrimary,
                  ),
                ),
              ),
              Text(
                '${Fmt.money(amount)} (${pct.toStringAsFixed(1)}%)',
                style: TextStyle(
                  fontSize: d.font(13),
                  color: colors.textSecondary,
                ),
              ),
            ],
          ),
          SizedBox(height: d.height(6)),
          ClipRRect(
            borderRadius: BorderRadius.circular(d.scale(99)),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: d.height(11),
              backgroundColor: colors.surfaceLight,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }
}
