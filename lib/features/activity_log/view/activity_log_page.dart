import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/activity_log_filters.dart';
import '../model/audit_log_entry.dart';
import '../utils/activity_log_presenter.dart';
import '../widgets/activity_entry_widgets.dart';
import '../widgets/activity_log_sheets.dart';
import 'activity_detail_page.dart';

/// Superuser-only, read-only audit trail of quarry changes.
class ActivityLogPage extends StatefulWidget {
  const ActivityLogPage({super.key});

  @override
  State<ActivityLogPage> createState() => _ActivityLogPageState();
}

class _ActivityLogPageState extends State<ActivityLogPage>
    with ReadOnlyFormGuard<ActivityLogPage> {
  static const _pageSize = 50;

  bool _loadStarted = false;
  bool _loading = false;
  bool _refreshing = false;
  int _requestSeq = 0;
  bool _hasMore = true;
  int _offset = 0;
  String? _loadError;
  final List<AuditLogEntry> _entries = [];

  ActivityLogFilters _filters = ActivityLogFilters.none;

  /// Actor id → name for everyone seen so far, offered in the staff filter.
  final Map<String, String> _knownActors = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loadStarted) return;
    if (!Permissions.of(context).canWrite) return;
    _loadStarted = true;
    _loadMore();
  }

  Future<List<AuditLogEntry>> _fetch(int offset) {
    final dates = _filters.dates;
    return RepositoryScope.read(context).fetchAuditLog(
      limit: _pageSize,
      offset: offset,
      tableNames: _filters.entity.tables,
      actorId: _filters.actorId,
      action: _filters.action.serverValue,
      from: dates?.startUtc,
      to: dates?.endUtcExclusive,
    );
  }

  Future<void> _loadMore() async {
    if (_loading || _refreshing || !_hasMore) return;
    final seq = _requestSeq;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final page = await _fetch(_offset);
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _entries.addAll(page);
        _offset += page.length;
        _hasMore = page.length == _pageSize;
        _loading = false;
        _rememberActors(page);
      });
    } catch (error) {
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _loading = false;
        _loadError = friendlyErrorMessage(error);
      });
    }
  }

  void _rememberActors(List<AuditLogEntry> page) {
    for (final entry in page) {
      final id = entry.actorId;
      if (id != null && entry.actorName.trim().isNotEmpty) {
        _knownActors[id] = entry.actorName.trim();
      }
    }
  }

  void _applyFilters(ActivityLogFilters filters) {
    if (filters == _filters) return;
    _requestSeq++;
    setState(() {
      _filters = filters;
      _entries.clear();
      _offset = 0;
      _hasMore = true;
      _loadError = null;
      _loading = false;
      _refreshing = false;
    });
    _loadMore();
  }

  Future<void> _refresh() async {
    final seq = ++_requestSeq;
    setState(() {
      _loading = false;
      _refreshing = true;
    });
    try {
      final page = await _fetch(0);
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _entries
          ..clear()
          ..addAll(page);
        _offset = page.length;
        _hasMore = page.length == _pageSize;
        _loadError = null;
        _refreshing = false;
        _rememberActors(page);
      });
    } catch (error) {
      if (!mounted || seq != _requestSeq) return;
      setState(() => _refreshing = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  // ── Sheets and navigation ─────────────────────────────────────────────────

  Future<void> _openFilters() async {
    final picked = await showActivityFilterSheet(
      context,
      initial: _filters,
      staff: Map.of(_knownActors),
    );
    if (!mounted || picked == null) return;
    _applyFilters(picked);
  }

  Future<void> _openDates() async {
    final picked = await showActivityDateSheet(
      context,
      initial: _filters.dates,
    );
    if (!mounted || picked == null) return;
    _applyFilters(_filters.copyWith(dates: () => picked.dates));
  }

  void _openEntry(AuditLogEntry entry) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ActivityDetailPage(entry: entry)),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Scaffold(
      backgroundColor: context.colors.background,
      appBar: SlateAppBar(
        title: 'Activity Log',
        titleFontSize: 17,
        titleSpacing: 0,
        toolbarHeight: d.height(66, minScale: 0.9),
        actions: [
          Center(
            child: Padding(
              padding: EdgeInsets.only(right: d.width(16)),
              child: Text(
                'Audit Trail',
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
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: Column(
          children: [
            _filterRow(),
            Expanded(child: _buildList()),
          ],
        ),
      ),
    );
  }

  Widget _filterRow() {
    final d = context.dimensions;
    final actorId = _filters.actorId;
    final actorLabel = actorId == null
        ? 'All Users'
        : (_knownActors[actorId] ?? 'User');
    final entity = _filters.entity;
    final entityLabel = entity == ActivityEntity.all
        ? 'All Entities'
        : entity.label;
    final action = _filters.action;
    final entityText = action == ActivityActionFilter.all
        ? entityLabel
        : '$entityLabel · ${action.label}';

    return Padding(
      padding: d.insets(left: 16, top: 16, right: 16, bottom: 12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            ActivityFilterPill(
              label: actorLabel,
              dark: true,
              onTap: _openFilters,
            ),
            SizedBox(width: d.width(8)),
            ActivityFilterPill(label: entityText, onTap: _openFilters),
            SizedBox(width: d.width(8)),
            ActivityFilterPill(
              label: _filters.dates?.label ?? 'All Dates',
              trailingIcon: Icons.calendar_today_outlined,
              onTap: _openDates,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList() {
    final d = context.dimensions;

    if (_entries.isEmpty && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_entries.isEmpty && _loadError != null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(height: d.height(40)),
          EmptyState(
            icon: Icons.error_outline,
            title: 'Could not load',
            message: _loadError,
          ),
        ],
      );
    }
    if (_entries.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(height: d.height(40)),
          EmptyState(
            icon: Icons.history_toggle_off,
            title: _filters == ActivityLogFilters.none
                ? 'Nothing recorded yet.'
                : 'No activity matches these filters.',
          ),
        ],
      );
    }

    final lookups = activityLookups(RepositoryScope.of(context));
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: d.insets(left: 16, top: 4, right: 16, bottom: 32),
      children: [
        AppOutlinedCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = 0; i < _entries.length; i++) ...[
                if (i > 0)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: d.width(14)),
                    child: const AppOutlinedDivider(),
                  ),
                _EntryRow(
                  presenter: ActivityPresenter(_entries[i], lookups),
                  onTap: () => _openEntry(_entries[i]),
                ),
              ],
            ],
          ),
        ),
        _loadMoreRow(),
      ],
    );
  }

  Widget _loadMoreRow() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
      );
    }
    if (!_hasMore) return const SizedBox.shrink();
    return Center(
      child: TextButton(onPressed: _loadMore, child: const Text('Load more')),
    );
  }
}

// ── Entry row ─────────────────────────────────────────────────────────────────

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.presenter, required this.onTap});

  final ActivityPresenter presenter;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: d.insets(left: 14, top: 14, right: 14, bottom: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ActivityAvatar(name: presenter.actor, size: d.scale(36)),
            SizedBox(width: d.width(12)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ActivitySentenceText(spans: presenter.sentence()),
                  SizedBox(height: d.height(3)),
                  Text(
                    presenter.detailLine(),
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: d.font(12.5),
                      fontWeight: FontWeight.w500,
                      height: 1.4,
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
