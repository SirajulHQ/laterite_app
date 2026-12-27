import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/coalescer.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/quarry_time.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_form_widgets.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_repository.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/attendance_day.dart';
import '../model/attendance_status.dart';
import '../model/labour.dart';
import '../model/payroll_summary.dart';
import '../model/wage_ledger_entry.dart';
import '../model/wage_type.dart';
import '../widgets/attendance_status_sheet.dart';
import '../widgets/labour_advance_sheet.dart';
import '../widgets/labour_overtime_sheet.dart';
import '../widgets/labour_pay_wages_sheet.dart';
import 'labour_form_page.dart';

class LabourDetailPage extends StatefulWidget {
  const LabourDetailPage({super.key, required this.labourId, this.clock});

  final String labourId;
  final DateTime Function()? clock;

  @override
  State<LabourDetailPage> createState() => _LabourDetailPageState();
}

class _LabourDetailPageState extends State<LabourDetailPage> {
  static const _repositoryChangeWindow = Duration(milliseconds: 350);
  static const _ledgerPageSize = 20;

  PayrollSummary? _summary;
  List<AttendanceDay>? _attendance;
  List<AttendanceDay>? _overtimePreload;
  List<WageLedgerEntry>? _ledger;
  bool _loadFailed = false;
  bool _refreshing = false;
  bool _loadingMore = false;
  bool _hasMoreLedger = false;
  int _loadSequence = 0;
  QuarryRepository? _repository;
  late final Coalescer _reloadOnChange = Coalescer(
    window: _repositoryChangeWindow,
    onFire: _reloadQuietly,
  );

