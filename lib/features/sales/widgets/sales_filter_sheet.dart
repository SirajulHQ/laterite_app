import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../products/model/product.dart';
import '../model/loads_filters.dart';

/// Counts the loads a set of filters would show, or null when unknown.
typedef LoadsCounter = Future<int?> Function(LoadsFilters filters);

/// Opens the Sales History "Date & Filters" sheet.
///
/// Resolves to the filters to apply, or null when the sheet is closed
/// without applying.
Future<LoadsFilters?> showSalesFilterSheet(
  BuildContext context, {
  required LoadsFilters current,
  required List<Product> products,
  required LoadsCounter countMatching,
  String? quarryLabel,
}) {
  return showModalBottomSheet<LoadsFilters>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.colors.card,
    builder: (_) => SalesFilterSheet(
      current: current,
      products: products,
      countMatching: countMatching,
      quarryLabel: quarryLabel,
    ),
  );
}

/// The Sales History "Date & Filters" bottom sheet: date presets, a From/To
/// pair over an inline calendar, payment status, product and quarry site.
///
/// The Apply button shows how many loads the draft would match, read from the
/// server's exact summary (debounced, newest answer wins).
class SalesFilterSheet extends StatefulWidget {
  const SalesFilterSheet({
    super.key,
    required this.current,
    required this.products,
    required this.countMatching,
    this.quarryLabel,
    this.now,
  });

  /// The filters applied when the sheet opened. Hidden page-owned state
  /// (search and any legacy customer id) is preserved when visible controls
  /// are cleared.
  final LoadsFilters current;
  final List<Product> products;
  final LoadsCounter countMatching;

  /// The signed-in quarry ("Name · Address"). The session can only read its
  /// own quarry, so this is the one site; null hides the section.
  final String? quarryLabel;

  /// Clock for tests. Defaults to [DateTime.now].
  final DateTime Function()? now;

  @override
  State<SalesFilterSheet> createState() => _SalesFilterSheetState();
}

class _SalesFilterSheetState extends State<SalesFilterSheet> {
  static const _countDebounce = Duration(milliseconds: 250);

  late LoadsFilters _draft;

  /// The preset chip that is lit. Tracked separately from the range so that a
  /// tapped preset stays lit even when another preset covers the same days.
  LoadsDatePreset? _preset;

  /// Whether the next calendar tap moves the end (true) or the start.
  bool _editingEnd = false;

  /// First day of the month the calendar shows.
  late DateTime _month;

  int? _count;
  int _countSeq = 0;
  Timer? _countTimer;

  DateTime get _now => (widget.now ?? DateTime.now)();

  bool get _isCustom => _draft.dateRange != null && _preset == null;

  @override
  void initState() {
    super.initState();
    _restore(widget.current);
    _recount();
  }

  @override
  void dispose() {
    _countTimer?.cancel();
    super.dispose();
  }

  static DateTime _monthOf(DateTime value) => DateTime(value.year, value.month);

  void _restore(LoadsFilters filters) {
    _draft = filters;
    _preset = LoadsDateRanges.presetOf(filters.dateRange, _now);
    _editingEnd = false;
    _month = _monthOf(filters.dateRange?.end ?? LoadsDateRanges.todayOf(_now));
  }

  /// Applies [change] to the sheet state and, if the draft filters changed,
  /// schedules a fresh count.
  void _edit(VoidCallback change) {
    final before = _draft;
    setState(change);
    if (_draft == before) return;

    // Invalidate an in-flight answer immediately, before the debounce expires.
    // Otherwise an older result can briefly label the new draft with its count.
    _countSeq++;
    setState(() => _count = null);
    _countTimer?.cancel();
    _countTimer = Timer(_countDebounce, _recount);
  }

  Future<void> _recount() async {
    final seq = ++_countSeq;
    final requested = _draft;
    int? count;
    try {
      count = await widget.countMatching(requested);
    } catch (_) {
      count = null;
    }
    if (!mounted || seq != _countSeq || requested != _draft) return;
    setState(() => _count = count);
  }

