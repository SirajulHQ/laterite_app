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
import '../../auth/controller/auth_scope.dart';
import '../../auth/model/auth_session.dart';
import '../../auth/model/permissions.dart';
import '../controller/admin_api.dart';
import '../model/admin_quarry.dart';
import '../model/admin_user.dart';
import '../model/admin_user_filters.dart';
import '../widgets/admin_user_widgets.dart';
import 'user_form_page.dart';

/// One account: profile, this month's entries, last sign-in, the quarry it
/// is assigned to, and Edit / Deactivate / Delete.
class UserDetailPage extends StatefulWidget {
  const UserDetailPage({super.key, required this.user, required this.quarries});

  final AdminUser user;
  final List<AdminQuarry> quarries;

  @override
  State<UserDetailPage> createState() => _UserDetailPageState();
}

class _UserDetailPageState extends State<UserDetailPage>
    with AdminOnlyGuard<UserDetailPage> {
  late final AdminApi _api = AdminApi(Supabase.instance.client);
  late AdminUser _user = widget.user;
  bool _busy = false;

  bool get _isSelf => AuthScope.of(context).session?.userId == _user.id;
  bool get _isAdmin => _user.role == AppRole.admin;

  /// Reloads this account after a change made here or on the edit page.
  Future<void> _reload() async {
    try {
      final users = await _api.listAllUsers();
      final fresh = users.where((u) => u.id == _user.id).firstOrNull;
      if (!mounted) return;
      if (fresh == null) {
        Navigator.pop(context, true);
        return;
      }
      setState(() => _user = fresh);
    } catch (_) {
      // The edit itself succeeded; a stale header is not worth an error.
    }
  }

  Future<void> _edit() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        // The form loads every quarry itself: [widget.quarries] may be only
        // this user's own (when opened from a quarry's page).
        builder: (_) => UserFormPage(editing: _user),
      ),
    );
    if (saved == true && mounted) await _reload();
  }

  Future<void> _toggleActive() async {
    final makeActive = !_user.isActive;
    final name = _user.name.isEmpty ? 'this user' : _user.name;
    final confirmed = await confirmActionDialog(
      context,
      title: makeActive ? 'Reactivate $name?' : 'Deactivate $name?',
      message: makeActive
          ? 'Sign-in access will be restored immediately. Their past '
                'activity and entries are unchanged.'
          : 'Sign-in access will be paused immediately. Past activity logs '
                'and entries remain preserved.',
      confirmLabel: makeActive ? 'Reactivate User' : 'Deactivate User',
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
      final result = await _api.setUserActive(
        userId: _user.id,
        isActive: makeActive,
      );
      if (!mounted) return;
      setState(() => _user = _user.copyWith(isActive: result.user.isActive));
      if (result.warning != null) {
        ToastificationHelper.showWarning(context, result.warning!);
      } else {
        ToastificationHelper.showSuccess(
          context,
          makeActive ? 'User reactivated' : 'User deactivated',
        );
      }
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final name = _user.name.isEmpty ? 'this user' : _user.name;
    final confirmed = await confirmActionDialog(
      context,
      title: 'Delete $name?',
      message:
          'This will permanently remove the user account and sign-in access. '
          'This action cannot be undone.',
      confirmLabel: 'Delete User',
      icon: Icons.person_remove_outlined,
      iconColor: AppColors.onErrorContainer,
      iconBackground: AppColors.errorContainer,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await _api.deleteUser(_user.id);
      if (!mounted) return;
      ToastificationHelper.showSuccess(context, 'User deleted');
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    // Admin accounts can only be edited by their owner (and never deleted).
    final canEdit = !_isAdmin || _isSelf;
    final canManage = !_isAdmin && !_isSelf;

    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: context.colors.background,
        appBar: SlateAppBar(
          title: _user.name.isEmpty ? 'User' : _user.name,
          titleFontSize: 17,
          titleSpacing: 0,
          toolbarHeight: d.height(56, minScale: 0.9),
          actions: [
            if (canEdit)
              IconButton(
                tooltip: 'Edit',
                onPressed: _busy ? null : _edit,
                icon: const Icon(Icons.edit_outlined),
              ),
          ],
        ),
        body: ListView(
          padding: d.insets(left: 16, top: 16, right: 16, bottom: 32),
          children: [
            _HeaderCard(user: _user),
            SizedBox(height: d.height(16)),
            Row(
              children: [
                Expanded(child: _EntriesBox(user: _user)),
                SizedBox(width: d.width(12)),
                Expanded(child: _LastSignInBox(user: _user)),
              ],
            ),
            SizedBox(height: d.height(16)),
            _QuarriesCard(user: _user, quarries: widget.quarries),
            SizedBox(height: d.height(16)),
            if (_busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              if (canEdit)
                _ActionButton(
                  icon: Icons.edit_outlined,
                  label: _isAdmin ? 'Edit Account' : 'Edit User & Quarry',
                  onTap: _edit,
                ),
              if (canManage) ...[
                SizedBox(height: d.height(10)),
                Row(
                  children: [
                    Expanded(
                      child: _ActionButton(
                        icon: _user.isActive
                            ? Icons.pause_circle_outline
                            : Icons.play_circle_outline,
                        label: _user.isActive ? 'Deactivate' : 'Reactivate',
                        onTap: _toggleActive,
                        subtle: _user.isActive,
                        filled: !_user.isActive,
                      ),
                    ),
                    SizedBox(width: d.width(10)),
                    Expanded(
                      child: _ActionButton(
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
          ],
        ),
      ),
    );
  }
}

// ── Header ────────────────────────────────────────────────────────────────────

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({required this.user});

  final AdminUser user;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final meta = [
      if (user.phone.isNotEmpty) AdminUserFilters.displayPhone(user.phone),
      if (user.createdAt != null) 'Joined ${Fmt.quarryDate(user.createdAt!)}',
    ].join(' · ');
    return AppOutlinedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AdminUserAvatar(
                name: user.name,
                role: user.role,
                size: 48,
                // Slate for a live account, grey once it is paused.
                solid: user.isActive,
              ),
              SizedBox(width: d.width(12)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.name.isEmpty ? 'Unnamed user' : user.name,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: d.font(17),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: d.height(2)),
                    Text(
                      AdminUserFilters.roleLabel(user.role),
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: d.font(13.5),
                      ),
                    ),
                  ],
                ),
              ),
              AdminActivePill(active: user.isActive),
            ],
          ),
          if (meta.isNotEmpty) ...[
            Padding(
              padding: EdgeInsets.symmetric(vertical: d.height(12)),
              child: const AppOutlinedDivider(),
            ),
            Text(
              meta,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: d.font(13.5),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ── KPI boxes ─────────────────────────────────────────────────────────────────

class _KpiBox extends StatelessWidget {
  const _KpiBox({
    required this.label,
    required this.value,
    required this.caption,
  });

  final String label;
  final String value;
  final String caption;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return AppOutlinedCard(
      padding: d.insets(left: 14, top: 14, right: 14, bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: d.font(12.5),
              fontWeight: FontWeight.w600,
            ),
          ),
          SizedBox(height: d.height(4)),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: d.font(19),
              fontWeight: FontWeight.w700,
            ),
          ),
          SizedBox(height: d.height(2)),
          Text(
            caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: d.font(12.5),
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _EntriesBox extends StatelessWidget {
  const _EntriesBox({required this.user});

  final AdminUser user;

  @override
  Widget build(BuildContext context) {
    final month = DateFormat('MMM yyyy').format(QuarryTime.today());
    final entries = user.monthEntries;
    return _KpiBox(
      label: '$month Entries',
      value: entries == null ? '—' : '$entries',
      caption: user.isActive ? 'Loads & expenses' : 'Account paused',
    );
  }
}

class _LastSignInBox extends StatelessWidget {
  const _LastSignInBox({required this.user});

  final AdminUser user;

  @override
  Widget build(BuildContext context) {
    final at = user.lastSignInAt;
    if (at == null) {
      return const _KpiBox(
        label: 'Last Sign-in',
        value: 'Never',
        caption: 'Not signed in yet',
      );
    }
    return _KpiBox(
      label: 'Last Sign-in',
      value: lastSignInValue(at, QuarryTime.today()),
      caption: lastSignInCaption(at, QuarryTime.today()),
    );
  }
}

// ── Assigned quarry ───────────────────────────────────────────────────────────

class _QuarriesCard extends StatelessWidget {
  const _QuarriesCard({required this.user, required this.quarries});

  final AdminUser user;
  final List<AdminQuarry> quarries;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final admin = user.role == AppRole.admin;
    final assigned = admin
        ? quarries
        : quarries.where((q) => q.id == user.quarryId).toList();
    final count = assigned.length;
    return AppOutlinedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  admin ? 'Quarries' : 'Assigned Quarry',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: d.font(17),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                admin
                    ? 'All $count'
                    : '$count ${count == 1 ? 'quarry' : 'quarries'}',
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: d.font(12.5),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          if (assigned.isEmpty)
            Padding(
              padding: EdgeInsets.only(top: d.height(12)),
              child: Text(
                user.quarryName ?? 'No quarry assigned',
                style: TextStyle(color: colors.textSecondary),
              ),
            ),
          for (final (i, q) in assigned.indexed) ...[
            if (i > 0) const AppOutlinedDivider(),
            Padding(
              padding: EdgeInsets.symmetric(vertical: d.height(12)),
              child: Row(
                children: [
                  const AdminQuarryIcon(),
                  SizedBox(width: d.width(12)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          q.name.isEmpty ? 'Unnamed quarry' : q.name,
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: d.font(15),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (q.address.isNotEmpty)
                          Text(
                            q.address,
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: d.font(13),
                            ),
                          ),
                      ],
                    ),
                  ),
                  AdminActivePill(active: q.isActive),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ── Buttons ───────────────────────────────────────────────────────────────────

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
    this.subtle = false,
    this.filled = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;

  /// Lighter outline, as on the Deactivate button.
  final bool subtle;

  /// Solid slate, as on the Reactivate button.
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final color = destructive
        ? AppColors.warn
        : (filled ? Colors.white : colors.textPrimary);
    return SizedBox(
      height: d.touchHeight(48),
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: d.scale(18)),
        label: Text(
          label,
          style: TextStyle(fontSize: d.font(14), fontWeight: FontWeight.w600),
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: color,
          backgroundColor: filled ? AppColors.primary : colors.card,
          side: BorderSide(
            color: destructive
                ? AppColors.warn
                : filled
                ? AppColors.primary
                : (subtle ? AppColors.cardOutline : colors.textPrimary),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
        ),
      ),
    );
  }
}

/// The Last Sign-in figure: the IST time for today or yesterday, otherwise
/// the IST date ("18 Dec", with the year when it is not this year).
String lastSignInValue(DateTime at, DateTime today) {
  final days = today.difference(QuarryTime.dayOfInstant(at)).inDays;
  final ist = QuarryTime.calendar(at);
  if (days <= 1) return DateFormat('hh:mm a').format(ist);
  return ist.year == today.year
      ? DateFormat('dd MMM').format(ist)
      : DateFormat('dd MMM yyyy').format(ist);
}

/// "Today", "Yesterday" or "11 days ago" on the quarry (IST) calendar.
String lastSignInCaption(DateTime at, DateTime today) {
  final days = today.difference(QuarryTime.dayOfInstant(at)).inDays;
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  return '$days days ago';
}
