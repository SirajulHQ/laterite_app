import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/controller/auth_scope.dart';
import '../../auth/model/permissions.dart';
import '../controller/admin_api.dart';
import '../model/admin_quarry.dart';
import '../model/admin_user.dart';
import 'add_user_page.dart';
import 'quarry_form_page.dart';
import 'user_actions_sheet.dart';

/// Quarry info (with Edit + Activate/Deactivate) and its user list.
///
/// `list-users`' own `quarry` echo only carries `{id, name, isActive}`
/// (docs/backend.md §9) — not enough to redraw the address/phone/challan
/// prefix fields — so [quarry] is required from the caller (the admin home
/// list, or a just-created/just-edited quarry, both of which always have
/// the full row) and only `isActive`/`name` are ever refreshed from
/// `list-users`'s partial echo; everything else carries over from
/// whichever full response last produced it (edit, or the initial one).
class QuarryDetailPage extends StatefulWidget {
  const QuarryDetailPage({super.key, required this.quarry});

  final AdminQuarry quarry;

  @override
  State<QuarryDetailPage> createState() => _QuarryDetailPageState();
}

class _QuarryDetailPageState extends State<QuarryDetailPage>
    with AdminOnlyGuard<QuarryDetailPage> {
  // Lazy on purpose — see AdminShellPage's identical field for why.
  late final AdminApi _api = AdminApi(Supabase.instance.client);

  late AdminQuarry _quarry;
  bool _loadStarted = false;
  List<AdminUser>? _users;
  String? _loadError;
  bool _togglingActive = false;

  @override
  void initState() {
    super.initState();
    _quarry = widget.quarry;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loadStarted) return;
    if (!Permissions.of(context).isAdmin) return;
    _loadStarted = true;
    _load();
  }

  /// Loads the quarry and its users. Returns the error if it failed (null on
  /// success), so a caller can decide whether to tell the user.
  ///
  /// A failure only turns the users section into an error when there are no
  /// users on screen yet; a list that is already showing is kept. (It used to
  /// be replaced by the error.)
  Future<Object?> _load() async {
    try {
      final result = await _api.listUsers(_quarry.id);
      if (!mounted) return null;
      setState(() {
        _quarry = _quarry.copyWith(
          name: result.quarry.name,
          isActive: result.quarry.isActive,
        );
        _users = result.users;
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

  /// Pull-to-refresh: keeps the users on a failure and shows ONE toast.
  Future<void> _refresh() async {
    final error = await _load();
    if (error != null && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<void> _editQuarry() async {
    final updated = await Navigator.push<AdminQuarry>(
      context,
      MaterialPageRoute(builder: (_) => QuarryFormPage(editing: _quarry)),
    );
    if (updated != null && mounted) {
      setState(() => _quarry = updated);
    }
  }

  Future<void> _toggleActive(bool makeActive) async {
    final confirmed = await confirmDialog(
      context,
      title: makeActive ? 'Reactivate quarry?' : 'Deactivate quarry?',
      message: makeActive
          ? 'Its users will be able to sign in again.'
          : 'This locks every user of "${_quarry.name}" out immediately — '
                'nobody there will be able to sign in or use an existing '
                'session until it is reactivated.',
      confirmLabel: makeActive ? 'Reactivate' : 'Deactivate',
      destructive: !makeActive,
    );
    if (!confirmed || !mounted) return;

    setState(() => _togglingActive = true);
    try {
      final result = await _api.setQuarryActive(
        quarryId: _quarry.id,
        isActive: makeActive,
      );
      if (!mounted) return;
      setState(() {
        _quarry = result.quarry;
        _togglingActive = false;
      });
      ToastificationHelper.showSuccess(
        context,
        makeActive ? 'Quarry reactivated' : 'Quarry deactivated',
      );
      // Affects every user's ability to sign in — refetch so each row's
      // active/inactive badge is never stale.
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(() => _togglingActive = false);
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<void> _openAddUser() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => AddUserPage(quarryId: _quarry.id)),
    );
    if (mounted) _load();
  }

  Future<void> _openUserActions(AdminUser user) async {
    final selfId = AuthScope.of(context).session?.userId;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => UserActionsSheet(user: user, isSelf: user.id == selfId),
    );
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Quarry'),
        actions: [
          IconButton(
            tooltip: 'Edit',
            icon: const Icon(Icons.edit_outlined),
            onPressed: _editQuarry,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openAddUser,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Add user'),
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
          children: [
            _infoCard(colors),
            SizedBox(height: (Dimensions.height10 * 1.6)),
            Text(
              'Users',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: (Dimensions.font16 * 0.9375),
                color: colors.textPrimary,
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 0.8)),
            ..._usersSection(colors),
          ],
        ),
      ),
    );
  }

  Widget _infoCard(AppThemeColors colors) {
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _quarry.name.isEmpty ? 'Unnamed quarry' : _quarry.name,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: (Dimensions.font16 * 1.0625),
              color: colors.textPrimary,
            ),
          ),
          if (_quarry.address.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: (Dimensions.height10 * 0.4)),
              child: Text(
                _quarry.address,
                style: TextStyle(color: colors.textSecondary),
              ),
            ),
          if (_quarry.phone.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: (Dimensions.height10 * 0.2)),
              child: Text(
                _quarry.phone,
                style: TextStyle(color: colors.textSecondary),
              ),
            ),
          if (_quarry.challanPrefix.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: (Dimensions.height10 * 0.2)),
              child: Text(
                'Challan prefix: ${_quarry.challanPrefix}',
                style: TextStyle(
                  color: colors.textTertiary,
                  fontSize: (Dimensions.font16 * 0.8125),
                ),
              ),
            ),
          const Divider(height: 24),
          Row(
            children: [
              Expanded(
                child: Text(
                  _quarry.isActive ? 'Active' : 'Inactive',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: _quarry.isActive ? AppColors.ok : AppColors.warn,
                  ),
                ),
              ),
              _togglingActive
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.2),
                    )
                  : Switch(value: _quarry.isActive, onChanged: _toggleActive),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _usersSection(AppThemeColors colors) {
    // The error is for "no users have loaded yet"; once there is a list, a
    // failed reload leaves it alone (and a toast says why).
    if (_users == null && _loadError != null) {
      return [
        EmptyState(
          icon: Icons.error_outline,
          title: 'Could not load users',
          message: _loadError,
        ),
      ];
    }
    final users = _users;
    if (users == null) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (users.isEmpty) {
      return const [
        EmptyState(icon: Icons.people_outline, title: 'No users yet'),
      ];
    }
    return [
      for (final user in users)
        Padding(
          padding: EdgeInsets.only(bottom: Dimensions.height10),
          child: _UserTile(user: user, onTap: () => _openUserActions(user)),
        ),
    ];
  }
}

class _UserTile extends StatelessWidget {
  const _UserTile({required this.user, required this.onTap});

  final AdminUser user;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Opacity(
      opacity: user.isActive ? 1 : 0.55,
      child: InkWell(
        borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
        onTap: onTap,
        child: SectionCard(
          padding: EdgeInsets.symmetric(
            horizontal: (Dimensions.width10 * 1.4),
            vertical: (Dimensions.height10 * 1.1),
          ),
          child: Row(
            children: [
              InitialsAvatar(name: user.name),
              SizedBox(width: (Dimensions.width10 * 1.2)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.name.isEmpty ? user.phone : user.name,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                    Text(
                      user.phone,
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: (Dimensions.font16 * 0.78125),
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(Dimensions.radius20),
                    ),
                    child: Text(
                      user.role.name == 'superuser' ? 'Superuser' : 'User',
                      style: const TextStyle(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w700,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  SizedBox(height: (Dimensions.height10 * 0.3)),
                  Text(
                    user.isActive ? 'Active' : 'Inactive',
                    style: TextStyle(
                      color: user.isActive ? AppColors.ok : AppColors.warn,
                      fontSize: (Dimensions.font16 * 0.6875),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
