import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import '../model/audit_log_entry.dart';
import '../utils/audit_log_sentence.dart';

/// Superuser-only, read-only: the quarry's audit trail, newest first, 50 at
/// a time. Reuses [ReadOnlyFormGuard] as a whole-page guard, same as
/// [RecentlyDeletedPage] — see that page's doc comment for why its
/// `canWrite` condition is exactly what both screens need.
class ActivityLogPage extends StatefulWidget {
  const ActivityLogPage({super.key});

  @override
  State<ActivityLogPage> createState() => _ActivityLogPageState();
}

class _ActivityLogPageState extends State<ActivityLogPage>
    with ReadOnlyFormGuard<ActivityLogPage> {
  static const _pageSize = 50;

  static const _tableFilters = [
    ('loads', 'Loads'),
    ('payments', 'Payments'),
    ('customers', 'Customers'),
    ('trucks', 'Trucks'),
    ('products', 'Products'),
    ('expenses', 'Expenses'),
    ('labour', 'Labour'),
    ('salary_payments', 'Salary payments'),
  ];

  bool _loadStarted = false;
  bool _loading = false;
  bool _hasMore = true;
  int _offset = 0;
  String? _loadError;
  final List<AuditLogEntry> _entries = [];

  String? _tableFilter;
  String? _actorIdFilter;

  /// Actor id/name pairs seen so far, built up as pages load — the cheapest
  /// way to offer a "filter by user" control without a separate user-list
  /// endpoint this screen has no other reason to call.
  final Map<String, String> _knownActors = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loadStarted) return;
    if (!Permissions.of(context).canWrite) return;
    _loadStarted = true;
    _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final page = await RepositoryScope.read(context).fetchAuditLog(
        limit: _pageSize,
        offset: _offset,
        tableName: _tableFilter,
        actorId: _actorIdFilter,
      );
      if (!mounted) return;
      setState(() {
        _entries.addAll(page);
        _offset += page.length;
        _hasMore = page.length == _pageSize;
        _loading = false;
        for (final entry in page) {
          final id = entry.actorId;
          if (id != null && entry.actorName.isNotEmpty) {
            _knownActors[id] = entry.actorName;
          }
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = friendlyErrorMessage(error);
      });
    }
  }

  void _resetAndReload() {
    setState(() {
      _entries.clear();
      _offset = 0;
      _hasMore = true;
      _loadError = null;
    });
    _loadMore();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Activity Log')),
      body: RefreshIndicator(
        onRefresh: () async => _resetAndReload(),
        child: Column(
          children: [
            _filterRow(),
            Expanded(child: _buildList()),
          ],
        ),
      ),
    );
  }

  Widget _buildList() {
    if (_entries.isEmpty && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_entries.isEmpty && _loadError != null) {
      return ListView(
        children: [
          SizedBox(height: (Dimensions.height10 * 4)),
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
        children: [
          SizedBox(height: (Dimensions.height10 * 4)),
          const EmptyState(
            icon: Icons.history_toggle_off,
            title: 'Nothing recorded yet.',
          ),
        ],
      );
    }

    return ListView.separated(
      padding: EdgeInsets.fromLTRB(
        (Dimensions.width10 * 1.6),
        (Dimensions.height10 * 0.8),
        (Dimensions.width10 * 1.6),
        (Dimensions.height10 * 2.4),
      ),
      itemCount: _entries.length + 1,
      separatorBuilder: (_, _) => SizedBox(height: Dimensions.height10),
      itemBuilder: (_, i) {
        if (i == _entries.length) return _loadMoreRow();
        return _entryTile(_entries[i]);
      },
    );
  }

  Widget _loadMoreRow() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
      );
    }
    if (!_hasMore) {
      return const SizedBox.shrink();
    }
    return Center(
      child: TextButton(onPressed: _loadMore, child: const Text('Load more')),
    );
  }

  Widget _filterRow() {
    final colors = context.colors;
    return SizedBox(
      height: (Dimensions.height10 * 4.4),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: (Dimensions.width10 * 1.6)),
        children: [
          Padding(
            padding: EdgeInsets.only(right: (Dimensions.width10 * 0.8)),
            child: FilterChip(
              label: const Text('All types'),
              selected: _tableFilter == null,
              onSelected: (_) {
                _tableFilter = null;
                _resetAndReload();
              },
            ),
          ),
          for (final (table, label) in _tableFilters)
            Padding(
              padding: EdgeInsets.only(right: (Dimensions.width10 * 0.8)),
              child: FilterChip(
                label: Text(label),
                selected: _tableFilter == table,
                onSelected: (_) {
                  _tableFilter = table;
                  _resetAndReload();
                },
              ),
            ),
          if (_knownActors.isNotEmpty) ...[
            Container(
              width: 1,
              margin: EdgeInsets.symmetric(
                horizontal: (Dimensions.width10 * 0.4),
              ),
              color: colors.border,
            ),
            Padding(
              padding: EdgeInsets.only(right: (Dimensions.width10 * 0.8)),
              child: FilterChip(
                label: const Text('All users'),
                selected: _actorIdFilter == null,
                onSelected: (_) {
                  _actorIdFilter = null;
                  _resetAndReload();
                },
              ),
            ),
            for (final entry in _knownActors.entries)
              Padding(
                padding: EdgeInsets.only(right: (Dimensions.width10 * 0.8)),
                child: FilterChip(
                  label: Text(entry.value),
                  selected: _actorIdFilter == entry.key,
                  onSelected: (_) {
                    _actorIdFilter = entry.key;
                    _resetAndReload();
                  },
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _entryTile(AuditLogEntry entry) {
    final colors = context.colors;
    return InkWell(
      borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
      onTap: () => _showChanges(entry),
      child: SectionCard(
        padding: EdgeInsets.symmetric(
          horizontal: (Dimensions.width10 * 1.4),
          vertical: (Dimensions.height10 * 1.1),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    describeAuditLogEntry(entry),
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                      fontSize: (Dimensions.font16 * 0.875),
                    ),
                  ),
                  SizedBox(height: (Dimensions.height10 * 0.3)),
                  Text(
                    Fmt.istDateTime(entry.createdAt),
                    style: TextStyle(
                      color: colors.textTertiary,
                      fontSize: (Dimensions.font16 * 0.71875),
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: colors.textTertiary),
          ],
        ),
      ),
    );
  }

  void _showChanges(AuditLogEntry entry) {
    final changes = auditLogChangedFields(entry);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) {
        final colors = sheetCtx.colors;
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  describeAuditLogEntry(entry),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
                SizedBox(height: (Dimensions.height10 * 0.4)),
                Text(
                  Fmt.istDateTime(entry.createdAt),
                  style: TextStyle(
                    color: colors.textTertiary,
                    fontSize: (Dimensions.font16 * 0.75),
                  ),
                ),
                SizedBox(height: (Dimensions.height10 * 1.2)),
                if (changes.isEmpty)
                  Text(
                    'No field-level changes to show.',
                    style: TextStyle(color: colors.textSecondary),
                  )
                else
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: (Dimensions.height10 * 30),
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: changes.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final c = changes[i];
                        return Padding(
                          padding: EdgeInsets.symmetric(
                            vertical: (Dimensions.height10 * 0.6),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                c.field,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: colors.textPrimary,
                                  fontSize: (Dimensions.font16 * 0.8125),
                                ),
                              ),
                              if (c.oldValue != null)
                                Text(
                                  'Was: ${c.oldValue}',
                                  style: TextStyle(
                                    color: colors.textSecondary,
                                    fontSize: (Dimensions.font16 * 0.75),
                                  ),
                                ),
                              if (c.newValue != null)
                                Text(
                                  'Now: ${c.newValue}',
                                  style: TextStyle(
                                    color: colors.textSecondary,
                                    fontSize: (Dimensions.font16 * 0.75),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
