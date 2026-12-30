import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../model/report_range.dart';

/// Custom bottom-sheet date-range picker used by [ReportsPage].
///
/// Returns `(from, to)` on Apply, or `null` on Cancel/dismiss.
class ReportDateRangeSheet extends StatefulWidget {
  const ReportDateRangeSheet({
    super.key,
    required this.initial,
    required this.lastSelectable,
  });

  final ReportRange initial;
  final DateTime lastSelectable;

  @override
  State<ReportDateRangeSheet> createState() => _ReportDateRangeSheetState();
}

class _ReportDateRangeSheetState extends State<ReportDateRangeSheet> {
  late DateTime _from;
  late DateTime _to;
  late DateTime _calMonth;
  _Tap _nextTap = _Tap.from;

  static const _months = [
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

  @override
  void initState() {
    super.initState();
    _from = widget.initial.from;
    _to = widget.initial.to;
    _calMonth = DateTime(_to.year, _to.month);
  }

  void _applyPreset(_Preset preset) {
    final today = widget.lastSelectable;
    setState(() {
      switch (preset) {
        case _Preset.today:
          _from = _to = today;
        case _Preset.last7Days:
          _from = today.subtract(const Duration(days: 6));
          _to = today;
        case _Preset.thisMonth:
          _from = DateTime(today.year, today.month, 1);
          _to = today;
        case _Preset.lastMonth:
          final first = DateTime(today.year, today.month - 1, 1);
          final last = DateTime(today.year, today.month, 0);
          _from = first;
          _to = last.isAfter(today) ? today : last;
      }
      _calMonth = DateTime(_to.year, _to.month);
      _nextTap = _Tap.from;
    });
  }

  _Preset? get _activePreset {
    final today = widget.lastSelectable;
    if (_from == today && _to == today) return _Preset.today;
    if (_from == today.subtract(const Duration(days: 6)) && _to == today) {
      return _Preset.last7Days;
    }
    if (_from == DateTime(today.year, today.month, 1) && _to == today) {
      return _Preset.thisMonth;
    }
    return null;
  }

  void _tapDay(DateTime day) {
    if (day.isAfter(widget.lastSelectable)) return;
    setState(() {
      if (_nextTap == _Tap.from) {
        _from = day;
        _to = day;
        _nextTap = _Tap.to;
      } else {
        if (day.isBefore(_from)) {
          _to = _from;
          _from = day;
        } else {
          _to = day;
        }
        _nextTap = _Tap.from;
      }
    });
  }

  void _prevMonth() =>
      setState(() => _calMonth = DateTime(_calMonth.year, _calMonth.month - 1));
  void _nextMonth() =>
      setState(() => _calMonth = DateTime(_calMonth.year, _calMonth.month + 1));

  String? get _error => ReportRange.validateDates(_from, _to);
  int get _days => _to.difference(_from).inDays + 1;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final error = _error;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Handle
            Center(
              child: Container(
                margin: EdgeInsets.only(top: d.height(10)),
                width: d.width(40),
                height: d.height(4),
                decoration: BoxDecoration(
                  color: colors.border,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
            // Header
            Padding(
              padding: d.insets(left: 20, top: 14, right: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Select Date Range',
                      style: TextStyle(
                        fontSize: d.font(16),
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      final today = widget.lastSelectable;
                      setState(() {
                        _from = DateTime(today.year, today.month, 1);
                        _to = today;
                        _calMonth = DateTime(_to.year, _to.month);
                        _nextTap = _Tap.from;
                      });
                    },
                    child: Text(
                      'Reset',
                      style: TextStyle(
                        color: AppColors.warn,
                        fontSize: d.font(14),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  InkResponse(
                    radius: d.scale(20),
                    onTap: () => Navigator.pop(context, null),
                    child: Icon(Icons.close, size: d.scale(20)),
                  ),
                ],
              ),
            ),
            // Preset chips
            Padding(
              padding: d.insets(left: 16, top: 14, right: 16),
              child: Wrap(
                spacing: d.width(8),
                runSpacing: d.height(8),
                children: [
                  for (final preset in _Preset.values)
                    _PresetChip(
                      label: preset.label,
                      selected: _activePreset == preset,
                      onTap: () => _applyPreset(preset),
                    ),
                ],
              ),
            ),
            SizedBox(height: d.height(14)),
            // From / To date fields
            Padding(
              padding: d.insets(left: 16, right: 16),
              child: Row(
                children: [
                  Expanded(
                    child: _DateField(label: 'From Date', date: _from),
                  ),
                  SizedBox(width: d.width(10)),
                  Expanded(
                    child: _DateField(label: 'To Date', date: _to),
                  ),
                ],
              ),
            ),
            SizedBox(height: d.height(14)),
            // Calendar
            Padding(
              padding: d.insets(left: 16, right: 16),
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: colors.border),
                  borderRadius: BorderRadius.circular(d.scale(12)),
                ),
                child: Column(
                  children: [
                    // Month navigation
                    Padding(
                      padding: d.insets(
                        left: 12,
                        top: 10,
                        right: 12,
                        bottom: 8,
                      ),
                      child: Row(
                        children: [
                          InkResponse(
                            radius: d.scale(18),
                            onTap: _prevMonth,
                            child: Icon(Icons.chevron_left, size: d.scale(22)),
                          ),
                          Expanded(
                            child: Center(
                              child: Text(
                                '${_months[_calMonth.month - 1]} ${_calMonth.year}',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: d.font(14),
                                ),
                              ),
                            ),
                          ),
                          InkResponse(
                            radius: d.scale(18),
                            onTap: _nextMonth,
                            child: Icon(Icons.chevron_right, size: d.scale(22)),
                          ),
                        ],
                      ),
                    ),
                    // Weekday row
                    Padding(
                      padding: d.insets(left: 8, right: 8, bottom: 4),
                      child: Row(
                        children: [
                          for (final label in const [
                            'S',
                            'M',
                            'T',
                            'W',
                            'T',
                            'F',
                            'S',
                          ])
                            Expanded(
                              child: Center(
                                child: Text(
                                  label,
                                  style: TextStyle(
                                    color: colors.textSecondary,
                                    fontSize: d.font(12),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    // Day grid
                    Padding(
                      padding: d.insets(left: 8, right: 8, bottom: 10),
                      child: ReportCalendarGrid(
                        month: _calMonth,
                        from: _from,
                        to: _to,
                        lastSelectable: widget.lastSelectable,
                        onTap: _tapDay,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(height: d.height(16)),
            // Footer
            Padding(
              padding: d.insets(left: 16, right: 16, bottom: 12),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: d.touchHeight(48),
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(context, null),
                        style: OutlinedButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(d.scale(12)),
                          ),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                  ),
                  SizedBox(width: d.width(12)),
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: d.touchHeight(48),
                      child: ElevatedButton(
                        onPressed: error != null
                            ? null
                            : () => Navigator.pop(context, (_from, _to)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.accent,
                          foregroundColor: AppColors.onAccent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(d.scale(12)),
                          ),
                        ),
                        child: Text(
                          error ??
                              'Apply Range ($_days ${_days == 1 ? 'day' : 'days'})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _Tap { from, to }

enum _Preset {
  today('Today'),
  last7Days('Last 7 Days'),
  thisMonth('This Month'),
  lastMonth('Last Month');

  const _Preset(this.label);
  final String label;
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: d.width(16),
          vertical: d.height(8),
        ),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : colors.card,
          borderRadius: BorderRadius.circular(d.scale(99)),
          border: Border.all(
            color: selected ? AppColors.primary : colors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : colors.textPrimary,
            fontSize: d.font(13),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({required this.label, required this.date});
  final String label;
  final DateTime date;

  static const _months = [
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

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final text =
        '${date.day.toString().padLeft(2, '0')} '
        '${_months[date.month - 1]} ${date.year}';
    return Container(
      padding: d.insets(left: 14, top: 10, right: 14, bottom: 10),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(d.scale(10)),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: d.font(11),
              fontWeight: FontWeight.w600,
            ),
          ),
          SizedBox(height: d.height(3)),
          Text(
            text,
            style: TextStyle(fontSize: d.font(14), fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

/// Inline calendar grid used inside [ReportDateRangeSheet].
class ReportCalendarGrid extends StatelessWidget {
  const ReportCalendarGrid({
    super.key,
    required this.month,
    required this.from,
    required this.to,
    required this.lastSelectable,
    required this.onTap,
  });

  final DateTime month;
  final DateTime from;
  final DateTime to;
  final DateTime lastSelectable;
  final ValueChanged<DateTime> onTap;

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final firstDay = DateTime(month.year, month.month, 1);
    final startOffset = firstDay.weekday % 7;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final cellCount = startOffset + daysInMonth;
    final rows = (cellCount / 7).ceil();
    final cellSize = d.scale(36);

    return Column(
      children: [
        for (var row = 0; row < rows; row++)
          Row(
            children: [
              for (var col = 0; col < 7; col++) ...[
                () {
                  final cellIndex = row * 7 + col;
                  final dayNum = cellIndex - startOffset + 1;
                  if (dayNum < 1 || dayNum > daysInMonth) {
                    return Expanded(child: SizedBox(height: cellSize));
                  }
                  final day = DateTime(month.year, month.month, dayNum);
                  final isFrom = _sameDay(day, from);
                  final isTo = _sameDay(day, to);
                  final inRange = day.isAfter(from) && day.isBefore(to);
                  final future = day.isAfter(lastSelectable);
                  final isEndpoint = isFrom || isTo;

                  Color? bg;
                  Color textColor = colors.textPrimary;
                  if (isEndpoint) {
                    bg = AppColors.accent;
                    textColor = AppColors.onAccent;
                  } else if (inRange) {
                    bg = AppColors.accentContainer;
                    textColor = AppColors.onAccentContainer;
                  }
                  if (future) textColor = colors.textTertiary;

                  // Expanded so each column lines up with the weekday header.
                  return Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: future ? null : () => onTap(day),
                      child: SizedBox(
                        height: cellSize,
                        child: Center(
                          child: Container(
                            width: d.scale(32),
                            height: d.scale(32),
                            alignment: Alignment.center,
                            decoration: bg == null
                                ? null
                                : BoxDecoration(
                                    color: bg,
                                    shape: BoxShape.circle,
                                  ),
                            child: Text(
                              '$dayNum',
                              style: TextStyle(
                                color: textColor,
                                fontSize: d.font(13),
                                fontWeight: isEndpoint
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }(),
              ],
            ],
          ),
      ],
    );
  }
}
