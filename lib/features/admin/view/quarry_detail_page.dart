import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/quarry_time.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../controller/admin_api.dart';
import '../model/admin_quarry.dart';
import '../model/admin_quarry_filters.dart';
import '../model/admin_user.dart';
import '../model/admin_user_filters.dart';
import '../utils/admin_validators.dart';
import '../widgets/admin_user_widgets.dart';
import 'quarry_form_page.dart';
import 'user_detail_page.dart';
import 'user_form_page.dart';

/// One quarry: owner and contact, this month's sales and expenses, its staff,
/// and Edit / Deactivate / Delete.
class QuarryDetailPage extends StatefulWidget {
  const QuarryDetailPage({super.key, required this.quarry});

  final AdminQuarry quarry;

  @override
  State<QuarryDetailPage> createState() => _QuarryDetailPageState();
}

class _QuarryDetailPageState extends State<QuarryDetailPage>
    with AdminOnlyGuard<QuarryDetailPage> {
  late final AdminApi _api = AdminApi(Supabase.instance.client);

  late AdminQuarry _quarry = widget.quarry;
  bool _loadStarted = false;
  List<AdminUser>? _users;
  String? _loadError;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loadStarted) return;
    if (!Permissions.of(context).isAdmin) return;
    _loadStarted = true;
    _load();
  }

  /// Staff from list-users; owner and month figures from list-quarries (the
  /// quarry passed in may be a freshly created row without them).
  Future<Object?> _load() async {
    try {
      final results = await Future.wait([
        _api.listUsers(_quarry.id),
        _api.listQuarries(),
      ]);
      if (!mounted) return null;
      final users = results[0] as ({AdminQuarry quarry, List<AdminUser> users});
      final fresh = (results[1] as List<AdminQuarry>)
          .where((q) => q.id == _quarry.id)
          .firstOrNull;
      setState(() {
        _quarry =
            fresh ??
            _quarry.copyWith(
              name: users.quarry.name,
              isActive: users.quarry.isActive,
            );
        _users = users.users;
        _loadError = null;
      });
      return null;
    } catch (error) {
      if (!mounted) return null;
      if (_users == null) {
        setState(() => _loadError = friendlyErrorMessage(error));
      }
      return error;
    }
  }

  /// Pull-to-refresh: keeps the page on a failure and shows ONE toast.
  Future<void> _refresh() async {
    final error = await _load();
    if (error != null && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<void> _edit() async {
    final updated = await Navigator.push<AdminQuarry>(
      context,
      MaterialPageRoute(builder: (_) => QuarryFormPage(editing: _quarry)),
    );
    if (updated != null && mounted) {
      setState(
        () => _quarry = _quarry.copyWith(
          name: updated.name,
          address: updated.address,
          phone: updated.phone,
          gstin: updated.gstin,
          challanPrefix: updated.challanPrefix,
          ownerName: updated.ownerName,
        ),
      );
      _load();
    }
  }

  Future<void> _toggleActive() async {
    final makeActive = !_quarry.isActive;
    final name = _quarry.name.isEmpty ? 'this quarry' : _quarry.name;
    final confirmed = await confirmActionDialog(
      context,
      title: makeActive ? 'Reactivate $name?' : 'Deactivate $name?',
      message: makeActive
          ? 'Staff can sign in and record loads and expenses here again. '
                'Users you deactivated one by one stay off.'
          : 'Staff will no longer be able to record new loads or expenses '
                'here. Past reports and challans remain preserved.',
      confirmLabel: makeActive ? 'Reactivate Quarry' : 'Deactivate Quarry',
      destructive: false,
      icon: makeActive ? Icons.play_circle_outline : Icons.pause_circle_outline,
      iconColor: makeActive
          ? AppColors.onSuccessContainer
          : AppColors.onAccentContainer,
      iconBackground: makeActive
          ? AppColors.successContainer
          : AppColors.accentContainer,
      confirmColor: AppColors.primary,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      final result = await _api.setQuarryActive(
        quarryId: _quarry.id,
        isActive: makeActive,
      );
      if (!mounted) return;
      setState(
        () => _quarry = _quarry.copyWith(isActive: result.quarry.isActive),
      );
      ToastificationHelper.showSuccess(
        context,
        makeActive ? 'Quarry reactivated' : 'Quarry deactivated',
      );
      _load();
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final name = _quarry.name.isEmpty ? 'this quarry' : _quarry.name;
    final confirmed = await confirmActionDialog(
      context,
      title: 'Delete $name?',
      message:
          'This will permanently remove the quarry, its loads, challans, and '
          'expense records. This action cannot be undone.',
      confirmLabel: 'Delete Quarry',
      icon: Icons.delete_forever_outlined,
      iconColor: AppColors.onErrorContainer,
      iconBackground: AppColors.errorContainer,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await _api.deleteQuarry(_quarry.id);
      if (!mounted) return;
      ToastificationHelper.showSuccess(context, 'Quarry deleted');
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<void> _openUser(AdminUser user) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => UserDetailPage(user: user, quarries: [_quarry]),
      ),
    );
    if (mounted) _load();
  }

  Future<void> _addUser() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => UserFormPage(initialQuarryId: _quarry.id),
      ),
    );
    if (saved == true && mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: context.colors.background,
        appBar: SlateAppBar(
          title: _quarry.name.isEmpty ? 'Quarry' : _quarry.name,
          titleFontSize: 17,
          titleSpacing: 0,
          toolbarHeight: d.height(56, minScale: 0.9),
          actions: [
            IconButton(
              tooltip: 'Edit',
              onPressed: _busy ? null : _edit,
              icon: const Icon(Icons.edit_outlined),
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: d.insets(left: 16, top: 16, right: 16, bottom: 32),
            children: [
              _HeaderCard(quarry: _quarry),
              SizedBox(height: d.height(16)),
              _MonthBoxes(quarry: _quarry),
              SizedBox(height: d.height(16)),
              _StaffCard(
                quarry: _quarry,
                users: _users,
                error: _loadError,
                onOpen: _openUser,
                onAdd: _busy ? null : _addUser,
              ),
              SizedBox(height: d.height(16)),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Center(child: CircularProgressIndicator()),
                )
              else ...[
                AdminActionButton(
                  icon: Icons.edit_outlined,
                  label: 'Edit Quarry Details',
                  onTap: _edit,
                ),
                SizedBox(height: d.height(10)),
                Row(
                  children: [
                    Expanded(
                      child: AdminActionButton(
                        icon: _quarry.isActive
                            ? Icons.pause_circle_outline
                            : Icons.play_circle_outline,
                        label: _quarry.isActive ? 'Deactivate' : 'Reactivate',
                        onTap: _toggleActive,
                        subtle: _quarry.isActive,
                        filled: !_quarry.isActive,
                      ),
                    ),
                    SizedBox(width: d.width(10)),
                    Expanded(
                      child: AdminActionButton(
                        icon: Icons.delete_outline,
                        label: 'Delete',
                        onTap: _delete,
                        destructive: true,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ── Header ────────────────────────────────────────────────────────────────────

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({required this.quarry});

  final AdminQuarry quarry;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return AppOutlinedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AdminQuarryIcon(
                size: 48,
                highlight: true,
                active: quarry.isActive,
              ),
              SizedBox(width: d.width(12)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      quarry.name.isEmpty ? 'Unnamed quarry' : quarry.name,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: d.font(17),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (quarry.address.isNotEmpty) ...[
                      SizedBox(height: d.height(2)),
                      Text(
                        quarry.address,
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: d.font(13.5),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(width: d.width(8)),
              quarry.isActive
                  ? const AdminActivePill(active: true)
                  : const AdminDeactivatedPill(),
            ],
          ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: d.height(12)),
            child: const AppOutlinedDivider(),
          ),
          Text(
            AdminQuarryFilters.ownerLine(
              quarry,
              quarry.phone.isEmpty ? '' : displayQuarryPhone(quarry.phone),
            ),
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: d.font(13.5),
            ),
          ),
          if (quarry.gstin.isNotEmpty || quarry.challanPrefix.isNotEmpty) ...[
            SizedBox(height: d.height(4)),
            Text(
              [
                if (quarry.gstin.isNotEmpty) 'GSTIN ${quarry.gstin}',
                if (quarry.challanPrefix.isNotEmpty)
                  'Challan ${quarry.challanPrefix}',
              ].join(' · '),
              style: TextStyle(
                color: colors.textTertiary,
                fontSize: d.font(12.5),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ── This month ────────────────────────────────────────────────────────────────

class _MonthBoxes extends StatelessWidget {
  const _MonthBoxes({required this.quarry});

  final AdminQuarry quarry;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final month = DateFormat('MMM yyyy').format(QuarryTime.today());
    final active = quarry.isActive;
    final sales = quarry.monthSales;
    final expenses = quarry.monthExpenses;
    final loads = quarry.monthLoadCount ?? 0;
    return Row(
      children: [
        Expanded(
          child: AdminKpiBox(
            label: '$month Sales',
            value: sales == null ? '—' : Fmt.rupees(sales),
            caption: active
                ? '$loads ${loads == 1 ? 'load' : 'loads'} dispatched'
                : 'Quarry deactivated',
            valueColor: active && (sales ?? 0) > 0 ? AppColors.success : null,
          ),
        ),
        SizedBox(width: d.width(12)),
        Expanded(
          child: AdminKpiBox(
            label: '$month Expenses',
            value: expenses == null ? '—' : Fmt.rupees(expenses),
            caption: active
                ? AdminQuarryFilters.expenseCaption(
                    quarry.monthExpenseCategories,
                  )
                : 'Past logs preserved',
            valueColor: active && (expenses ?? 0) > 0 ? AppColors.warn : null,
          ),
        ),
      ],
    );
  }
}

// ── Staff ─────────────────────────────────────────────────────────────────────

class _StaffCard extends StatelessWidget {
  const _StaffCard({
    required this.quarry,
    required this.users,
    required this.error,
    required this.onOpen,
    required this.onAdd,
  });

  final AdminQuarry quarry;
  final List<AdminUser>? users;
  final String? error;
  final ValueChanged<AdminUser> onOpen;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final list = users;
    final muted = TextStyle(
      color: colors.textSecondary,
      fontSize: d.font(13.5),
      height: 1.4,
    );
    return AppOutlinedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Assigned Users',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: d.font(17),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (list != null)
                Text(
                  '${list.length} staff',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: d.font(12.5),
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          SizedBox(height: d.height(8)),
          if (list == null && error != null)
            Text('Could not load users. $error', style: muted)
          else if (list == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
            )
          else if (list.isEmpty)
            Text(
              quarry.isActive
                  ? 'No staff assigned yet.'
                  : 'No staff assigned while this quarry is deactivated. '
                        'Reactivate to resume load and expense entries.',
              style: muted,
            )
          else
            for (final (i, user) in list.indexed) ...[
              if (i > 0) const AppOutlinedDivider(),
              InkWell(
                onTap: () => onOpen(user),
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: d.height(10)),
                  child: Row(
                    children: [
                      AdminUserAvatar(
                        name: user.name,
                        role: user.role,
                        size: 36,
                      ),
                      SizedBox(width: d.width(12)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              user.name.isEmpty ? 'Unnamed user' : user.name,
                              style: TextStyle(
                                color: user.isActive
                                    ? colors.textPrimary
                                    : colors.textTertiary,
                                fontSize: d.font(15),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              [
                                AdminUserFilters.displayPhone(user.phone),
                                if (!user.isActive) 'Inactive',
                              ].join(' · '),
                              style: TextStyle(
                                color: colors.textSecondary,
                                fontSize: d.font(13),
                              ),
                            ),
                          ],
                        ),
                      ),
                      AdminRolePill(role: user.role),
                    ],
                  ),
                ),
              ),
            ],
          if (quarry.isActive && list != null && onAdd != null) ...[
            SizedBox(height: d.height(4)),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                label: const Text('Add User'),
                style: TextButton.styleFrom(
                  foregroundColor: colors.textPrimary,
                  padding: EdgeInsets.zero,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
