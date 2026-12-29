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
import '../model/audit_log_entry.dart';
import '../utils/audit_log_sentence.dart';

/// Superuser-only, read-only audit trail of quarry changes.
class ActivityLogPage extends StatefulWidget {
  const ActivityLogPage({super.key});

  @override
  State<ActivityLogPage> createState() => _ActivityLogPageState();
}

class _ActivityLogPageState extends State<ActivityLogPage>
    with ReadOnlyFormGuard<ActivityLogPage> {
  static const _pageSize = 50;

  static const _tableFilters = <(String, String)>[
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
  bool _refreshing = false;
  int _requestSeq = 0;
  bool _hasMore = true;
  int _offset = 0;
  String? _loadError;
  final List<AuditLogEntry> _entries = [];

  String? _tableFilter; // null = all entities
  String? _actorIdFilter; // null = all users
  DateTime? _dateFilter; // null = all dates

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
    if (_loading || _refreshing || !_hasMore) return;
    final seq = _requestSeq;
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
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _entries.addAll(_applyDateFilter(page));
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

  List<AuditLogEntry> _applyDateFilter(List<AuditLogEntry> page) {
    final date = _dateFilter;
    if (date == null) return page;
    return page.where((e) {
      final d = e.createdAt.toLocal();
      return d.year == date.year && d.month == date.month && d.day == date.day;
    }).toList();
  }

  void _rememberActors(List<AuditLogEntry> page) {
    for (final entry in page) {
      final id = entry.actorId;
      if (id != null && entry.actorName.isNotEmpty) {
        _knownActors[id] = entry.actorName;
      }
    }
  }

  void _resetAndReload() {
    _requestSeq++;
    setState(() {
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
      final page = await RepositoryScope.read(context).fetchAuditLog(
        limit: _pageSize,
        offset: 0,
        tableName: _tableFilter,
        actorId: _actorIdFilter,
      );
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _entries
          ..clear()
          ..addAll(_applyDateFilter(page));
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

  // ── Pickers ───────────────────────────────────────────────────────────────

  void _pickUser() {
    final d = context.dimensions;
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: d.insets(left: 20, top: 16, right: 20, bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Filter by user',
                style: TextStyle(
                  fontSize: d.font(16),
                  fontWeight: FontWeight.w800,
                ),
              ),
              SizedBox(height: d.height(12)),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('All Users'),
                trailing: _actorIdFilter == null
                    ? Icon(Icons.check, color: AppColors.primary)
                    : null,
                onTap: () {
                  Navigator.pop(ctx);
                  if (_actorIdFilter != null) {
                    _actorIdFilter = null;
                    _resetAndReload();
                  }
                },
              ),
              const Divider(height: 1),
              for (final e in _knownActors.entries) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: InitialsAvatar(name: e.value, size: d.scale(32)),
                  title: Text(e.value),
                  trailing: _actorIdFilter == e.key
                      ? Icon(Icons.check, color: AppColors.primary)
                      : null,
                  onTap: () {
                    Navigator.pop(ctx);
                    if (_actorIdFilter != e.key) {
                      _actorIdFilter = e.key;
                      _resetAndReload();
                    }
                  },
                ),
                const Divider(height: 1),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _pickEntity() {
    final d = context.dimensions;
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: d.insets(left: 20, top: 16, right: 20, bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Filter by entity',
                style: TextStyle(
                  fontSize: d.font(16),
                  fontWeight: FontWeight.w800,
                ),
              ),
              SizedBox(height: d.height(12)),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('All Entities'),
                trailing: _tableFilter == null
                    ? Icon(Icons.check, color: AppColors.primary)
                    : null,
                onTap: () {
                  Navigator.pop(ctx);
                  if (_tableFilter != null) {
                    _tableFilter = null;
                    _resetAndReload();
                  }
                },
              ),
              const Divider(height: 1),
              for (final (table, label) in _tableFilters) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(label),
                  trailing: _tableFilter == table
                      ? Icon(Icons.check, color: AppColors.primary)
                      : null,
                  onTap: () {
                    Navigator.pop(ctx);
                    if (_tableFilter != table) {
                      _tableFilter = table;
                      _resetAndReload();
                    }
                  },
                ),
                const Divider(height: 1),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    final today = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _dateFilter ?? today,
      firstDate: DateTime(2020),
      lastDate: today,
    );
    if (!mounted || picked == null) return;
    setState(() {
      _dateFilter = picked;
      _entries.clear();
      _offset = 0;
      _hasMore = true;
    });
    _loadMore();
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
    final actorLabel = _actorIdFilter == null
        ? 'All Users'
        : (_knownActors[_actorIdFilter] ?? 'User');
    final entityLabel = _tableFilter == null
        ? 'All Entities'
        : (_tableFilters.where((t) => t.$1 == _tableFilter).firstOrNull?.$2 ??
              _tableFilter!);
    final dateLabel = _dateFilter == null ? null : Fmt.date(_dateFilter!);

    return Padding(
      padding: d.insets(left: 16, top: 12, right: 16, bottom: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _FilterPill(
              label: actorLabel,
              selected: _actorIdFilter != null,
              onTap: _pickUser,
            ),
            SizedBox(width: d.width(8)),
            _FilterPill(
              label: entityLabel,
              selected: _tableFilter != null,
              onTap: _pickEntity,
            ),
            SizedBox(width: d.width(8)),
            _FilterPill(
              label: dateLabel ?? 'Date',
              icon: dateLabel == null ? Icons.calendar_today_outlined : null,
              selected: _dateFilter != null,
              onTap: _pickDate,
              onClear: _dateFilter == null
                  ? null
                  : () => setState(() {
                      _dateFilter = null;
                      _resetAndReload();
                    }),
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
          const EmptyState(
            icon: Icons.history_toggle_off,
            title: 'Nothing recorded yet.',
          ),
        ],
      );
    }

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: d.insets(left: 16, top: 4, right: 16, bottom: 32),
      children: [
        AppOutlinedCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = 0; i < _entries.length; i++) ...[
                if (i > 0) const AppOutlinedDivider(),
                _EntryRow(
                  entry: _entries[i],
                  onTap: () => _showChanges(_entries[i]),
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

  void _showChanges(AuditLogEntry entry) {
    final d = context.dimensions;
    final changes = auditLogChangedFields(entry);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        final colors = sheetCtx.colors;
        return SafeArea(
          child: Padding(
            padding: d.insets(left: 20, top: 16, right: 20, bottom: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  describeAuditLogEntry(entry),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: d.font(14.5),
                    color: colors.textPrimary,
                  ),
                ),
                SizedBox(height: d.height(4)),
                Text(
                  Fmt.istDateTime(entry.createdAt),
                  style: TextStyle(
                    color: colors.textTertiary,
                    fontSize: d.font(12),
                  ),
                ),
                SizedBox(height: d.height(14)),
                if (changes.isEmpty)
                  Text(
                    'No field-level changes to show.',
                    style: TextStyle(color: colors.textSecondary),
                  )
                else
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: d.height(300)),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: changes.length,
                      separatorBuilder: (_, index) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final c = changes[i];
                        return Padding(
                          padding: EdgeInsets.symmetric(vertical: d.height(8)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                c.field,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: d.font(13),
                                  color: colors.textPrimary,
                                ),
                              ),
                              if (c.oldValue != null)
                                Text(
                                  '${c.oldValue} → ${c.newValue ?? '—'}',
                                  style: TextStyle(
                                    color: colors.textSecondary,
                                    fontSize: d.font(12.5),
                                  ),
                                )
                              else if (c.newValue != null)
                                Text(
                                  c.newValue!,
                                  style: TextStyle(
                                    color: colors.textSecondary,
                                    fontSize: d.font(12.5),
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

// ── Filter pill ───────────────────────────────────────────────────────────────

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.onClear,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: d.height(38),
        padding: EdgeInsets.symmetric(horizontal: d.width(14)),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : colors.card,
          borderRadius: BorderRadius.circular(d.scale(99)),
          border: Border.all(
            color: selected ? AppColors.primary : colors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : colors.textPrimary,
                fontSize: d.font(13),
                fontWeight: FontWeight.w600,
              ),
            ),
            SizedBox(width: d.width(4)),
            if (onClear != null)
              GestureDetector(
                onTap: onClear,
                child: Icon(
                  Icons.close_rounded,
                  size: d.scale(14),
                  color: selected ? Colors.white : colors.textTertiary,
                ),
              )
            else if (icon != null)
              Icon(
                icon,
                size: d.scale(14),
                color: selected ? Colors.white : colors.textSecondary,
              )
            else
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: d.scale(16),
                color: selected ? Colors.white : colors.textSecondary,
              ),
          ],
        ),
      ),
    );
  }
}

