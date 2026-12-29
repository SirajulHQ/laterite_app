import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/quarry_time.dart';
import '../../reports/widgets/report_date_range_sheet.dart'
    show ReportCalendarGrid;
import '../model/activity_log_filters.dart';

/// Opens an Activity Log bottom sheet: card surface, 24px top corners.
Future<T?> showActivitySheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: context.colors.card,
  barrierColor: Colors.black54,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.xl)),
  ),
  clipBehavior: Clip.antiAlias,
  builder: builder,
);

// ── Pills ─────────────────────────────────────────────────────────────────────

/// Filter-row pill: a label with a chevron (or [trailingIcon]). [dark] gives
/// the filled slate style of the leading "All Users" pill in the reference.
class ActivityFilterPill extends StatelessWidget {
  const ActivityFilterPill({
    super.key,
    required this.label,
    required this.onTap,
    this.dark = false,
    this.trailingIcon = Icons.keyboard_arrow_down_rounded,
  });

  final String label;
  final VoidCallback onTap;
  final bool dark;
  final IconData trailingIcon;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final fg = dark ? Colors.white : colors.textPrimary;
    return Material(
      color: dark ? AppColors.primary : colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.full),
        side: BorderSide(color: dark ? AppColors.primary : colors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.full),
        onTap: onTap,
        child: Padding(
          padding: d.insets(left: 14, top: 10, right: 12, bottom: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: d.font(13),
                  fontWeight: FontWeight.w600,
                ),
              ),
              SizedBox(width: d.width(6)),
              Icon(
                trailingIcon,
                size: d.scale(
                  trailingIcon == Icons.keyboard_arrow_down_rounded ? 18 : 15,
                ),
                color: fg,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A choice pill inside a sheet: slate when selected, outlined otherwise.
class ActivityChoicePill extends StatelessWidget {
  const ActivityChoicePill({
    super.key,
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
    return Material(
      color: selected ? AppColors.primary : colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.full),
        side: BorderSide(color: selected ? AppColors.primary : colors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.full),
        onTap: onTap,
        child: Padding(
          padding: d.insets(left: 14, top: 11, right: 14, bottom: 11),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.white : colors.textPrimary,
              fontSize: d.font(13),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

// ── Sheet frame ───────────────────────────────────────────────────────────────

/// Handle, "Title · Reset · ×" header, scrollable body and a Cancel / amber
/// action footer, as in both Activity Log sheet references.
class ActivitySheetFrame extends StatelessWidget {
  const ActivitySheetFrame({
    super.key,
    required this.title,
    required this.onReset,
    required this.body,
    required this.actionLabel,
    required this.onAction,
  });

  final String title;
  final VoidCallback onReset;
  final Widget body;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.md),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.9,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(height: d.height(10)),
          Container(
            width: d.width(40),
            height: d.height(4),
            decoration: BoxDecoration(
              color: colors.border,
              borderRadius: BorderRadius.circular(AppRadii.full),
            ),
          ),
          Padding(
            padding: d.insets(left: 16, top: 10, right: 6, bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: d.font(18),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onReset,
                  child: Text(
                    'Reset',
                    style: TextStyle(
                      color: AppColors.warn,
                      fontSize: d.font(14),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close_rounded, color: colors.textPrimary),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: SingleChildScrollView(
              padding: d.insets(left: 16, top: 16, right: 16, bottom: 16),
              child: body,
            ),
          ),
          const Divider(height: 1),
          SafeArea(
            top: false,
            minimum: d.insets(left: 16, top: 12, right: 16, bottom: 12),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: d.touchHeight(48),
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.textPrimary,
                        side: BorderSide(color: colors.textPrimary),
                        shape: shape,
                      ),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
                SizedBox(width: d.width(10)),
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: d.touchHeight(48),
                    child: ElevatedButton(
                      onPressed: onAction,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.accent,
                        foregroundColor: AppColors.onAccent,
                        elevation: 0,
                        shape: shape,
                      ),
                      child: Text(
                        actionLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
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

// ── Select Date sheet ─────────────────────────────────────────────────────────

/// Opens "Select Date". Returns a record holding the chosen range (null for
/// All Dates), or null when cancelled.
Future<({ActivityDateRange? dates})?> showActivityDateSheet(
  BuildContext context, {
  required ActivityDateRange? initial,
  DateTime? now,
}) => showActivitySheet<({ActivityDateRange? dates})>(
  context,
  builder: (_) =>
      _ActivityDateSheet(initial: initial, today: QuarryTime.today(now)),
);

enum _DatePreset { today, yesterday, last7Days, allDates }

class _ActivityDateSheet extends StatefulWidget {
  const _ActivityDateSheet({required this.initial, required this.today});

  final ActivityDateRange? initial;
  final DateTime today;

  @override
  State<_ActivityDateSheet> createState() => _ActivityDateSheetState();
}

class _ActivityDateSheetState extends State<_ActivityDateSheet> {
  ActivityDateRange? _dates;
  late DateTime _month;

  /// After a single-day tap, the next tap extends it into a range.
  bool _extending = false;

  DateTime get _today => widget.today;

  @override
  void initState() {
    super.initState();
    _dates = widget.initial;
    final anchor = _dates?.to ?? _today;
    _month = DateTime(anchor.year, anchor.month);
  }

  _DatePreset? get _preset {
    final dates = _dates;
    if (dates == null) return _DatePreset.allDates;
    final yesterday = _today.subtract(const Duration(days: 1));
    if (dates == ActivityDateRange.day(_today)) return _DatePreset.today;
    if (dates == ActivityDateRange.day(yesterday)) return _DatePreset.yesterday;
    if (dates ==
        ActivityDateRange(_today.subtract(const Duration(days: 6)), _today)) {
      return _DatePreset.last7Days;
    }
    return null;
  }

  void _applyPreset(_DatePreset preset) => setState(() {
    _extending = false;
    _dates = switch (preset) {
      _DatePreset.today => ActivityDateRange.day(_today),
      _DatePreset.yesterday => ActivityDateRange.day(
        _today.subtract(const Duration(days: 1)),
      ),
      _DatePreset.last7Days => ActivityDateRange(
        _today.subtract(const Duration(days: 6)),
        _today,
      ),
      _DatePreset.allDates => null,
    };
    final anchor = _dates?.to ?? _today;
    _month = DateTime(anchor.year, anchor.month);
  });

  void _tapDay(DateTime day) => setState(() {
    final current = _dates;
    if (_extending && current != null && current.isSingleDay) {
      _dates = day.isBefore(current.from)
          ? ActivityDateRange(day, current.from)
          : ActivityDateRange(current.from, day);
      _extending = false;
    } else {
      _dates = ActivityDateRange.day(day);
      _extending = true;
    }
  });

  bool get _canGoNext =>
      !DateTime(_month.year, _month.month + 1).isAfter(_today);

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final dates = _dates;
    final preset = _preset;

    return ActivitySheetFrame(
      title: 'Select Date',
      onReset: () => _applyPreset(_DatePreset.allDates),
      actionLabel: 'Apply (${dates?.label ?? 'All Dates'})',
      onAction: () => Navigator.pop(context, (dates: dates)),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: d.width(8),
            runSpacing: d.height(8),
            children: [
              for (final (value, label) in const [
                (_DatePreset.today, 'Today'),
                (_DatePreset.yesterday, 'Yesterday'),
                (_DatePreset.last7Days, 'Last 7 Days'),
                (_DatePreset.allDates, 'All Dates'),
              ])
                ActivityChoicePill(
                  label: label,
                  selected: preset == value,
                  onTap: () => _applyPreset(value),
                ),
            ],
          ),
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
                        onTap: () => setState(
                          () =>
                              _month = DateTime(_month.year, _month.month - 1),
                        ),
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
                        onTap: _canGoNext
                            ? () => setState(
                                () => _month = DateTime(
                                  _month.year,
                                  _month.month + 1,
                                ),
                              )
                            : null,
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
                    // No highlight for All Dates: a range outside any month.
                    from: dates?.from ?? DateTime(1900),
                    to: dates?.to ?? DateTime(1900),
                    lastSelectable: _today,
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

// ── Filter Activity Log sheet ─────────────────────────────────────────────────

/// Opens "Filter Activity Log" for staff, entity type and action. The date
/// stays as it is. Returns the new filters, or null when cancelled.
Future<ActivityLogFilters?> showActivityFilterSheet(
  BuildContext context, {
  required ActivityLogFilters initial,
  required Map<String, String> staff,
}) => showActivitySheet<ActivityLogFilters>(
  context,
  builder: (_) => _ActivityFilterSheet(initial: initial, staff: staff),
);

class _ActivityFilterSheet extends StatefulWidget {
  const _ActivityFilterSheet({required this.initial, required this.staff});

  final ActivityLogFilters initial;

  /// Actor id → name for everyone seen in the log so far.
  final Map<String, String> staff;

  @override
  State<_ActivityFilterSheet> createState() => _ActivityFilterSheetState();
}

class _ActivityFilterSheetState extends State<_ActivityFilterSheet> {
  late ActivityLogFilters _draft = widget.initial;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return ActivitySheetFrame(
      title: 'Filter Activity Log',
      onReset: () => setState(
        () => _draft = ActivityLogFilters(dates: widget.initial.dates),
      ),
      actionLabel: 'Apply Filters',
      onAction: () => Navigator.pop(context, _draft),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionLabel('Staff Member'),
          Wrap(
            spacing: d.width(8),
            runSpacing: d.height(8),
            children: [
              ActivityChoicePill(
                label: 'All Users',
                selected: _draft.actorId == null,
                onTap: () => setState(
                  () => _draft = _draft.copyWith(actorId: () => null),
                ),
              ),
              for (final e in widget.staff.entries)
                ActivityChoicePill(
                  label: e.value,
                  selected: _draft.actorId == e.key,
                  onTap: () => setState(
                    () => _draft = _draft.copyWith(actorId: () => e.key),
                  ),
                ),
            ],
          ),
          SizedBox(height: d.height(18)),
          const _SectionLabel('Entity Type'),
          Wrap(
            spacing: d.width(8),
            runSpacing: d.height(8),
            children: [
              for (final entity in ActivityEntity.values)
                ActivityChoicePill(
                  label: entity.label,
                  selected: _draft.entity == entity,
                  onTap: () =>
                      setState(() => _draft = _draft.copyWith(entity: entity)),
                ),
            ],
          ),
          SizedBox(height: d.height(18)),
          const _SectionLabel('Action'),
          Row(
            children: [
              for (final (i, action)
                  in ActivityActionFilter.values.indexed) ...[
                if (i > 0) SizedBox(width: d.width(6)),
                Expanded(
                  child: _SegmentBox(
                    label: action.label,
                    selected: _draft.action == action,
                    onTap: () => setState(
                      () => _draft = _draft.copyWith(action: action),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Padding(
      padding: EdgeInsets.only(bottom: d.height(10)),
      child: Text(
        text,
        style: TextStyle(
          color: AppColors.textMuted,
          fontSize: d.font(13),
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// One cell of the Action segmented row: a rounded box, slate when selected.
class _SegmentBox extends StatelessWidget {
  const _SegmentBox({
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
    final radius = BorderRadius.circular(AppRadii.sm);
    return Material(
      color: selected ? AppColors.primary : colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: selected ? AppColors.primary : colors.border),
      ),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: SizedBox(
          height: d.touchHeight(46),
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: selected ? Colors.white : colors.textPrimary,
                fontSize: d.font(13),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
