import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import '../model/deleted_entry.dart';

/// Superuser-only view of soft-deleted records from the last 30 days.
class RecentlyDeletedPage extends StatefulWidget {
  const RecentlyDeletedPage({super.key});

  @override
  State<RecentlyDeletedPage> createState() => _RecentlyDeletedPageState();
}

class _RecentlyDeletedPageState extends State<RecentlyDeletedPage>
    with ReadOnlyFormGuard<RecentlyDeletedPage> {
  bool _loadStarted = false;
  List<DeletedEntry>? _entries;
  String? _loadError;
  String? _entityFilter; // null = All
  final Set<String> _restoringIds = {};

  static const _entityFilters = [
    ('load', 'Loads'),
    ('payment', 'Payments'),
    ('customer', 'Customers'),
    ('truck', 'Trucks'),
    ('product', 'Products'),
    ('expense', 'Expenses'),
    ('labour', 'Labour'),
    ('salary_payment', 'Salary payments'),
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loadStarted) return;
    if (!Permissions.of(context).canWrite) return;
    _loadStarted = true;
    _load();
  }

  Future<Object?> _load() async {
    try {
      final entries = await RepositoryScope.read(
        context,
      ).fetchRecentlyDeleted();
      if (!mounted) return null;
      setState(() {
        _entries = entries;
        _loadError = null;
      });
      return null;
    } catch (error) {
      if (!mounted) return null;
      if (_entries == null) {
        setState(() => _loadError = friendlyErrorMessage(error));
      }
      return error;
    }
  }

  /// Pull-to-refresh: keeps the list on a failure and shows ONE toast.
  Future<void> _refresh() async {
    final error = await _load();
    if (error != null && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<void> _restore(DeletedEntry entry) async {
    final ok = await confirmDialog(
      context,
      title: 'Restore ${entry.entityLabel.toLowerCase()}?',
      message: '"${entry.label}" will reappear in its list.',
      confirmLabel: 'Restore',
      destructive: false,
    );
    if (!ok || !mounted) return;

    setState(() => _restoringIds.add(entry.recordId));
    try {
      await RepositoryScope.read(
        context,
      ).restoreEntity(entry.entity, entry.recordId);
      if (!mounted) return;
      ToastificationHelper.showSuccess(context, 'Restored "${entry.label}"');
      setState(() {
        _entries = _entries
            ?.where(
              (e) =>
                  !(e.entity == entry.entity && e.recordId == entry.recordId),
            )
            .toList();
      });
      await _load();
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _restoringIds.remove(entry.recordId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final entries = _entries;
    final filtered = entries == null
        ? null
        : (_entityFilter == null
              ? entries
              : entries.where((e) => e.entity == _entityFilter).toList());

    return PopScope(
      canPop: _restoringIds.isEmpty,
      child: Scaffold(
        appBar: AppBar(title: const Text('Recently Deleted')),
        body: RefreshIndicator(
          onRefresh: _refresh,
          child: _buildBody(colors, filtered),
        ),
      ),
    );
  }

  Widget _buildBody(AppThemeColors colors, List<DeletedEntry>? filtered) {
    if (filtered == null && _loadError != null) {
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
    if (filtered == null) {
      return const Center(child: CircularProgressIndicator());
    }

    return Column(
      children: [
        _filterRow(),
        Expanded(
          child: filtered.isEmpty
              ? ListView(
                  children: [
                    SizedBox(height: (Dimensions.height10 * 4)),
                    const EmptyState(
                      icon: Icons.delete_outline,
                      title: 'Nothing deleted in the last 30 days.',
                    ),
                  ],
                )
              : ListView.separated(
                  padding: EdgeInsets.fromLTRB(
                    (Dimensions.width10 * 1.6),
                    (Dimensions.height10 * 0.8),
                    (Dimensions.width10 * 1.6),
                    (Dimensions.height10 * 2.4),
                  ),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) =>
                      SizedBox(height: Dimensions.height10),
                  itemBuilder: (_, i) => _entryTile(filtered[i]),
                ),
        ),
      ],
    );
  }

  Widget _filterRow() {
    return SizedBox(
      height: (Dimensions.height10 * 4.4),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: (Dimensions.width10 * 1.6)),
        children: [
          Padding(
            padding: EdgeInsets.only(right: (Dimensions.width10 * 0.8)),
            child: FilterChip(
              label: const Text('All'),
              selected: _entityFilter == null,
              onSelected: (_) => setState(() => _entityFilter = null),
            ),
          ),
          for (final (entity, label) in _entityFilters)
            Padding(
              padding: EdgeInsets.only(right: (Dimensions.width10 * 0.8)),
              child: FilterChip(
                label: Text(label),
                selected: _entityFilter == entity,
                onSelected: (_) => setState(() => _entityFilter = entity),
              ),
            ),
        ],
      ),
    );
  }

  Widget _entryTile(DeletedEntry entry) {
    final colors = context.colors;
    final restoring = _restoringIds.contains(entry.recordId);
    return SectionCard(
      padding: EdgeInsets.symmetric(
        horizontal: (Dimensions.width10 * 1.4),
        vertical: (Dimensions.height10 * 1.2),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: (Dimensions.width10 * 0.6),
                        vertical: (Dimensions.height10 * 0.2),
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.statusDraft.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(
                          Dimensions.radius20,
                        ),
                      ),
                      child: Text(
                        entry.entityLabel,
                        style: TextStyle(
                          fontSize: (Dimensions.font16 * 0.65),
                          fontWeight: FontWeight.w700,
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: (Dimensions.height10 * 0.4)),
                Text(
                  entry.label.isEmpty ? '—' : entry.label,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
                if (entry.detail.isNotEmpty)
                  Text(
                    entry.detail,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.78125),
                    ),
                  ),
                SizedBox(height: (Dimensions.height10 * 0.3)),
                Text(
                  entry.deletedByName != null
                      ? 'Deleted ${Fmt.dateTime(entry.deletedAt)} by '
                            '${entry.deletedByName}'
                      : 'Deleted ${Fmt.dateTime(entry.deletedAt)}',
                  style: TextStyle(
                    color: colors.textTertiary,
                    fontSize: (Dimensions.font16 * 0.71875),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: (Dimensions.width10 * 1.2)),
          restoring
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                )
              : TextButton(
                  onPressed: () => _restore(entry),
                  child: const Text('Restore'),
                ),
        ],
      ),
    );
  }
}