// ── Entry row ─────────────────────────────────────────────────────────────────

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry, required this.onTap});

  final AuditLogEntry entry;
  final VoidCallback onTap;

  /// Two initials from the actor name, or '?' if unknown.
  String get _initials {
    final name = entry.actorName.trim();
    if (name.isEmpty) return '?';
    return name;
  }

  /// Detail line below the sentence:
  /// entity info · amount · "dd MMM yyyy, hh:mm am/pm"
  String _detail() {
    final data = entry.newData ?? entry.oldData ?? {};
    final parts = <String>[];

    switch (entry.tableName) {
      case 'loads':
        final customer = data['customer_name'] as String?;
        final qty = data['quantity'];
        final unit = data['unit'] as String?;
        if (customer != null && customer.isNotEmpty) parts.add(customer);
        if (qty != null && unit != null) {
          parts.add('${qty is num ? qty.toStringAsFixed(1) : qty} $unit');
        }
      case 'payments':
        final customer = data['customer_name'] as String?;
        final amount = data['amount'];
        if (customer != null && customer.isNotEmpty) parts.add(customer);
        if (amount != null) {
          final num? n = amount is num ? amount : num.tryParse('$amount');
          if (n != null) parts.add('₹ ${n.toStringAsFixed(0)}');
        }
      case 'expenses':
        final title = data['title'] as String?;
        final amount = data['amount'];
        if (title != null && title.isNotEmpty) parts.add(title);
        if (amount != null) {
          final num? n = amount is num ? amount : num.tryParse('$amount');
          if (n != null) parts.add('₹ ${n.toStringAsFixed(0)}');
        }
      case 'products':
        final rate = data['default_rate'];
        final unit = data['unit'] as String?;
        if (rate != null) {
          final num? n = rate is num ? rate : num.tryParse('$rate');
          if (n != null) parts.add('₹ ${n.toStringAsFixed(0)}');
        }
        if (unit != null && unit.isNotEmpty) parts.add(unit);
      default:
        break;
    }

    parts.add(Fmt.istDateTime(entry.createdAt));
    return parts.join(' · ');
  }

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
            // Initials avatar
            InitialsAvatar(name: _initials, size: d.scale(36)),
            SizedBox(width: d.width(12)),
            // Text block
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Rich-text sentence: actor bold, identifiers bold
                  _SentenceText(entry: entry),
                  SizedBox(height: d.height(3)),
                  // Detail line
                  Text(
                    _detail(),
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: d.font(12.5),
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

/// Renders the audit sentence with the actor name and record identifier
/// in bold, and the verb in normal weight — matching the reference style.
class _SentenceText extends StatelessWidget {
  const _SentenceText({required this.entry});
  final AuditLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;

    final actor = entry.actorName.trim().isEmpty
        ? 'Someone'
        : entry.actorName.trim();
    final verb = switch (entry.action) {
      AuditAction.insert => 'added',
      AuditAction.update => 'updated',
      AuditAction.softDelete => 'deleted',
      AuditAction.restore => 'restored',
    };
    final noun = _noun(entry.tableName);
    final identifier = _identifier(entry);

    // Build as a RichText with actor bold, verb normal, noun normal,
    // identifier bold (e.g. #CH-2048).
    final spans = <InlineSpan>[
      TextSpan(
        text: actor,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      TextSpan(text: ' $verb $noun'),
      if (identifier != null)
        TextSpan(
          text: ' $identifier',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
    ];

    return RichText(
      text: TextSpan(
        style: TextStyle(
          color: colors.textPrimary,
          fontSize: d.font(14),
          height: 1.35,
        ),
        children: spans,
      ),
    );
  }

  static String _noun(String table) => switch (table) {
    'loads' => 'load',
    'payments' => 'payment',
    'customers' => 'customer',
    'trucks' => 'truck',
    'products' => 'product',
    'expenses' => 'expense',
    'labour' => 'worker',
    'salary_payments' => 'salary payment',
    _ => table.replaceAll('_', ' '),
  };

  static String? _identifier(AuditLogEntry entry) {
    final data = entry.newData ?? entry.oldData;
    if (data == null) return null;
    return switch (entry.tableName) {
      'loads' => _fmt(data['challan_number']),
      'payments' => _fmt(data['receipt_number']),
      'expenses' =>
        _fmt(data['title'])?.isNotEmpty == true ? _fmt(data['title']) : null,
      'products' => _fmt(data['name']),
      'customers' => _fmt(data['name']),
      'trucks' => _fmt(data['number']),
      'labour' => _fmt(data['name']),
      'salary_payments' => null,
      _ => null,
    };
  }

  static String? _fmt(Object? v) {
    if (v is! String) return null;
    final s = v.trim();
    return s.isEmpty ? null : s;
  }
}