  void _choosePreset(LoadsDatePreset preset) => _edit(() {
    if (_preset == preset) {
      _preset = null;
      _draft = _draft.copyWith(clearDateRange: true);
      return;
    }
    final range = LoadsDateRanges.rangeFor(preset, _now);
    _preset = preset;
    _draft = _draft.copyWith(dateRange: range);
    _month = _monthOf(range.end);
    _editingEnd = false;
  });

  void _tapCustom() => _edit(() {
    if (_isCustom) _draft = _draft.copyWith(clearDateRange: true);
    _editingEnd = false;
  });

  void _pickDay(DateTime day) => _edit(() {
    final range = LoadsDateRanges.pick(
      _draft.dateRange,
      day,
      editingEnd: _editingEnd,
    );
    _draft = _draft.copyWith(dateRange: range);
    _preset = LoadsDateRanges.presetOf(range, _now);
    _editingEnd = !_editingEnd;
  });

  /// Clears every control visible in this sheet while preserving hidden page
  /// state (search and any legacy customer filter). Apply commits the change;
  /// Close still discards it.
  void _clearVisible() => _edit(() {
    _draft = LoadsFilters(
      customerId: _draft.customerId,
      searchQuery: _draft.searchQuery,
    );
    _preset = null;
    _editingEnd = false;
    _month = _monthOf(LoadsDateRanges.todayOf(_now));
  });

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _handle(context),
          _header(context),
          Divider(height: 1, thickness: 1, color: context.colors.border),
          Flexible(
            child: SingleChildScrollView(
              padding: dimensions.insets(
                left: 16,
                top: 18,
                right: 16,
                bottom: 18,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionLabel(context, 'Date Range'),
                  SizedBox(height: dimensions.height(10)),
                  _datePresets(context),
                  SizedBox(height: dimensions.height(12)),
                  _dateBoxes(context),
                  SizedBox(height: dimensions.height(9)),
                  _calendar(context),
                  SizedBox(height: dimensions.height(18)),
                  _sectionLabel(context, 'Payment Status'),
                  SizedBox(height: dimensions.height(10)),
                  _statusPills(context),
                  SizedBox(height: dimensions.height(18)),
                  _sectionLabel(context, 'Product'),
                  SizedBox(height: dimensions.height(10)),
                  _productPills(context),
                  if (_quarryLabel != null) ...[
                    SizedBox(height: dimensions.height(18)),
                    _sectionLabel(context, 'Quarry Site'),
                    SizedBox(height: dimensions.height(10)),
                    _quarrySite(context, _quarryLabel!),
                  ],
                ],
              ),
            ),
          ),
          _footer(context),
        ],
      ),
    );
  }

  String? get _quarryLabel {
    final label = widget.quarryLabel?.trim() ?? '';
    return label.isEmpty ? null : label;
  }

  // ── Header ──────────────────────────────────────────────────────────────

  Widget _handle(BuildContext context) {
    final dimensions = context.dimensions;
    return Center(
      child: Container(
        margin: EdgeInsets.only(top: dimensions.height(12)),
        width: dimensions.width(40),
        height: 4,
        decoration: BoxDecoration(
          color: context.colors.border,
          borderRadius: BorderRadius.circular(AppRadii.full),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Padding(
      padding: dimensions.insets(left: 16, top: 6, right: 6, bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Date & Filters',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: dimensions.font(18),
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          TextButton(
            key: const ValueKey('sales-filter-reset'),
            onPressed: _clearVisible,
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: Text(
              'Reset',
              style: TextStyle(
                fontSize: dimensions.font(14),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('sales-filter-close'),
            tooltip: 'Close',
            onPressed: () => Navigator.pop(context),
            icon: Icon(
              Icons.close_rounded,
              size: dimensions.scale(24),
              color: colors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(BuildContext context, String label) {
    final dimensions = context.dimensions;
    return Text(
      label,
      style: TextStyle(
        color: context.colors.textPrimary,
        fontSize: dimensions.font(14.5),
        fontWeight: FontWeight.w700,
      ),
    );
  }

  // ── Date range ──────────────────────────────────────────────────────────

  /// The four date pills stay on one horizontal row. Compact phones can scroll
  /// it rather than shrinking text or reducing the 48 px touch targets.
  Widget _datePresets(BuildContext context) {
    final dimensions = context.dimensions;
    final range = _draft.dateRange;
    final gap = SizedBox(width: dimensions.width(8));
    final pills = <Widget>[
      _Pill(
        key: const ValueKey('sales-filter-date-today'),
        label: 'Today',
        selected: _preset == LoadsDatePreset.today,
        onTap: () => _choosePreset(LoadsDatePreset.today),
      ),
      _Pill(
        key: const ValueKey('sales-filter-date-custom'),
        label: _isCustom ? LoadsDateRanges.compactLabel(range!) : 'Custom',
        selected: _isCustom,
        onTap: _tapCustom,
      ),
      _Pill(
        key: const ValueKey('sales-filter-date-week'),
        label: 'This Week',
        selected: _preset == LoadsDatePreset.thisWeek,
        onTap: () => _choosePreset(LoadsDatePreset.thisWeek),
      ),
      _Pill(
        key: const ValueKey('sales-filter-date-month'),
        label: 'This Month',
        selected: _preset == LoadsDatePreset.thisMonth,
        onTap: () => _choosePreset(LoadsDatePreset.thisMonth),
      ),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < pills.length; i++) ...[if (i > 0) gap, pills[i]],
        ],
      ),
    );
  }

  Widget _dateBoxes(BuildContext context) {
    final dimensions = context.dimensions;
    final range = _draft.dateRange;
    return Row(
      children: [
        Expanded(
          child: _DateBox(
            key: const ValueKey('sales-filter-from'),
            label: 'From Date',
            value: range?.start,
            active: !_editingEnd,
            onTap: () => setState(() => _editingEnd = false),
          ),
        ),
        SizedBox(width: dimensions.width(9)),
        Expanded(
          child: _DateBox(
            key: const ValueKey('sales-filter-to'),
            label: 'To Date',
            value: range?.end,
            active: _editingEnd,
            onTap: () => setState(() => _editingEnd = true),
          ),
        ),
      ],
    );
  }

  Widget _calendar(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final now = _now;
    final canGoBack = _month.isAfter(_monthOf(LoadsDateRanges.firstDay));
    final canGoForward = _month.isBefore(
      _monthOf(LoadsDateRanges.todayOf(now)),
    );
    final weeks = LoadsDateRanges.weeksOf(_month, now);
    const weekdays = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];

    return Container(
      key: const ValueKey('sales-filter-calendar'),
      padding: dimensions.insets(left: 8, top: 4, right: 8, bottom: 8),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(dimensions.scale(10)),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        children: [
          Row(
            children: [
              _monthButton(
                context,
                key: const ValueKey('sales-calendar-prev'),
                tooltip: 'Previous month',
                icon: Icons.chevron_left_rounded,
                onPressed: canGoBack
                    ? () => setState(
                        () => _month = DateTime(_month.year, _month.month - 1),
                      )
                    : null,
              ),
              Expanded(
                child: Text(
                  Fmt.monthYear(_month),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: dimensions.font(16),
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              _monthButton(
                context,
                key: const ValueKey('sales-calendar-next'),
                tooltip: 'Next month',
                icon: Icons.chevron_right_rounded,
                onPressed: canGoForward
                    ? () => setState(
                        () => _month = DateTime(_month.year, _month.month + 1),
                      )
                    : null,
              ),
            ],
          ),
          SizedBox(height: dimensions.height(4)),
          Row(
            children: [
              for (final weekday in weekdays)
                Expanded(
                  child: Text(
                    weekday,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: dimensions.font(11),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(height: dimensions.height(6)),
          for (final week in weeks) _weekRow(context, week),
        ],
      ),
    );
  }

  Widget _monthButton(
    BuildContext context, {
    required Key key,
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
  }) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return IconButton(
      key: key,
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: dimensions.scale(24)),
      color: colors.textPrimary,
      disabledColor: colors.textTertiary.withValues(alpha: 0.4),
    );
  }

  bool _inRange(DateTime day) {
    final range = _draft.dateRange;
    return range != null &&
        !day.isBefore(LoadsDateRanges.dayOf(range.start)) &&
        !day.isAfter(LoadsDateRanges.dayOf(range.end));
  }

  /// One calendar row. The selected range is painted as a single amber band
  /// behind the numbers, so adjacent days join without a seam. It is rounded
  /// at the range's ends and where it breaks at a week or month edge.
  Widget _weekRow(BuildContext context, List<DateTime?> week) {
    final dimensions = context.dimensions;
    final cellHeight = dimensions.touchHeight(48);
    final range = _draft.dateRange;

    final inRangeColumns = [
      for (var column = 0; column < 7; column++)
        if (week[column] != null && _inRange(week[column]!)) column,
    ];

    Widget? band;
    if (range != null && inRangeColumns.isNotEmpty) {
      final first = inRangeColumns.first;
      final last = inRangeColumns.last;
      final firstDay = week[first]!;
      final lastDay = week[last]!;
      final radius = Radius.circular(dimensions.height(15));
      final roundLeft =
          LoadsDateRanges.sameDay(firstDay, range.start) ||
          first == 0 ||
          firstDay.day == 1;
      final roundRight =
          LoadsDateRanges.sameDay(lastDay, range.end) ||
          last == 6 ||
          lastDay.day == DateTime(lastDay.year, lastDay.month + 1, 0).day;
      band = LayoutBuilder(
        builder: (context, constraints) {
          final cellWidth = constraints.maxWidth / 7;
          return Padding(
            padding: EdgeInsets.only(
              left: cellWidth * first,
              right: cellWidth * (6 - last),
            ),
            child: Center(
              child: Container(
                key: const ValueKey('sales-calendar-band'),
                height: dimensions.height(30, minScale: 0.9),
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  borderRadius: BorderRadius.horizontal(
                    left: roundLeft ? radius : Radius.zero,
                    right: roundRight ? radius : Radius.zero,
                  ),
                ),
              ),
            ),
          );
        },
      );
    }

    return SizedBox(
      height: cellHeight,
      child: Stack(
        children: [
          ?band,
          Row(
            children: [
              for (final day in week)
                Expanded(child: _dayCell(context, day, cellHeight)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _dayCell(BuildContext context, DateTime? day, double cellHeight) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    if (day == null) return SizedBox(height: cellHeight);

    final selectable = LoadsDateRanges.isSelectable(day, _now);
    final inRange = _inRange(day);

    return Semantics(
      label: '${Fmt.date(day)}${inRange ? ', selected' : ''}',
      button: selectable,
      enabled: selectable,
      selected: inRange,
      child: InkWell(
        key: ValueKey('sales-calendar-day-${_isoDay(day)}'),
        onTap: selectable ? () => _pickDay(day) : null,
        child: SizedBox(
          height: cellHeight,
          child: Center(
            child: ExcludeSemantics(
              child: Text(
                '${day.day}',
                style: TextStyle(
                  color: inRange
                      ? AppColors.onAccent
                      : selectable
                      ? colors.textPrimary
                      : colors.textTertiary.withValues(alpha: 0.5),
                  fontSize: dimensions.font(13.5),
                  fontWeight: inRange ? FontWeight.w800 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _isoDay(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  // ── Status, product, quarry ─────────────────────────────────────────────

  Widget _statusPills(BuildContext context) {
    final dimensions = context.dimensions;
    final status = _draft.paymentStatus;
    return Wrap(
      spacing: dimensions.width(8),
      runSpacing: dimensions.height(9),
      children: [
        _Pill(
          key: const ValueKey('sales-filter-status-all'),
          label: 'All Status',
          selected: status == null,
          onTap: () => _edit(() => _draft = _draft.copyWith(clearStatus: true)),
        ),
        for (final (value, label) in const [
          (PaymentStatus.paid, 'Paid'),
          (PaymentStatus.partial, 'Partial'),
          (PaymentStatus.credit, 'Due'),
        ])
          _Pill(
            key: ValueKey('sales-filter-status-${value.name}'),
            label: label,
            selected: status == value,
            onTap: () =>
                _edit(() => _draft = _draft.copyWith(paymentStatus: value)),
          ),
      ],
    );
  }

  Widget _productPills(BuildContext context) {
    final dimensions = context.dimensions;
    final productId = _draft.productId;
    return Wrap(
      spacing: dimensions.width(8),
      runSpacing: dimensions.height(9),
      children: [
        _Pill(
          key: const ValueKey('sales-filter-product-all'),
          label: 'All Products',
          selected: productId == null,
          onTap: () =>
              _edit(() => _draft = _draft.copyWith(clearProduct: true)),
        ),
        for (final product in widget.products)
          _Pill(
            key: ValueKey('sales-filter-product-${product.id}'),
            label: product.name,
            selected: productId == product.id,
            maxWidth: MediaQuery.sizeOf(context).width - dimensions.width(64),
            onTap: () =>
                _edit(() => _draft = _draft.copyWith(productId: product.id)),
          ),
      ],
    );
  }

  Widget _quarrySite(BuildContext context, String label) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(dimensions.scale(9)),
      borderSide: BorderSide(color: colors.border),
    );
    return Semantics(
      key: const ValueKey('sales-filter-quarry'),
      label: 'Quarry Site, $label, read only',
      readOnly: true,
      child: ExcludeSemantics(
        child: InputDecorator(
          decoration: InputDecoration(
            filled: true,
            fillColor: colors.card,
            isDense: true,
            contentPadding: dimensions.insets(
              left: 12,
              top: 13,
              right: 10,
              bottom: 13,
            ),
            border: border,
            enabledBorder: border,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: dimensions.font(14.5),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                color: colors.textSecondary,
                size: dimensions.scale(22),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Footer ──────────────────────────────────────────────────────────────

  Widget _footer(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final height = dimensions.touchHeight(47);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(dimensions.scale(9)),
    );
    final textStyle = TextStyle(
      fontSize: dimensions.font(14),
      fontWeight: FontWeight.w700,
    );
    final count = _count;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.card,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: dimensions.insets(left: 16, top: 12, right: 16, bottom: 12),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: height,
                  child: OutlinedButton(
                    key: const ValueKey('sales-filter-clear-all'),
                    onPressed: _clearVisible,
                    style: OutlinedButton.styleFrom(
                      backgroundColor: colors.card,
                      foregroundColor: colors.textPrimary,
                      side: const BorderSide(color: AppColors.primary),
                      shape: shape,
                      padding: EdgeInsets.zero,
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text('Clear All', style: textStyle),
                  ),
                ),
              ),
              SizedBox(width: dimensions.width(8)),
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: height,
                  child: ElevatedButton(
                    key: const ValueKey('sales-filter-apply'),
                    onPressed: () => Navigator.pop(context, _draft),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: AppColors.onAccent,
                      elevation: 0,
                      shape: shape,
                      padding: EdgeInsets.zero,
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      count == null
                          ? 'Apply Filters'
                          : 'Apply Filters ($count)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textStyle,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A rounded choice pill: slate when selected, outlined white otherwise.
class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.maxWidth,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Material(
      color: selected ? AppColors.primary : colors.card,
      shape: StadiumBorder(
        side: BorderSide(color: selected ? AppColors.primary : colors.border),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: dimensions.touchHeight(48),
            maxWidth: maxWidth ?? double.infinity,
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: dimensions.width(14)),
            child: Center(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected ? Colors.white : colors.textPrimary,
                  fontSize: dimensions.font(12.5),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One half of the From / To pair above the calendar. The active box (the
/// end the next calendar tap moves) has a slate border.
class _DateBox extends StatelessWidget {
  const _DateBox({
    super.key,
    required this.label,
    required this.value,
    required this.active,
    required this.onTap,
  });

  final String label;
  final DateTime? value;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(dimensions.scale(8)),
      side: BorderSide(
        color: active ? AppColors.primary : colors.textTertiary,
        width: active ? 1.5 : 1,
      ),
    );
    return Material(
      color: colors.surfaceLight,
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: onTap,
        child: Padding(
          padding: dimensions.insets(left: 12, top: 9, right: 10, bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: dimensions.font(11.5),
                  fontWeight: FontWeight.w500,
                ),
              ),
              SizedBox(height: dimensions.height(3)),
              Text(
                value == null ? 'Select date' : Fmt.date(value!),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: value == null
                      ? colors.textTertiary
                      : colors.textPrimary,
                  fontSize: dimensions.font(16),
                  fontWeight: value == null ? FontWeight.w600 : FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
