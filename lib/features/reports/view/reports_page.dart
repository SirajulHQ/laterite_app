import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/controller/auth_scope.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/daily_report.dart';
import '../model/product_report.dart';
import '../model/report_range.dart';
import '../utils/report_excel.dart';
import '../utils/report_pdf.dart';
import '../widgets/report_date_range_sheet.dart';
import 'expenses_tab.dart';
import 'payments_tab.dart';
import 'profit_loss_tab.dart';
import 'sales_tab.dart';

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
      builder: (_) =>
          ReportDateRangeSheet(initial: initial, lastSelectable: last),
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

  /// Pull-to-refresh: re-reads the current range. When figures are already on
  /// screen a failure keeps them and shows ONE toast; with nothing on screen
  /// the error state itself explains the failure.
  Future<void> _refresh() async {
    final hadReport = _report != null;
    final error = await _fetch(_range);
    if (error != null && hadReport && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  // ── Export ────────────────────────────────────────────────────────────────

  Future<void> _exportPdf() async {
    final report = _report;
    if (report == null) return;
    try {
      final bytes = await ReportPdf.build(
        report: report,
        products: _products,
        range: _range,
        repo: RepositoryScope.read(context),
        quarryName: _quarryName,
      );
      if (!mounted) return;
      final from = _range.from;
      final to = _range.to;
      final stamp =
          '${from.year}${_pad(from.month)}${_pad(from.day)}'
          '_${to.year}${_pad(to.month)}${_pad(to.day)}';
      await Printing.sharePdf(bytes: bytes, filename: 'report_$stamp.pdf');
    } catch (error) {
      if (!mounted) return;
      ToastificationHelper.showError(
        context,
        'Could not generate PDF: ${friendlyErrorMessage(error)}',
      );
    }
  }

  Future<void> _exportCsv() async {
    final report = _report;
    if (report == null) return;

    final from = _range.from;
    final to = _range.to;
    final stamp =
        '${from.year}${_pad(from.month)}${_pad(from.day)}'
        '_${to.year}${_pad(to.month)}${_pad(to.day)}';

    try {
      final bytes = ReportExcel.build(
        report: report,
        products: _products,
        range: _range,
        repo: RepositoryScope.read(context),
      );
      if (!mounted) return;
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/report_$stamp.xlsx');
      await file.writeAsBytes(bytes);
      if (!mounted) return;
      await Share.shareXFiles([
        XFile(file.path, mimeType: _xlsxMime),
      ], subject: 'Quarry report $stamp');
    } catch (error) {
      if (!mounted) return;
      ToastificationHelper.showError(
        context,
        'Could not generate Excel: ${friendlyErrorMessage(error)}',
      );
    }
  }

  static const _xlsxMime =
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

  static String _pad(int n) => n.toString().padLeft(2, '0');

  // ── Helpers ───────────────────────────────────────────────────────────────

  String get _rangeLabel {
    final from = _range.from;
    final to = _range.to;
    return '${_padDay(from.day)} ${_months[from.month - 1]} ${from.year}'
        ' – ${_padDay(to.day)} ${_months[to.month - 1]} ${to.year}';
  }

  static String _padDay(int d) => d.toString().padLeft(2, '0');

  String get _quarryName =>
      AuthScope.of(context).session?.quarryName?.trim() ?? '';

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
        leadingWidth: d.width(56),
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
      ),
      body: Column(
        children: [
          // Tab strip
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

          // Date range picker row
          Padding(
            padding: d.insets(left: 16, top: 12, right: 16),
            child: _RangePickerRow(label: _rangeLabel, onTap: _openRangePicker),
          ),

          // Tab content
          Expanded(
            child: _loading && _report == null
                ? const Center(child: CircularProgressIndicator())
                : _error != null && _report == null
                ? _ErrorBody(
                    error: _error!,
                    onRetry: () => _fetch(_range),
                    onRefresh: _refresh,
                  )
                : TabBarView(
                    controller: _tabs,
                    children: _report == null
                        ? List.generate(4, (_) => const SizedBox.shrink())
                        : [
                            ProfitLossTab(
                              report: _report!,
                              products: _products,
                              repo: RepositoryScope.of(context),
                              onRefresh: _refresh,
                            ),
                            SalesTab(
                              report: _report!,
                              products: _products,
                              repo: RepositoryScope.of(context),
                              onRefresh: _refresh,
                            ),
                            PaymentsTab(report: _report!, onRefresh: _refresh),
                            ExpensesTab(report: _report!, onRefresh: _refresh),
                          ],
                  ),
          ),

          // Export buttons
          if (_report != null)
            _ExportBar(onExportPdf: _exportPdf, onExportCsv: _exportCsv),
        ],
      ),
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

// ── Error body ────────────────────────────────────────────────────────────────

class _ErrorBody extends StatelessWidget {
  const _ErrorBody({
    required this.error,
    required this.onRetry,
    required this.onRefresh,
  });
  final String error;
  final VoidCallback onRetry;
  final Future<void> Function() onRefresh;

  /// Scrollable so the error state can be pulled to retry, like the tabs.
  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: onRefresh,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: context.dimensions.height(40)),
        EmptyState(
          icon: Icons.error_outline,
          title: 'Could not load',
          message: error,
          action: ElevatedButton(
            onPressed: onRetry,
            child: const Text('Retry'),
          ),
        ),
      ],
    ),
  );
}

// ── Export bar ────────────────────────────────────────────────────────────────

class _ExportBar extends StatelessWidget {
  const _ExportBar({required this.onExportPdf, required this.onExportCsv});

  final VoidCallback onExportPdf;
  final VoidCallback onExportCsv;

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
                  onPressed: onExportPdf,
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
                  onPressed: onExportCsv,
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
