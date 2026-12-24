import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/coalescer.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/quarry_time.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../../core/widgets/app_search_field.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_repository.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/labour.dart';
import '../model/labour_filters.dart';
import '../model/payroll_summary.dart';
import '../model/wage_type.dart';
import 'labour_detail_page.dart';
import 'labour_form_page.dart';

class LabourPage extends StatefulWidget {
  const LabourPage({super.key, this.clock});

  final DateTime Function()? clock;

  @override
  State<LabourPage> createState() => _LabourPageState();
}

class _LabourPageState extends State<LabourPage> {
  static const _repositoryChangeWindow = Duration(milliseconds: 350);

  final _search = TextEditingController();
  String _query = '';
  Map<String, PayrollSummary>? _summaries;
  bool _summaryFailed = false;
  bool _refreshing = false;
  int _summarySequence = 0;
  QuarryRepository? _repository;
  late final Coalescer _reloadOnChange = Coalescer(
    window: _repositoryChangeWindow,
    onFire: _reloadSummaryQuietly,
  );

  DateTime get _today => QuarryTime.today((widget.clock ?? DateTime.now)());

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final repository = RepositoryScope.read(context);
    if (!identical(repository, _repository)) {
      _repository?.removeListener(_onRepositoryChanged);
      _repository = repository..addListener(_onRepositoryChanged);
      _loadSummary();
    }
  }

  @override
  void dispose() {
    _reloadOnChange.dispose();
    _repository?.removeListener(_onRepositoryChanged);
    _search.dispose();
    super.dispose();
  }

  void _onRepositoryChanged() {
    if (!_refreshing) _reloadOnChange.trigger();
  }

  void _reloadSummaryQuietly() {
    if (mounted) _loadSummary();
  }

  Future<Object?> _loadSummary() async {
    final sequence = ++_summarySequence;
    try {
      final rows = await RepositoryScope.read(
        context,
      ).fetchLabourPayrollSummary(_today);
      if (!mounted || sequence != _summarySequence) return null;
      setState(() {
        _summaries = {for (final row in rows) row.labourId: row};
        _summaryFailed = false;
      });
      return null;
    } catch (error) {
      if (!mounted || sequence != _summarySequence) return null;
      if (_summaries == null) setState(() => _summaryFailed = true);
      return error;
    }
  }

  Future<void> _refresh() async {
    final repository = RepositoryScope.read(context);
    _reloadOnChange.cancel();
    _refreshing = true;
    try {
      await repository.refresh();
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
      return;
    } finally {
      _refreshing = false;
    }
    final summaryError = await _loadSummary();
    if (summaryError != null && mounted) {
      ToastificationHelper.showError(
        context,
        friendlyErrorMessage(summaryError),
      );
    }
  }

  Future<void> _openForm() async {
    final saved = await Navigator.push<Object?>(
      context,
      MaterialPageRoute(builder: (_) => const LabourFormPage()),
    );
    if (!mounted || saved == null) return;
    await _refresh();
  }

  Future<void> _openDetail(String labourId) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => LabourDetailPage(labourId: labourId)),
    );
    if (mounted) await _loadSummary();
  }

  void _clearSearch() {
    _search.clear();
    setState(() => _query = '');
  }

  String get _dueLabel {
    final summaries = _summaries;
    if (summaries == null) return _summaryFailed ? '— due' : '… due';
    final due = summaries.values
        .where((summary) => summary.pending > 0)
        .fold<double>(0, (total, summary) => total + summary.pending);
    return '${Fmt.rupees(due)} due';
  }

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final repository = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final all = repository.labour;
    final workers = LabourFilters.search(workers: all, query: _query);

    return Scaffold(
      backgroundColor: colors.background,
      appBar: SlateAppBar(
        title: 'Labour & Wages',
        titleFontSize: 17,
        titleSpacing: 0,
        toolbarHeight: dimensions.touchHeight(56),
        actions: [
          Center(
            child: Padding(
              padding: EdgeInsets.only(right: dimensions.width(16)),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: dimensions.width(140)),
                child: Text(
                  _dueLabel,
                  key: const ValueKey('labour-total-due'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.accent,
                    fontSize: dimensions.font(12.5),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: canWrite
          ? FloatingActionButton(
              key: const ValueKey('labour-add'),
              heroTag: 'fab_add_labour',
              tooltip: 'Add worker',
              elevation: 3,
              backgroundColor: AppColors.accent,
              foregroundColor: AppColors.onAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(dimensions.scale(16)),
              ),
              onPressed: _openForm,
              child: Icon(Icons.add_rounded, size: dimensions.scale(28)),
            )
          : null,
      body: Column(
        children: [
          if (all.isNotEmpty)
            Padding(
              padding: dimensions.insets(left: 16, top: 16, right: 16),
              child: AppSearchField(
                fieldKey: const ValueKey('labour-search'),
                controller: _search,
                hint: 'Search worker name or role...',
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: all.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        EmptyState(
                          icon: Icons.engineering_outlined,
                          title: 'No workers yet',
                          message: canWrite
                              ? 'Add workers to track attendance and wages.'
                              : null,
                          action: canWrite
                              ? ElevatedButton.icon(
                                  onPressed: _openForm,
                                  icon: const Icon(Icons.add),
                                  label: const Text('Add Worker'),
                                )
                              : null,
                        ),
                      ],
                    )
                  : workers.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        NoMatchesState(
                          message: "No workers match '${_query.trim()}'",
                          onClear: _clearSearch,
                        ),
                      ],
                    )
                  : ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: dimensions.insets(
                        left: 16,
                        top: 18,
                        right: 16,
                        bottom: 96,
                      ),
                      itemCount: workers.length,
                      separatorBuilder: (_, _) =>
                          SizedBox(height: dimensions.height(12)),
                      itemBuilder: (context, index) {
                        final worker = workers[index];
                        return _LabourCard(
                          key: ValueKey('labour-card-${worker.id}'),
                          labour: worker,
                          summary: _summaries?[worker.id],
                          summaryUnavailable:
                              _summaries == null && _summaryFailed,
                          onTap: () => _openDetail(worker.id),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LabourCard extends StatelessWidget {
  const _LabourCard({
    super.key,
    required this.labour,
    required this.summary,
    required this.summaryUnavailable,
    required this.onTap,
  });

  final Labour labour;
  final PayrollSummary? summary;
  final bool summaryUnavailable;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final isReview = summary?.needsWageReview ?? labour.needsWageReview;
    final pending = summary?.pending;
    final settled = pending == 0 && !isReview;
    final statusColor = isReview
        ? AppColors.warning
        : pending == null
        ? AppColors.textMuted
        : settled
        ? AppColors.success
        : AppColors.warn;
    final amount = isReview
        ? Fmt.rupees(0)
        : pending == null
        ? (summaryUnavailable ? '—' : '…')
        : Fmt.rupees(pending);
    final status = isReview
        ? 'Review wage rate'
        : pending == null
        ? (summaryUnavailable ? 'Unavailable' : 'Loading')
        : settled
        ? 'Settled'
        : 'Pending';
    final rateSuffix = labour.wageType == WageType.daily ? 'day' : 'load';

    return AppOutlinedCard(
      onTap: onTap,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  labour.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: dimensions.font(17),
                    fontWeight: FontWeight.w800,
                  ),
                ),
                SizedBox(height: dimensions.height(5)),
                Text(
                  '${labour.role} · ${Fmt.rupees(labour.wageRate)} / $rateSuffix',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.textMuted,
                    fontSize: dimensions.font(14),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: dimensions.width(12)),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: dimensions.width(145)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    amount,
                    maxLines: 1,
                    style: TextStyle(
                      color: statusColor,
                      fontSize: dimensions.font(17),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                SizedBox(height: dimensions.height(3)),
                Text(
                  status,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: dimensions.font(12),
                    fontWeight: FontWeight.w700,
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
