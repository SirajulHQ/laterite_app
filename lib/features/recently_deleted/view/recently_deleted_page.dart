import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_scope.dart';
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
  final Set<String> _restoringIds = {};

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

  Future<void> _refresh() async {
    final error = await _load();
    if (error != null && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<void> _restore(DeletedEntry entry) async {
    final ok = await confirmActionDialog(
      context,
      title: 'Restore ${entry.entityLabel}?',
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

  Future<void> _deleteForever(DeletedEntry entry) async {
    final ok = await confirmActionDialog(
      context,
      title: 'Delete ${entry.entityLabel} Forever?',
      message:
          '"${entry.label}" will be permanently removed and cannot be '
          'recovered.',
      confirmLabel: 'Delete Forever',
    );
    if (!ok || !mounted) return;
    // Hard-delete is not yet available through the app API.
    ToastificationHelper.showError(
      context,
      'Permanent deletion is not available yet.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final entries = _entries;

    return PopScope(
      canPop: _restoringIds.isEmpty,
      child: Scaffold(
        backgroundColor: context.colors.background,
        appBar: SlateAppBar(
          title: 'Recently Deleted',
          titleFontSize: 17,
          titleSpacing: 0,
          toolbarHeight: d.touchHeight(56),
          actions: [
            if (entries != null && entries.isNotEmpty)
              Center(
                child: Padding(
                  padding: EdgeInsets.only(right: d.width(16)),
                  child: Text(
                    '${entries.length} ${entries.length == 1 ? 'item' : 'items'}',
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
        body: RefreshIndicator(onRefresh: _refresh, child: _buildBody(entries)),
      ),
    );
  }

  Widget _buildBody(List<DeletedEntry>? entries) {
    final d = context.dimensions;

    if (_loadError != null && entries == null) {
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

    if (entries == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (entries.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(height: d.height(40)),
          const EmptyState(
            icon: Icons.delete_outline,
            title: 'Nothing deleted',
            message: 'Nothing has been deleted in the last 30 days.',
          ),
        ],
      );
    }

    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: d.insets(left: 16, top: 12, right: 16, bottom: 32),
      itemCount: entries.length + 1, // +1 for the info banner
      separatorBuilder: (context, index) => SizedBox(height: d.height(12)),
      itemBuilder: (_, index) {
        if (index == 0) return _InfoBanner();
        return _EntryCard(
          entry: entries[index - 1],
          restoring: _restoringIds.contains(entries[index - 1].recordId),
          onRestore: () => _restore(entries[index - 1]),
          onDeleteForever: () => _deleteForever(entries[index - 1]),
        );
      },
    );
  }
}

// ── Info banner ───────────────────────────────────────────────────────────────

class _InfoBanner extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Container(
      padding: d.insets(left: 14, top: 12, right: 14, bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.accentContainer,
        borderRadius: BorderRadius.circular(d.scale(10)),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline_rounded,
            size: d.scale(18),
            color: AppColors.warning,
          ),
          SizedBox(width: d.width(10)),
          Expanded(
            child: Text(
              'Items here are automatically deleted forever after 30 days.',
              style: TextStyle(
                color: AppColors.warning,
                fontSize: d.font(13),
                fontWeight: FontWeight.w500,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Entry card ───────────────────────────────────────────────────────────────

class _EntryCard extends StatelessWidget {
  const _EntryCard({
    required this.entry,
    required this.restoring,
    required this.onRestore,
    required this.onDeleteForever,
  });

  final DeletedEntry entry;
  final bool restoring;
  final VoidCallback onRestore;
  final VoidCallback onDeleteForever;

  /// Icon for each entity type, matching the reference screenshot.
  IconData get _icon => switch (entry.entity) {
    'load' => Icons.local_shipping_outlined,
    'expense' => Icons.receipt_outlined,
    'payment' => Icons.payments_outlined,
    'customer' => Icons.person_outline,
    'truck' => Icons.local_shipping_outlined,
    'product' => Icons.category_outlined,
    'labour' => Icons.engineering_outlined,
    'salary_payment' => Icons.badge_outlined,
    _ => Icons.delete_outline,
  };

  /// Title shown in bold: "Entity · label" (e.g. "Load #CH-2039 · KL-10-BK-4821")
  String get _title {
    final parts = <String>[entry.entityLabel];
    if (entry.label.isNotEmpty) parts.add(entry.label);
    return parts.join(' · ');
  }

  /// Subtitle: "Deleted on 15 Dec 2026 by Rafeek"
  String _subtitle(DeletedEntry entry) {
    final dateStr = Fmt.quarryDate(entry.deletedAt);
    final by = entry.deletedByName;
    return by != null && by.isNotEmpty
        ? 'Deleted on $dateStr by $by'
        : 'Deleted on $dateStr';
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;

    return AppOutlinedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header row: icon box + title + subtitle
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: d.scale(40),
                height: d.scale(40),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.surfaceLight,
                  borderRadius: BorderRadius.circular(d.scale(10)),
                  border: Border.all(color: colors.border),
                ),
                child: Icon(
                  _icon,
                  size: d.scale(20),
                  color: colors.textSecondary,
                ),
              ),
              SizedBox(width: d.width(12)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _title,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: d.font(14.5),
                        color: colors.textPrimary,
                      ),
                    ),
                    SizedBox(height: d.height(3)),
                    Text(
                      _subtitle(entry),
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: d.font(12.5),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: d.height(14)),
          // Action buttons row
          restoring
              ? Center(
                  child: SizedBox(
                    width: d.scale(22),
                    height: d.scale(22),
                    child: const CircularProgressIndicator(strokeWidth: 2.2),
                  ),
                )
              : Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: d.touchHeight(42),
                        child: OutlinedButton(
                          onPressed: onRestore,
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(d.scale(99)),
                            ),
                          ),
                          child: Text(
                            'Restore',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: d.font(13.5),
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: d.width(10)),
                    Expanded(
                      child: SizedBox(
                        height: d.touchHeight(42),
                        child: OutlinedButton(
                          onPressed: onDeleteForever,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.warn,
                            side: BorderSide(color: AppColors.warn),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(d.scale(99)),
                            ),
                          ),
                          child: Text(
                            'Delete forever',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: d.font(13.5),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
        ],
      ),
    );
  }
}
