import 'package:flutter/material.dart';

import '../../features/activity_log/widgets/activity_log_sheets.dart';
import '../../features/reports/widgets/report_date_range_sheet.dart'
    show ReportCalendarGrid;
import '../apptheme/apptheme.dart';
import '../utils/dimensions.dart';
import '../utils/formatters.dart';

/// First day any date picker offers.
final DateTime _firstPickable = DateTime(2020);

DateTime _dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Bottom-sheet replacement for `showDatePicker`, in the same style as the
/// Activity Log "Select Date" sheet. Returns the chosen day (midnight), or
/// null when cancelled.
Future<DateTime?> showSingleDateSheet(
  BuildContext context, {
  required DateTime initial,
  required DateTime today,
  DateTime? lastSelectable,
  String title = 'Select Date',
}) => showActivitySheet<DateTime>(
  context,
  builder: (_) => _DateSheet(
    title: title,
    today: _dayOnly(today),
    last: _dayOnly(lastSelectable ?? today),
    initialFrom: _dayOnly(initial),
    initialTo: _dayOnly(initial),
    range: false,
  ),
);

/// Bottom-sheet replacement for `showDateRangePicker`. Returns the chosen
/// range (midnight days), or null when cancelled.
Future<DateTimeRange?> showDateRangeSheet(
  BuildContext context, {
  required DateTimeRange initial,
  required DateTime today,
  String title = 'Select Date Range',
}) async {
  final picked = await showActivitySheet<DateTimeRange>(
    context,
    builder: (_) => _DateSheet(
      title: title,
      today: _dayOnly(today),
      last: _dayOnly(today),
      initialFrom: _dayOnly(initial.start),
      initialTo: _dayOnly(initial.end),
      range: true,
    ),
  );
  return picked;
}

enum _Preset { today, yesterday, last7Days, thisMonth }

class _DateSheet extends StatefulWidget {
  const _DateSheet({
    required this.title,
    required this.today,
    required this.last,
    required this.initialFrom,
    required this.initialTo,
    required this.range,
  });

  final String title;
  final DateTime today;

  /// Latest day that can be picked.
  final DateTime last;
  final DateTime initialFrom;
  final DateTime initialTo;
  final bool range;

  @override
  State<_DateSheet> createState() => _DateSheetState();
}

class _DateSheetState extends State<_DateSheet> {
  late DateTime _from = widget.initialFrom;
  late DateTime _to = widget.initialTo;
  late DateTime _month = DateTime(_to.year, _to.month);

  /// After the first tap of a range, the next tap sets the other end.
  bool _extending = false;

  List<_Preset> get _presets => widget.range
      ? const [_Preset.today, _Preset.last7Days, _Preset.thisMonth]
      : const [_Preset.today, _Preset.yesterday];

  static String _label(_Preset p) => switch (p) {
    _Preset.today => 'Today',
    _Preset.yesterday => 'Yesterday',
    _Preset.last7Days => 'Last 7 Days',
    _Preset.thisMonth => 'This Month',
  };

  (DateTime, DateTime) _presetDays(_Preset p) {
    final today = widget.today;
    return switch (p) {
      _Preset.today => (today, today),
      _Preset.yesterday => (
        today.subtract(const Duration(days: 1)),
        today.subtract(const Duration(days: 1)),
      ),
      _Preset.last7Days => (today.subtract(const Duration(days: 6)), today),
      _Preset.thisMonth => (DateTime(today.year, today.month, 1), today),
    };
  }

  bool _isActive(_Preset p) {
    final (from, to) = _presetDays(p);
    return from == _from && to == _to;
  }

  void _set(DateTime from, DateTime to) => setState(() {
    _from = from;
    _to = to;
    _extending = false;
    _month = DateTime(to.year, to.month);
  });

  void _tapDay(DateTime day) => setState(() {
    if (!widget.range) {
      _from = _to = day;
      return;
    }
    if (_extending) {
      if (day.isBefore(_from)) {
        _to = _from;
        _from = day;
      } else {
        _to = day;
      }
      _extending = false;
    } else {
      _from = _to = day;
      _extending = true;
    }
  });

  bool get _canGoBack => DateTime(
    _month.year,
    _month.month,
  ).isAfter(DateTime(_firstPickable.year, _firstPickable.month));

  bool get _canGoNext =>
      !DateTime(_month.year, _month.month + 1).isAfter(widget.last);

  void _shiftMonth(int by) =>
      setState(() => _month = DateTime(_month.year, _month.month + by));

  String get _actionLabel {
    if (!widget.range) return 'Apply (${Fmt.date(_from)})';
    final days = _to.difference(_from).inDays + 1;
    return 'Apply ($days ${days == 1 ? 'day' : 'days'})';
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;

    return ActivitySheetFrame(
      title: widget.title,
      onReset: () => _set(widget.initialFrom, widget.initialTo),
      actionLabel: _actionLabel,
      onAction: () => Navigator.pop(
        context,
        widget.range ? DateTimeRange(start: _from, end: _to) : _from,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: d.width(8),
            runSpacing: d.height(8),
            children: [
              for (final preset in _presets)
                ActivityChoicePill(
                  label: _label(preset),
                  selected: _isActive(preset),
                  onTap: () {
                    final (from, to) = _presetDays(preset);
                    _set(from, to);
                  },
                ),
            ],
          ),
          if (widget.range) ...[
            SizedBox(height: d.height(14)),
            Row(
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
          ],
          SizedBox(height: d.height(16)),
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: colors.border),
              borderRadius: BorderRadius.circular(AppRadii.md),
            ),
            child: Column(
              children: [
                Padding(
                  padding: d.insets(left: 12, top: 12, right: 12, bottom: 10),
                  child: Row(
                    children: [
                      _MonthArrow(
                        icon: Icons.chevron_left,
                        onTap: _canGoBack ? () => _shiftMonth(-1) : null,
                      ),
                      Expanded(
                        child: Center(
                          child: Text(
                            Fmt.monthYear(_month),
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: d.font(15),
                            ),
                          ),
                        ),
                      ),
                      _MonthArrow(
                        icon: Icons.chevron_right,
                        onTap: _canGoNext ? () => _shiftMonth(1) : null,
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: d.insets(left: 8, right: 8, bottom: 6),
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
                                fontSize: d.font(11.5),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: d.insets(left: 8, right: 8, bottom: 10),
                  child: ReportCalendarGrid(
                    month: _month,
                    from: _from,
                    to: _to,
                    lastSelectable: widget.last,
                    onTap: _tapDay,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MonthArrow extends StatelessWidget {
  const _MonthArrow({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return InkResponse(
      radius: d.scale(18),
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.all(d.scale(4)),
        child: Icon(
          icon,
          size: d.scale(20),
          color: onTap == null ? colors.textTertiary : colors.textPrimary,
        ),
      ),
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({required this.label, required this.date});

  final String label;
  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return Container(
      padding: d.insets(left: 14, top: 10, right: 14, bottom: 10),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(AppRadii.md),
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
            Fmt.date(date),
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: d.font(14),
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