  DateTime get _today => QuarryTime.today((widget.clock ?? DateTime.now)());
  DateTime get _month => DateTime(_today.year, _today.month);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final repository = RepositoryScope.read(context);
    if (!identical(repository, _repository)) {
      _repository?.removeListener(_onRepositoryChanged);
      _repository = repository..addListener(_onRepositoryChanged);
      _loadDetail();
    }
  }

  @override
  void dispose() {
    _reloadOnChange.dispose();
    _repository?.removeListener(_onRepositoryChanged);
    super.dispose();
  }

  void _onRepositoryChanged() {
    if (!_refreshing) _reloadOnChange.trigger();
  }

  void _reloadQuietly() {
    if (mounted) _loadDetail();
  }

  Future<Object?> _loadDetail() async {
    final sequence = ++_loadSequence;
    final repository = RepositoryScope.read(context);
    try {
      final includePreviousMonth = _today.day == 1;
      final requests = <Future<Object>>[
        repository.fetchLabourPayrollSummary(_today),
        repository.fetchLabourAttendanceMonth(
          labourId: widget.labourId,
          month: _month,
        ),
        repository.fetchLabourWageLedgerPage(
          labourId: widget.labourId,
          asOf: _today,
          offset: 0,
          limit: _ledgerPageSize,
        ),
        if (includePreviousMonth)
          repository.fetchLabourAttendanceMonth(
            labourId: widget.labourId,
            month: DateTime(_today.year, _today.month - 1),
          ),
      ];
      final results = await Future.wait<Object>(requests);
      if (!mounted || sequence != _loadSequence) return null;
      final summaries = results[0] as List<PayrollSummary>;
      final attendance = results[1] as List<AttendanceDay>;
      final ledgerWithSentinel = results[2] as List<WageLedgerEntry>;
      final previousAttendance = includePreviousMonth
          ? results[3] as List<AttendanceDay>
          : const <AttendanceDay>[];
      PayrollSummary? summary;
      for (final row in summaries) {
        if (row.labourId == widget.labourId) {
          summary = row;
          break;
        }
      }
      if (summary == null) {
        throw StateError('Payroll summary is unavailable for this worker');
      }
      setState(() {
        _summary = summary;
        _attendance = attendance;
        _overtimePreload = [
          ...attendance,
          ...previousAttendance.where(
            (row) => DateUtils.isSameDay(
              row.date,
              _today.subtract(const Duration(days: 1)),
            ),
          ),
        ];
        _hasMoreLedger = ledgerWithSentinel.length > _ledgerPageSize;
        _ledger = ledgerWithSentinel.take(_ledgerPageSize).toList();
        _loadFailed = false;
      });
      return null;
    } catch (error) {
      if (!mounted || sequence != _loadSequence) return null;
      if (_summary == null || _attendance == null || _ledger == null) {
        setState(() => _loadFailed = true);
      }
      return error;
    }
  }

  Future<void> _refresh() async {
    _reloadOnChange.cancel();
    _refreshing = true;
    try {
      await RepositoryScope.read(context).refresh();
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
      return;
    } finally {
      _refreshing = false;
    }
    final error = await _loadDetail();
    if (error != null && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<void> _reloadAfterMutation() async {
    _reloadOnChange.cancel();
    final error = await _loadDetail();
    if (error != null && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<void> _edit(Labour labour) async {
    final result = await Navigator.push<Object?>(
      context,
      MaterialPageRoute(builder: (_) => LabourFormPage(labour: labour)),
    );
    if (!mounted) return;
    if (result == LabourFormPage.deletedResult) {
      Navigator.pop(context);
      return;
    }
    if (result != null) await _reloadAfterMutation();
  }

  Future<void> _recordAdvance(Labour labour) async {
    final summary = _summary;
    if (summary == null || summary.pending <= 0 || summary.needsWageReview) {
      return;
    }
    final saved = await showLabourAdvanceSheet(
      context,
      labour: labour,
      pending: summary.pending,
      periodStart: summary.periodStart,
      today: _today,
    );
    if (saved && mounted) await _reloadAfterMutation();
  }

  Future<void> _logOvertime(Labour labour) async {
    final attendance = _overtimePreload;
    final summary = _summary;
    if (attendance == null || summary == null) return;
    final saved = await showLabourOvertimeSheet(
      context,
      labour: labour,
      attendance: attendance,
      periodStart: summary.periodStart,
      today: _today,
    );
    if (saved && mounted) await _reloadAfterMutation();
  }

  Future<void> _payWages(Labour labour) async {
    final summary = _summary;
    if (summary == null || summary.pending <= 0 || summary.needsWageReview) {
      return;
    }
    final saved = await showLabourPayWagesSheet(
      context,
      labour: labour,
      summary: summary,
      today: _today,
    );
    if (saved && mounted) await _reloadAfterMutation();
  }

  Future<void> _markAttendance(DateTime date, AttendanceStatus? current) async {
    final choice = await showAttendanceStatusSheet(
      context,
      date: date,
      current: current,
    );
    if (choice == null || !mounted) return;
    try {
      await RepositoryScope.read(context).setLabourAttendance(
        labourId: widget.labourId,
        date: date,
        status: choice.status,
      );
      if (mounted) await _reloadAfterMutation();
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
    }
  }

  Future<void> _loadMoreLedger() async {
    final current = _ledger;
    if (current == null || !_hasMoreLedger || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final rows = await RepositoryScope.read(context)
          .fetchLabourWageLedgerPage(
            labourId: widget.labourId,
            asOf: _today,
            offset: current.length,
            limit: _ledgerPageSize,
          );
      if (!mounted) return;
      setState(() {
        _hasMoreLedger = rows.length > _ledgerPageSize;
        _ledger = [...current, ...rows.take(_ledgerPageSize)];
      });
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final repository = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final labour = repository.labourById(widget.labourId);

    if (labour == null) {
      return Scaffold(
        backgroundColor: colors.background,
        appBar: const SlateAppBar(title: 'Labour'),
        body: const EmptyState(
          icon: Icons.person_off_outlined,
          title: 'Worker not found',
          message: 'This record may have been deleted.',
        ),
      );
    }

    final summary = _summary;
    final payEnabled =
        summary != null &&
        !summary.needsWageReview &&
        summary.pending > 0 &&
        !_loadFailed;

    return Scaffold(
      backgroundColor: colors.background,
      appBar: SlateAppBar(
        title: labour.name,
        titleFontSize: 17,
        titleSpacing: 0,
        toolbarHeight: dimensions.touchHeight(56),
        actions: canWrite
            ? [
                IconButton(
                  key: const ValueKey('labour-detail-edit'),
                  tooltip: 'Edit worker',
                  onPressed: () => _edit(labour),
                  icon: Icon(
                    Icons.edit_outlined,
                    color: Colors.white,
                    size: dimensions.scale(20),
                  ),
                ),
              ]
            : null,
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: dimensions.insets(left: 16, top: 16, right: 16, bottom: 24),
          children: [
            _SummaryCard(
              labour: labour,
              summary: summary,
              failed: _loadFailed && summary == null,
            ),
            SizedBox(height: dimensions.height(12)),
            _AttendanceCard(
              month: _month,
              today: _today,
              periodStart: summary?.periodStart,
              attendance: _attendance,
              failed: _loadFailed && _attendance == null,
              canWrite: canWrite,
              onTapDay: _markAttendance,
            ),
            SizedBox(height: dimensions.height(12)),
            _LedgerCard(
              labour: labour,
              summary: summary,
              entries: _ledger,
              failed: _loadFailed && _ledger == null,
              canWrite: canWrite,
              onLogOvertime: () => _logOvertime(labour),
              onRecordAdvance: () => _recordAdvance(labour),
              advanceEnabled: payEnabled,
              hasMore: _hasMoreLedger,
              loadingMore: _loadingMore,
              onLoadMore: _loadMoreLedger,
            ),
          ],
        ),
      ),
      bottomNavigationBar: canWrite
          ? AppFormSubmitBar(
              buttonKey: const ValueKey('labour-pay-wages'),
              submitting: false,
              enabled: payEnabled,
              onPressed: () => _payWages(labour),
              label: summary == null
                  ? 'Pay Wages'
                  : 'Pay Wages (${Fmt.rupees(summary.pending)})',
              icon: Icons.payments_outlined,
              radius: 12,
            )
          : null,
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.labour,
    required this.summary,
    required this.failed,
  });

  final Labour labour;
  final PayrollSummary? summary;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final summary = this.summary;
    if (summary == null) {
      return AppOutlinedCard(
        key: const ValueKey('labour-detail-summary'),
        child: failed
            ? const Text('Payroll summary is unavailable. Pull to retry.')
            : const Center(child: CircularProgressIndicator()),
      );
    }

    final review = summary.needsWageReview;
    final settled = summary.pending <= 0 && !review;
    final labelColor = review ? AppColors.warning : AppColors.textMuted;
    final amountColor = review
        ? AppColors.warning
        : settled
        ? AppColors.success
        : AppColors.warn;
    final wageLabel = summary.wageType == WageType.daily ? 'day' : 'load';

    return AppOutlinedCard(
      key: const ValueKey('labour-detail-summary'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  labour.name,
                  style: TextStyle(
                    fontSize: dimensions.font(18),
                    fontWeight: FontWeight.w800,
                  ),
                ),
                SizedBox(height: dimensions.height(5)),
                Text(
                  '${summary.labourRole} · ${Fmt.rupees(summary.wageRate)} / '
                  '$wageLabel · OT ${Fmt.rupees(labour.otRate)} / hr',
                  style: TextStyle(
                    color: AppColors.textMuted,
                    fontSize: dimensions.font(13),
                    height: 1.35,
                  ),
                ),
                if (labour.phone.isNotEmpty) ...[
                  SizedBox(height: dimensions.height(5)),
                  Text(
                    labour.phone,
                    style: TextStyle(
                      color: AppColors.textMuted,
                      fontSize: dimensions.font(13),
                    ),
                  ),
                ],
              ],
            ),
          ),
          // SizedBox(width: dimensions.width(12)),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  review
                      ? 'Review wage rate'
                      : settled
                      ? 'Settled'
                      : 'Pending',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: labelColor,
                    fontSize: dimensions.font(12),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: dimensions.height(4)),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    Fmt.rupees(review ? 0 : summary.pending),
                    key: const ValueKey('labour-detail-pending'),
                    maxLines: 1,
                    style: TextStyle(
                      color: amountColor,
                      fontSize: dimensions.font(20),
                      fontWeight: FontWeight.w800,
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

class _AttendanceCard extends StatelessWidget {
  const _AttendanceCard({
    required this.month,
    required this.today,
    required this.periodStart,
    required this.attendance,
    required this.failed,
    required this.canWrite,
    required this.onTapDay,
  });

  final DateTime month;
  final DateTime today;
  final DateTime? periodStart;
  final List<AttendanceDay>? attendance;
  final bool failed;
  final bool canWrite;
  final Future<void> Function(DateTime, AttendanceStatus?) onTapDay;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final rows = attendance;
    final byDay = <int, AttendanceDay>{
      for (final row in rows ?? const <AttendanceDay>[]) row.date.day: row,
    };
    final presentDays =
        rows?.where((row) => row.status == AttendanceStatus.present).length ??
        0;
    final overtime =
        rows?.fold<double>(0, (total, row) => total + row.overtimeHours) ?? 0;
    final firstOffset = DateTime(month.year, month.month, 1).weekday - 1;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final cellCount = ((firstOffset + daysInMonth + 6) ~/ 7) * 7;

    return AppOutlinedCard(
      key: const ValueKey('labour-attendance-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${Fmt.monthYear(month)} Attendance',
                  style: TextStyle(
                    fontSize: dimensions.font(16),
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (rows != null)
                Text(
                  '$presentDays days · ${Fmt.qty(overtime)} hrs OT',
                  key: const ValueKey('labour-attendance-total'),
                  style: TextStyle(
                    color: AppColors.success,
                    fontSize: dimensions.font(12),
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
          SizedBox(height: dimensions.height(14)),
          if (rows == null)
            Padding(
              padding: EdgeInsets.symmetric(vertical: dimensions.height(16)),
              child: Center(
                child: failed
                    ? const Text('Attendance is unavailable. Pull to retry.')
                    : const CircularProgressIndicator(),
              ),
            )
          else ...[
            Row(
              children: [
                for (final label in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
                  Expanded(
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: dimensions.font(10.5),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
            SizedBox(height: dimensions.height(7)),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                mainAxisSpacing: dimensions.height(6),
                crossAxisSpacing: dimensions.width(6),
                mainAxisExtent: dimensions.height(28),
              ),
              itemCount: cellCount,
              itemBuilder: (context, index) {
                final dayNumber = index - firstOffset + 1;
                if (dayNumber < 1 || dayNumber > daysInMonth) {
                  return const SizedBox.shrink();
                }
                final date = DateTime(month.year, month.month, dayNumber);
                final day = byDay[dayNumber];
                final future = date.isAfter(today);
                final closed =
                    periodStart == null || date.isBefore(periodStart!);
                final writable = canWrite && !future && !closed;
                final isToday = DateUtils.isSameDay(date, today);
                final status = day?.status;
                final background = isToday
                    ? AppColors.accent
                    : switch (status) {
                        AttendanceStatus.present => AppColors.successContainer,
                        AttendanceStatus.absent => AppColors.errorContainer,
                        AttendanceStatus.off => context.colors.surfaceLight,
                        null => context.colors.card,
                      };
                final foreground = isToday
                    ? context.colors.textPrimary
                    : switch (status) {
                        AttendanceStatus.present => AppColors.success,
                        AttendanceStatus.absent => AppColors.error,
                        AttendanceStatus.off => AppColors.textMuted,
                        null => context.colors.textPrimary,
                      };
                return Semantics(
                  button: writable,
                  enabled: writable,
                  label: '${Fmt.date(date)} ${status?.name ?? 'No record'}',
                  child: InkWell(
                    key: ValueKey('labour-attendance-$dayNumber'),
                    borderRadius: BorderRadius.circular(dimensions.scale(8)),
                    onTap: writable ? () => onTapDay(date, status) : null,
                    child: Opacity(
                      opacity: future || closed ? 0.35 : 1,
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: background,
                          borderRadius: BorderRadius.circular(
                            dimensions.scale(8),
                          ),
                          border: Border.all(
                            color: status == null && !isToday
                                ? AppColors.cardOutline
                                : background,
                          ),
                        ),
                        child: Text(
                          '$dayNumber',
                          style: TextStyle(
                            color: foreground,
                            fontSize: dimensions.font(13),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _LedgerCard extends StatelessWidget {
  const _LedgerCard({
    required this.labour,
    required this.summary,
    required this.entries,
    required this.failed,
    required this.canWrite,
    required this.onLogOvertime,
    required this.onRecordAdvance,
    required this.advanceEnabled,
    required this.hasMore,
    required this.loadingMore,
    required this.onLoadMore,
  });

  final Labour labour;
  final PayrollSummary? summary;
  final List<WageLedgerEntry>? entries;
  final bool failed;
  final bool canWrite;
  final VoidCallback onLogOvertime;
  final VoidCallback onRecordAdvance;
  final bool advanceEnabled;
  final bool hasMore;
  final bool loadingMore;
  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final rows = entries;
    return AppOutlinedCard(
      key: const ValueKey('labour-ledger-card'),
      padding: dimensions.insets(left: 16, top: 16, right: 16, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Wage Ledger & Advances',
                style: TextStyle(
                  fontSize: dimensions.font(15),
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (canWrite) ...[
                SizedBox(height: dimensions.height(10)),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: dimensions.height(44),
                        child: OutlinedButton.icon(
                          key: const ValueKey('labour-log-overtime'),
                          onPressed: rows == null ? null : onLogOvertime,
                          icon: const Icon(Icons.access_time_rounded, size: 18),
                          label: const Text('Log OT'),
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                dimensions.scale(12),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: dimensions.width(10)),
                    Expanded(
                      child: SizedBox(
                        height: dimensions.height(44),
                        child: OutlinedButton.icon(
                          key: const ValueKey('labour-cash-advance'),
                          onPressed: (rows == null || !advanceEnabled)
                              ? null
                              : onRecordAdvance,
                          icon:
                              const Icon(Icons.payments_outlined, size: 18),
                          label: const Text('Cash Advance'),
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                dimensions.scale(12),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
          SizedBox(height: dimensions.height(8)),
          if (rows == null)
            Padding(
              padding: EdgeInsets.symmetric(vertical: dimensions.height(20)),
              child: Center(
                child: failed
                    ? const Text('Ledger is unavailable. Pull to retry.')
                    : const CircularProgressIndicator(),
              ),
            )
          else if (rows.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: dimensions.height(20)),
              child: const Center(child: Text('No wage activity yet.')),
            )
          else ...[
            for (var index = 0; index < rows.length; index++) ...[
              if (index > 0) const AppOutlinedDivider(),
              _LedgerRow(entry: rows[index], summary: summary, labour: labour),
            ],
            if (hasMore)
              Center(
                child: TextButton(
                  key: const ValueKey('labour-ledger-load-more'),
                  onPressed: loadingMore ? null : onLoadMore,
                  child: loadingMore
                      ? const CircularProgressIndicator()
                      : const Text('Load more'),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _LedgerRow extends StatelessWidget {
  const _LedgerRow({
    required this.entry,
    required this.summary,
    required this.labour,
  });

  final WageLedgerEntry entry;
  final PayrollSummary? summary;
  final Labour labour;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final negative =
        entry.type == WageLedgerEntryType.advance ||
        entry.type == WageLedgerEntryType.payment;
    final overtime = entry.type == WageLedgerEntryType.overtime;
    final amountColor = negative
        ? AppColors.warn
        : overtime
        ? AppColors.success
        : context.colors.textPrimary;
    var title = entry.title;
    var subtitle = entry.subtitle;
    if (entry.type == WageLedgerEntryType.earned && summary != null) {
      title = summary!.wageType == WageType.daily
          ? 'Daily wages earned'
          : 'Per-load wages earned';
      final unit = summary!.wageType == WageType.daily ? 'days' : 'loads';
      subtitle =
          '${Fmt.qty(summary!.earnedUnits)} $unit · '
          '${Fmt.dayMonth(summary!.periodStart ?? entry.date)}–'
          '${Fmt.dayMonth(summary!.periodEnd)}';
    }
    final amount = negative
        ? Fmt.rupees(-entry.amount.abs())
        : '+${Fmt.rupees(entry.amount.abs())}';

    return Padding(
      padding: EdgeInsets.symmetric(vertical: dimensions.height(11)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: dimensions.font(15),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (subtitle.isNotEmpty) ...[
                  SizedBox(height: dimensions.height(3)),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: AppColors.textMuted,
                      fontSize: dimensions.font(14),
                    ),
                  ),
                ],
              ],
            ),
          ),
          SizedBox(width: dimensions.width(10)),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                amount,
                maxLines: 1,
                style: TextStyle(
                  color: amountColor,
                  fontSize: dimensions.font(16),
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
