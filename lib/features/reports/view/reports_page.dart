import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/controller/auth_scope.dart';
import '../../loading/controller/quarry_repository.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/daily_report.dart';
import '../model/product_report.dart';
import '../model/report_range.dart';

/// Injectable date-range picker used in tests to avoid showing a real dialog.
typedef ReportRangePick =
    Future<(DateTime, DateTime)?> Function(
      BuildContext context,
      DateTime lastSelectableDay,
    );

/// Four-tab reports page: Profit & Loss · Sales · Payments · Expenses.
class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key, this.clock, this.rangePicker});

  final DateTime Function()? clock;
  final ReportRangePick? rangePicker;

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabs;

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

  late ReportRange _range;
  ReportRange? _customRange;

  DailyReport? _report;
  ProductReport? _products;
  String? _error;
  bool _loading = false;
  int _requestSeq = 0;
  bool _initialised = false;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialised) return;
    _initialised = true;
    _range = ReportRange.preset(ReportPreset.thisMonth, now: _now());
    _fetch(_range);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  // ── Range ────────────────────────────────────────────────────────────────

  Future<void> _openRangePicker() async {
    final istToday = ReportRange.istToday(_now());
    final last = DateTime(istToday.year, istToday.month, istToday.day);
    final pick = widget.rangePicker ?? _showRealPicker;
    final picked = await pick(context, last);
    if (!mounted || picked == null) return;
    final range = ReportRange.custom(picked.$1, picked.$2);
    final error = range.validate();
    if (error != null) {
      ToastificationHelper.showError(context, error);
      return;
    }
    setState(() {
      _customRange = range;
      _range = range;
      _report = null;
      _products = null;
    });
    _fetch(range);
  }

  Future<(DateTime, DateTime)?> _showRealPicker(
    BuildContext context,
    DateTime last,
  ) async {
    final initial = _customRange ?? _range;
    return showModalBottomSheet<(DateTime, DateTime)?>(
      context: context,
      isScrollControlled: true,
      enableDrag: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _DateRangeSheet(initial: initial, lastSelectable: last),
    );
  }

  // ── Fetch ─────────────────────────────────────────────────────────────────

  Future<Object?> _fetch(ReportRange range) async {
    final seq = ++_requestSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    final repo = RepositoryScope.read(context);
    DailyReport? daily;
    ProductReport? products;
    Object? failure;
    await Future.wait<void>([
      repo
          .fetchDailyReport(range)
          .then<void>((v) => daily = v, onError: (Object e) => failure ??= e),
      repo
          .fetchProductReport(range)
          .then<void>(
            (v) => products = v,
            onError: (Object e) => failure ??= e,
          ),
    ]);
    if (!mounted || seq != _requestSeq) return null;
    if (failure != null) {
      setState(() {
        _loading = false;
        _error = friendlyErrorMessage(failure!);
      });
      return failure;
    }
    setState(() {
      _report = daily;
      _products = products;
      _error = null;
      _loading = false;
    });
    return null;
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  String get _rangeLabel {
    final from = _range.from;
    final to = _range.to;
    return '${_padDay(from.day)} ${_months[from.month - 1]} ${from.year}'
        ' – ${_padDay(to.day)} ${_months[to.month - 1]} ${to.year}';
  }

  static String _padDay(int d) => d.toString().padLeft(2, '0');

  String get _quarryName {
    final name = AuthScope.of(context).session?.quarryName?.trim() ?? '';
    if (name.isEmpty) return '';
    // Abbreviate long quarry names: "Manjeri Crusher" → "Manjeri #1"
    // Just return the full name; the app bar trims automatically.
    return name;
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final quarry = _quarryName;

    return Scaffold(
      backgroundColor: colors.background,
      appBar: SlateAppBar(
        title: 'Reports',
        titleFontSize: 17,
        titleSpacing: 0,
        toolbarHeight: d.touchHeight(56),
        actions: [
          if (quarry.isNotEmpty)
            Center(
              child: Padding(
                padding: EdgeInsets.only(right: d.width(16)),
                child: Text(
                  quarry,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.onPrimaryMuted,
                    fontSize: d.font(12.5),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
        // The TabBar lives below the standard app bar content, attached as the
        // bottom. We build it here so it sits inside the slate surface.
        leadingWidth: d.width(56),
      ),
      // We compose the TabBar + content manually so the tab strip is part of
      // the page scaffold (not the app bar), enabling a custom look.
      body: Column(
        children: [
          // ── Tab strip ────────────────────────────────────────────────────
          Container(
            color: colors.card,
            child: TabBar(
              controller: _tabs,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              indicatorColor: AppColors.primary,
              indicatorWeight: 2.5,
              labelColor: AppColors.primary,
              unselectedLabelColor: colors.textSecondary,
              labelStyle: TextStyle(
                fontSize: d.font(13.5),
                fontWeight: FontWeight.w700,
              ),
              unselectedLabelStyle: TextStyle(
                fontSize: d.font(13.5),
                fontWeight: FontWeight.w500,
              ),
              tabs: const [
                Tab(text: 'Profit & Loss'),
                Tab(text: 'Sales'),
                Tab(text: 'Payments'),
                Tab(text: 'Expenses'),
              ],
            ),
          ),

          // ── Date range picker row ────────────────────────────────────────
          Padding(
            padding: d.insets(left: 16, top: 12, right: 16, bottom: 0),
            child: _RangePickerRow(label: _rangeLabel, onTap: _openRangePicker),
          ),

          // ── Tab content ──────────────────────────────────────────────────
          Expanded(
            child: _loading && _report == null
                ? const Center(child: CircularProgressIndicator())
                : _error != null && _report == null
                ? _ErrorBody(error: _error!, onRetry: () => _fetch(_range))
                : TabBarView(
                    controller: _tabs,
                    children: _report == null
                        ? List.generate(4, (_) => const SizedBox.shrink())
                        : [
                            _ProfitLossTab(
                              report: _report!,
                              products: _products,
                              repo: RepositoryScope.of(context),
                            ),
                            _SalesTab(
                              report: _report!,
                              products: _products,
                              repo: RepositoryScope.of(context),
                            ),
                            _PaymentsTab(report: _report!),
                            _ExpensesTab(report: _report!),
                          ],
                  ),
          ),

          // ── Export buttons ───────────────────────────────────────────────
          if (_report != null) _ExportBar(),
        ],
      ),
    );
  }
}

// ── Custom date range bottom sheet ───────────────────────────────────────────

class _DateRangeSheet extends StatefulWidget {
  const _DateRangeSheet({required this.initial, required this.lastSelectable});

  final ReportRange initial;
  final DateTime lastSelectable;

  @override
  State<_DateRangeSheet> createState() => _DateRangeSheetState();
}

class _DateRangeSheetState extends State<_DateRangeSheet> {
  late DateTime _from;
  late DateTime _to;
  late DateTime _calMonth; // month shown in the calendar
  _Tap _nextTap = _Tap.from; // which end the next day-tap sets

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

  // ── Preset helpers ───────────────────────────────────────────────────────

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

  // ── Calendar interaction ─────────────────────────────────────────────────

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

  // ── Validation ───────────────────────────────────────────────────────────

  String? get _error => ReportRange.validateDates(_from, _to);

  int get _days => _to.difference(_from).inDays + 1;

  // ── Build ────────────────────────────────────────────────────────────────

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
              padding: d.insets(left: 20, top: 14, right: 16, bottom: 0),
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
                      child: _CalendarGrid(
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

class _CalendarGrid extends StatelessWidget {
  const _CalendarGrid({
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
    // Sunday = weekday 7 in Dart → offset 0; Mon = 1 → offset 1 … Sat = 6
    final startOffset = firstDay.weekday % 7; // 0=Sun … 6=Sat
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final cellCount = startOffset + daysInMonth;
    final rows = ((cellCount) / 7).ceil();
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
                    return SizedBox(width: cellSize, height: cellSize);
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

                  return GestureDetector(
                    onTap: future ? null : () => onTap(day),
                    child: SizedBox(
                      width: cellSize,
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
                  );
                }(),
              ],
            ],
          ),
      ],
    );
  }
}

// ── Date range picker row ─────────────────────────────────────────────────────

class _RangePickerRow extends StatelessWidget {
  const _RangePickerRow({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: d.insets(left: 14, top: 12, right: 14, bottom: 12),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular(d.scale(12)),
          border: Border.all(color: colors.border),
        ),
        child: Row(
          children: [
            Icon(
              Icons.calendar_month_outlined,
              size: d.scale(18),
              color: colors.textSecondary,
            ),
            SizedBox(width: d.width(10)),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: d.font(14),
                  color: colors.textPrimary,
                ),
              ),
            ),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: d.scale(20),
              color: colors.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

// ── KPI row (3 equal outlined stat boxes) ────────────────────────────────────

class _KpiRow extends StatelessWidget {
  const _KpiRow({required this.stats});
  final List<_KpiStat> stats;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Row(
      children: [
        for (var i = 0; i < stats.length; i++) ...[
          if (i > 0) SizedBox(width: d.width(10)),
          Expanded(child: _KpiBox(stat: stats[i])),
        ],
      ],
    );
  }
}

class _KpiStat {
  const _KpiStat(this.label, this.value, {this.valueColor});
  final String label;
  final String value;
  final Color? valueColor;
}

class _KpiBox extends StatelessWidget {
  const _KpiBox({required this.stat});
  final _KpiStat stat;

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

class _TableHeader extends StatelessWidget {
  const _TableHeader({required this.cols});
  // List of (label, flex, alignment) tuples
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

class _TableRow extends StatelessWidget {
  const _TableRow({required this.cols, this.isLast = false});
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

class _BarChart extends StatelessWidget {
  const _BarChart({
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
    // Pick at most 7 evenly-spaced day labels.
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
      final rr = RRect.fromRectAndCorners(
        Rect.fromLTWH(x, top, barW, barH),
        topLeft: const Radius.circular(3),
        topRight: const Radius.circular(3),
      );
      canvas.drawRRect(rr, paint);

      // Day label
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
//
// Groups the daily rows into Mon–Sun calendar weeks, sums sales and netProfit
// per week, and renders "Wk 1" … "Wk N" bars with the last week in amber and
// a green profit trend line — matching the reference design exactly.

class _WeeklyProfitChart extends StatelessWidget {
  const _WeeklyProfitChart({required this.days});
  final List<DailyReportDay> days;

  /// Assign a 0-based week index to [d] relative to the first day's
  /// ISO-week-start (Monday). Days before the range start never appear.
  static List<({String label, double sales, double profit})> _aggregate(
    List<DailyReportDay> days,
  ) {
    if (days.isEmpty) return [];
    // Sort ascending (days come from the server ascending already, but guard).
    final sorted = [...days]..sort((a, b) => a.day.compareTo(b.day));
    // Find the Monday of the week that contains the first day.
    final first = sorted.first.day;
    final weekdayOffset = first.weekday - 1; // Mon=1 → offset 0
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
    final weeks = _aggregate(days);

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

      final paint = Paint()
        ..color = i == lastIndex ? highlightColor : barColor
        ..style = PaintingStyle.fill;
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(x, top, barW, barH),
          topLeft: const Radius.circular(4),
          topRight: const Radius.circular(4),
        ),
        paint,
      );

      // Week label below the bar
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

    // Profit trend line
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
        // dot
        canvas.drawCircle(Offset(cx, cy), 4, Paint()..color = lineColor);
        // white fill on dot
        canvas.drawCircle(Offset(cx, cy), 2, Paint()..color = Colors.white);
      }
      canvas.drawPath(path, linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _WeeklyChartPainter old) =>
      old.salesValues != salesValues || old.profitValues != profitValues;
}

// ── Payments: horizontal bar chart by mode ───────────────────────────────────

class _PaymentModeBar extends StatelessWidget {
  const _PaymentModeBar({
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

// ── Tab: Profit & Loss ────────────────────────────────────────────────────────

class _ProfitLossTab extends StatelessWidget {
  const _ProfitLossTab({
    required this.report,
    required this.products,
    required this.repo,
  });
  final DailyReport report;
  final ProductReport? products;
  final QuarryRepository repo;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final t = report.totals;
    final margin = t.totalSales > 0 ? (t.netProfit / t.totalSales * 100) : 0.0;
    final rows = products?.rows ?? [];

    return RefreshIndicator(
      onRefresh: () async {},
      child: ListView(
        padding: d.insets(left: 16, top: 14, right: 16, bottom: 16),
        children: [
          // KPI row
          _KpiRow(
            stats: [
              _KpiStat('Sales', Fmt.moneyCompact(t.totalSales)),
              _KpiStat(
                'Expenses',
                Fmt.moneyCompact(t.totalExpenses),
                valueColor: AppColors.warn,
              ),
              _KpiStat(
                'Net Profit',
                Fmt.moneyCompact(t.netProfit),
                valueColor: t.netProfit >= 0
                    ? AppColors.success
                    : AppColors.warn,
              ),
            ],
          ),
          SizedBox(height: d.height(14)),

          // Weekly Revenue & Profit chart card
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
                _WeeklyProfitChart(days: report.days),
              ],
            ),
          ),
          SizedBox(height: d.height(14)),

          // Product table
          AppOutlinedCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _TableHeader(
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
                    _TableRow(
                      isLast: i == rows.length - 1,
                      cols: [
                        (
                          _productName(repo, rows[i].productId),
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

  String _productName(QuarryRepository repo, String id) =>
      repo.productById(id)?.name ?? 'Removed product';

  String _qtyLabel(ProductReportRow row) {
    if (row.quantityUnit == 'mixed') return 'mixed';
    final unit = row.quantityUnit.isEmpty
        ? (repo.productById(row.productId)?.unit.shortLabel ?? '')
        : row.quantityUnit;
    return '${Fmt.qty(row.quantity)}${unit.isEmpty ? '' : ' $unit'}';
  }
}

// ── Tab: Sales ────────────────────────────────────────────────────────────────

class _SalesTab extends StatelessWidget {
  const _SalesTab({
    required this.report,
    required this.products,
    required this.repo,
  });
  final DailyReport report;
  final ProductReport? products;
  final QuarryRepository repo;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final t = report.totals;
    final rows = products?.rows ?? [];

    // Total dispatched quantity — sum across all product rows.
    // Resolve the short unit label from the MeasurementUnit enum so we get
    // "t" / "loads" / "cu ft" etc. instead of the raw wire name ("truckLoad").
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
      // Check whether all rows share the same unit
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

    // Last 7 days of the selected range for the chart
    final allDays = report.days;
    final chartDays = allDays.length > 7
        ? allDays.sublist(allDays.length - 7)
        : allDays;

    // Right-side badge: show first→last day of the chart window
    final chartBadge = chartDays.isEmpty
        ? ''
        : chartDays.length == 1
        ? '${chartDays.first.day.day}'
        : '${chartDays.first.day.day}–${chartDays.last.day.day} ${_monthAbbr(chartDays.last.day.month)}';

    return RefreshIndicator(
      onRefresh: () async {},
      child: ListView(
        padding: d.insets(left: 16, top: 14, right: 16, bottom: 16),
        children: [
          _KpiRow(
            stats: [
              _KpiStat('Total Sales', Fmt.moneyCompact(t.totalSales)),
              _KpiStat('Loads', t.totalLoads.toString()),
              _KpiStat(
                'Dispatched',
                dispatchedLabel,
                valueColor: AppColors.success,
              ),
            ],
          ),
          SizedBox(height: d.height(14)),

          // Daily dispatch chart — last 7 days of the range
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
                _BarChart(
                  days: chartDays,
                  valueOf: (day) => day.totalSales,
                  barColor: AppColors.primary,
                  highlightColor: AppColors.accent,
                ),
              ],
            ),
          ),
          SizedBox(height: d.height(14)),

          // Product table (data is by product; "Product" header matches data)
          AppOutlinedCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _TableHeader(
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
                    _TableRow(
                      isLast: i == rows.length - 1,
                      cols: [
                        (
                          _productName(repo, rows[i].productId),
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

  String _productName(QuarryRepository repo, String id) =>
      repo.productById(id)?.name ?? 'Removed product';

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
}

// ── Tab: Payments ─────────────────────────────────────────────────────────────

class _PaymentsTab extends StatelessWidget {
  const _PaymentsTab({required this.report});
  final DailyReport report;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final t = report.totals;
    final total = t.totalCollected;
    final recovery = t.totalSales > 0
        ? (t.totalCollected / t.totalSales * 100)
        : 0.0;

    final modes = [
      (
        'UPI / Bank Transfer',
        t.upiCollected + t.bankCollected,
        AppColors.success,
      ),
      ('Cash Counter', t.cashCollected, AppColors.accent),
      ('Cheque / NEFT', t.chequeCollected, AppColors.primary),
    ];
    final totalEntries = report.days.fold(0, (s, d) => s + d.totalLoads);

    return RefreshIndicator(
      onRefresh: () async {},
      child: ListView(
        padding: d.insets(left: 16, top: 14, right: 16, bottom: 16),
        children: [
          _KpiRow(
            stats: [
              _KpiStat(
                'Collected',
                Fmt.moneyCompact(t.totalCollected),
                valueColor: AppColors.success,
              ),
              _KpiStat(
                'Pending Due',
                Fmt.moneyCompact(t.creditOutstanding),
                valueColor: AppColors.warn,
              ),
              _KpiStat('Recovery', '${recovery.toStringAsFixed(1)}%'),
            ],
          ),
          SizedBox(height: d.height(14)),

          // Collections by mode card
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
                  _PaymentModeBar(
                    label: label,
                    amount: amount,
                    total: total,
                    color: color,
                  ),
              ],
            ),
          ),
          SizedBox(height: d.height(14)),

          // Payment mode breakdown table — same modes as the bar chart above
          AppOutlinedCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _TableHeader(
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
                    return _TableRow(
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

// ── Tab: Expenses ─────────────────────────────────────────────────────────────

class _ExpensesTab extends StatelessWidget {
  const _ExpensesTab({required this.report});
  final DailyReport report;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final t = report.totals;
    final dayCount = report.days.length;
    final dailyAvg = dayCount > 0 ? t.totalExpenses / dayCount : 0.0;
    final activeDays = report.days.where((d) => d.totalExpenses > 0).toList()
      ..sort((a, b) => b.totalExpenses.compareTo(a.totalExpenses));

    // Top expense day label for the KPI
    final topDayLabel = activeDays.isEmpty
        ? '—'
        : Fmt.dayMonth(activeDays.first.day);

    return RefreshIndicator(
      onRefresh: () async {},
      child: ListView(
        padding: d.insets(left: 16, top: 14, right: 16, bottom: 16),
        children: [
          _KpiRow(
            stats: [
              _KpiStat(
                'Total Spent',
                Fmt.moneyCompact(t.totalExpenses),
                valueColor: AppColors.warn,
              ),
              _KpiStat('Top Day', topDayLabel),
              _KpiStat('Daily Avg', Fmt.moneyCompact(dailyAvg)),
            ],
          ),
          SizedBox(height: d.height(14)),

          // "By Category" donut card — built from day-level expense proportions
          AppOutlinedCard(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Donut chart
                SizedBox(
                  width: d.scale(110),
                  height: d.scale(110),
                  child: _ExpenseDonutChart(
                    days: activeDays,
                    total: t.totalExpenses,
                  ),
                ),
                SizedBox(width: d.width(16)),
                // Legend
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

          // Day expense table — highest-expense days first
          AppOutlinedCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _TableHeader(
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
                    _TableRow(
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

  static const _donutColors = [
    AppColors.warn,
    AppColors.warning,
    AppColors.accent,
    AppColors.primary,
    AppColors.info,
    AppColors.success,
  ];
}

// ── Expense donut chart ───────────────────────────────────────────────────────

class _ExpenseDonutChart extends StatelessWidget {
  const _ExpenseDonutChart({required this.days, required this.total});
  final List<DailyReportDay> days; // sorted highest first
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
  static const double _gap = 0.03; // radians gap between slices

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final radius = (size.shortestSide / 2) - _stroke / 2;
    const startOffset = -math.pi / 2; // top

    // Track ring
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

    // Merge days beyond top-5 into an "other" bucket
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

// ── Error body ────────────────────────────────────────────────────────────────

class _ErrorBody extends StatelessWidget {
  const _ErrorBody({required this.error, required this.onRetry});
  final String error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: EmptyState(
      icon: Icons.error_outline,
      title: 'Could not load',
      message: error,
      action: ElevatedButton(onPressed: onRetry, child: const Text('Retry')),
    ),
  );
}

// ── Export bar ────────────────────────────────────────────────────────────────

class _ExportBar extends StatelessWidget {
  const _ExportBar();

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: colors.background,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: SafeArea(
        minimum: d.insets(left: 16, top: 12, right: 16, bottom: 12),
        child: Row(
          children: [
            Expanded(
              child: SizedBox(
                height: d.touchHeight(48),
                child: OutlinedButton.icon(
                  onPressed: () {},
                  icon: Icon(Icons.picture_as_pdf_outlined, size: d.scale(18)),
                  label: const Text('Export PDF'),
                  style: OutlinedButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(d.scale(12)),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(width: d.width(12)),
            Expanded(
              child: SizedBox(
                height: d.touchHeight(48),
                child: ElevatedButton.icon(
                  onPressed: () {},
                  icon: Icon(Icons.table_chart_outlined, size: d.scale(18)),
                  label: const Text('Export Excel'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: AppColors.onAccent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(d.scale(12)),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
