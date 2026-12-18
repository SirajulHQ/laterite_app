import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/controller/auth_scope.dart';
import '../../loading/controller/quarry_repository.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/daily_report.dart';
import '../model/product_report.dart';
import '../model/report_range.dart';
import '../widgets/report_day_tile.dart';
import '../widgets/report_product_tile.dart';
import '../widgets/report_range_chips.dart';
import '../widgets/report_totals_card.dart';

/// Picks a custom date range. Returns the inclusive (from, to) the user chose,
/// or null if they cancelled. Injectable so widget tests need no real dialog.
typedef ReportRangePick =
    Future<(DateTime, DateTime)?> Function(
      BuildContext context,
      DateTime lastSelectableDay,
    );

/// Sales, product and payment-mix report over a selectable date range.
///
/// Days are IST, a range is at most 31 days inclusive, and the only range
/// error texts are the three the server (and [ReportRange.validate]) use. A
/// late answer for a range the user has moved away from is ignored.
class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key, this.clock, this.rangePicker});

  /// Source of "now". Defaults to [DateTime.now]; injected in tests.
  final DateTime Function()? clock;

  /// Custom-range picker. Defaults to [showDateRangePicker]; injected in tests.
  final ReportRangePick? rangePicker;

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  ReportPreset _preset = ReportPreset.today;
  late ReportRange _range;
  ReportRange? _customRange;
  String? _rangeError;

  DailyReport? _report;
  ProductReport? _products;
  String? _error;
  bool _loading = false;
  int _requestSeq = 0;

  bool _initialised = false;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialised) return;
    _initialised = true;
    _range = ReportRange.preset(ReportPreset.today, now: _now());
    _fetch(_range);
  }

  // ── Range selection ──────────────────────────────────────────────────────

  void _onSelectPreset(ReportPreset preset) {
    if (preset == ReportPreset.custom) {
      _pickCustomRange();
      return;
    }
    final range = ReportRange.preset(preset, now: _now());
    setState(() {
      _preset = preset;
      _customRange = null;
      _rangeError = null;
      _range = range;
      _report = null;
      _products = null;
    });
    _fetch(range);
  }

  Future<void> _pickCustomRange() async {
    final istToday = ReportRange.istToday(_now());
    final last = DateTime(istToday.year, istToday.month, istToday.day);
    final pick = widget.rangePicker ?? _showRealPicker;
    final picked = await pick(context, last);
    if (!mounted || picked == null) return;

    final range = ReportRange.custom(picked.$1, picked.$2);
    final error = range.validate();
    if (error != null) {
      // Refuse before any fetch; keep the previous report on screen.
      setState(() => _rangeError = error);
      return;
    }
    setState(() {
      _preset = ReportPreset.custom;
      _customRange = range;
      _rangeError = null;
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
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: last,
      initialDateRange: _customRange == null
          ? null
          : DateTimeRange(
              start: DateTime(
                _customRange!.from.year,
                _customRange!.from.month,
                _customRange!.from.day,
              ),
              end: DateTime(
                _customRange!.to.year,
                _customRange!.to.month,
                _customRange!.to.day,
              ),
            ),
    );
    if (picked == null) return null;
    return (picked.start, picked.end);
  }

  // ── Fetching ───────────────────────────────────────────────────────────

  /// Fetches both reads for [range]. Only the newest request may update the
  /// screen: a late answer for a range the user has moved away from is dropped
  /// by the sequence guard.
  Future<Object?> _fetch(ReportRange range, {bool keepOnError = false}) async {
    final seq = ++_requestSeq;
    setState(() {
      _loading = true;
      if (!keepOnError) _error = null;
    });
    final repo = RepositoryScope.read(context);

    // Both reads run together, but each error is caught on its own future so a
    // second failure never becomes an unhandled rejection. If either fails the
    // whole screen shows the error (no half-filled report).
    DailyReport? daily;
    ProductReport? products;
    Object? failure;
    await Future.wait<void>([
      repo
          .fetchDailyReport(range)
          .then<void>(
            (value) => daily = value,
            onError: (Object error) => failure ??= error,
          ),
      repo
          .fetchProductReport(range)
          .then<void>(
            (value) => products = value,
            onError: (Object error) => failure ??= error,
          ),
    ]);

    if (!mounted || seq != _requestSeq) return null;
    final failed = failure;
    if (failed != null) {
      setState(() {
        _loading = false;
        if (!keepOnError) {
          _report = null;
          _products = null;
        }
        _error = friendlyErrorMessage(failed);
      });
      return failed;
    }
    setState(() {
      _report = daily;
      _products = products;
      _error = null;
      _loading = false;
    });
    return null;
  }

  Future<void> _refresh() async {
    final error = await _fetch(_range, keepOnError: true);
    if (error != null && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final quarryName = AuthScope.of(context).session?.quarryName?.trim();
    return Scaffold(
      backgroundColor: context.colors.background,
      appBar: SlateAppBar(
        title: 'Reports',
        subtitle: quarryName == null || quarryName.isEmpty ? null : quarryName,
        toolbarHeight: context.dimensions.height(66, minScale: 0.9),
        titleSpacing: context.dimensions.width(16),
      ),
      body: RefreshIndicator(onRefresh: _refresh, child: _buildBody(context)),
    );
  }

  Widget _buildBody(BuildContext context) {
    final dimensions = context.dimensions;
    final repo = RepositoryScope.of(context);

    final header = <Widget>[
      SizedBox(height: dimensions.height(12)),
      ReportRangeChips(
        selected: _preset,
        onSelect: _onSelectPreset,
        customLabel: _customRange == null ? null : _customLabel(_customRange!),
      ),
      SizedBox(height: dimensions.height(10)),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: dimensions.width(16)),
        child: _rangeNote(context),
      ),
      SizedBox(height: dimensions.height(12)),
    ];

    final Widget content;
    if (_loading && _report == null) {
      content = SizedBox(
        height: dimensions.height(240),
        child: const Center(child: CircularProgressIndicator()),
      );
    } else if (_error != null && _report == null) {
      content = Padding(
        padding: EdgeInsets.only(top: dimensions.height(28)),
        child: EmptyState(
          icon: Icons.error_outline,
          title: 'Could not load',
          message: _error,
          action: ElevatedButton(
            onPressed: () => _fetch(_range),
            child: const Text('Retry'),
          ),
        ),
      );
    } else if (_report == null) {
      content = const SizedBox.shrink();
    } else {
      content = _buildReport(context, repo);
    }

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        ...header,
        content,
        SizedBox(height: dimensions.height(32)),
      ],
    );
  }

  Widget _rangeNote(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${_rangeWords(_range)} · days in IST',
          style: TextStyle(
            color: colors.textSecondary,
            fontSize: dimensions.font(12),
            fontWeight: FontWeight.w600,
          ),
        ),
        if (_rangeError != null) ...[
          SizedBox(height: dimensions.height(6)),
          Row(
            children: [
              Icon(
                Icons.error_outline,
                size: dimensions.scale(15),
                color: AppColors.warn,
              ),
              SizedBox(width: dimensions.width(6)),
              Expanded(
                child: Text(
                  _rangeError!,
                  style: TextStyle(
                    color: AppColors.warn,
                    fontSize: dimensions.font(12),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildReport(BuildContext context, QuarryRepository repo) {
    final dimensions = context.dimensions;
    final report = _report!;
    final products = _products ?? const ProductReport(rows: []);
    final totals = report.totals;

    final isEmpty =
        totals.totalLoads == 0 &&
        totals.totalSales == 0 &&
        totals.totalExpenses == 0 &&
        totals.totalCollected == 0 &&
        totals.creditOutstanding == 0 &&
        products.rows.isEmpty;

    if (isEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: dimensions.height(28)),
        child: const EmptyState(
          icon: Icons.inbox_outlined,
          title: 'No sales in this period',
          message: 'Nothing was loaded, collected or spent in this range.',
        ),
      );
    }

    // Newest day first; a quiet day stays visible (dimmed) so the range reads
    // as complete.
    final days = report.days.reversed.toList();

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: dimensions.width(16)),
      child: Column(
        children: [
          ReportTotalsCard(totals: totals),
          SizedBox(height: dimensions.height(12)),
          SectionCard(
            title: 'By day',
            child: Column(
              children: [for (final day in days) ReportDayTile(day: day)],
            ),
          ),
          SizedBox(height: dimensions.height(12)),
          SectionCard(
            title: 'By product',
            child: products.rows.isEmpty
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'No loads in this period.',
                      style: TextStyle(
                        color: context.colors.textSecondary,
                        fontSize: dimensions.font(13),
                      ),
                    ),
                  )
                : Column(
                    children: [
                      for (final row in products.rows) _productTile(repo, row),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _productTile(QuarryRepository repo, row) {
    final product = repo.productById(row.productId);
    return ReportProductTile(
      row: row,
      name: product?.name ?? 'Removed product',
      unitLabel: product?.unit.shortLabel ?? '',
    );
  }

  // ── Labels ───────────────────────────────────────────────────────────────

  String _short(DateTime d) => '${d.day} ${_months[d.month - 1]}';

  String _customLabel(ReportRange range) => range.from == range.to
      ? _short(range.from)
      : '${_short(range.from)} – ${_short(range.to)}';

  String _rangeWords(ReportRange range) {
    final days = range.dayCount;
    final dayLabel = '$days ${days == 1 ? 'day' : 'days'}';
    if (range.from == range.to) {
      return '${_short(range.from)} ${range.from.year} · $dayLabel';
    }
    return '${_short(range.from)} – ${_short(range.to)} ${range.to.year} · $dayLabel';
  }
}
