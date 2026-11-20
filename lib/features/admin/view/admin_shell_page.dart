import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/controller/auth_scope.dart';
import '../../auth/model/permissions.dart';
import '../../auth/view/change_password_page.dart';
import '../../auth/view/login_page.dart' show LoginPage;
import '../controller/admin_api.dart';
import '../model/admin_quarry.dart';
import 'quarry_detail_page.dart';
import 'quarry_form_page.dart';

/// The `admin` role's whole app: a list of every quarry on the platform,
/// with "New quarry" to create one. There is no quarry navigation here —
/// an admin has no quarry of their own and never gets a `QuarryRepository`
/// (see `RepositoryGate`'s doc comment) — every action instead goes through
/// one of the nine admin Edge Functions via [AdminApi].
///
/// `AdminOnlyGuard` is the second line of defence: `SplashPage`/`LoginPage`
/// already only ever construct this for an `admin` session, but this pops
/// with a toast if it's somehow reached any other way.
class AdminShellPage extends StatefulWidget {
  const AdminShellPage({super.key});

  @override
  State<AdminShellPage> createState() => _AdminShellPageState();
}

class _AdminShellPageState extends State<AdminShellPage>
    with AdminOnlyGuard<AdminShellPage> {
  // Lazy on purpose: `Supabase.instance` throws if `Supabase.initialize`
  // was never called (e.g. a widget test with no real backend). Deferring
  // construction to first use means that only ever happens inside _load()'s
  // own try/catch, never at State construction — which AdminOnlyGuard's
  // pop-before-first-frame couldn't prevent in time either way.
  late final AdminApi _api = AdminApi(Supabase.instance.client);

  bool _loadStarted = false;
  List<AdminQuarry>? _quarries;
  String? _loadError;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loadStarted) return;
    if (!Permissions.of(context).isAdmin) return;
    _loadStarted = true;
    _load();
  }

  /// Loads the quarry list. Returns the error if it failed (null on success),
  /// so a caller can decide whether to tell the user.
  ///
  /// A failure only turns into the full-screen error state when there is
  /// nothing on screen yet; a list that is already showing is kept. (It used
  /// to be replaced by the error.)
  Future<Object?> _load() async {
    try {
      final quarries = await _api.listQuarries();
      if (!mounted) return null;
      setState(() {
        _quarries = quarries;
        _loadError = null;
      });
      return null;
    } catch (error) {
      if (!mounted) return null;
      if (_quarries == null) {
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

  Future<void> _openCreateQuarry() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const QuarryFormPage()),
    );
    // The create flow ends on QuarryDetailPage, not back here directly, but
    // by the time the whole stack unwinds back to this screen something may
    // well have changed — refetch rather than trust whatever this screen
    // last had in memory.
    if (mounted) _load();
  }

  Future<void> _openQuarry(AdminQuarry quarry) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => QuarryDetailPage(quarry: quarry)),
    );
    if (mounted) _load();
  }

  Future<void> _confirmLogout() async {
    final confirmed = await confirmDialog(
      context,
      title: 'Log out',
      message: 'You will need your phone number and password to sign in again.',
      confirmLabel: 'Log out',
      destructive: false,
    );
    if (!confirmed || !mounted) return;
    await AuthScope.read(context).logout();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin'),
        actions: [
          PopupMenuButton<_AdminMenuAction>(
            icon: const Icon(Icons.more_vert),
            onSelected: (action) {
              switch (action) {
                case _AdminMenuAction.changePassword:
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const ChangePasswordPage(),
                    ),
                  );
                case _AdminMenuAction.logout:
                  _confirmLogout();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: _AdminMenuAction.changePassword,
                child: Text('Change password'),
              ),
              PopupMenuItem(
                value: _AdminMenuAction.logout,
                child: Text('Log out'),
              ),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openCreateQuarry,
        icon: const Icon(Icons.add),
        label: const Text('New quarry'),
      ),
      body: RefreshIndicator(onRefresh: _refresh, child: _buildBody()),
    );
  }

  Widget _buildBody() {
    final quarries = _quarries;
    // The error state is for "nothing has loaded yet"; once there is a list, a
    // failed reload leaves it alone (and a toast says why).
    if (quarries == null && _loadError != null) {
      return ListView(
        children: [
          SizedBox(height: (Dimensions.height10 * 4)),
          EmptyState(
            icon: Icons.error_outline,
            title: 'Could not load quarries',
            message: _loadError,
          ),
        ],
      );
    }
    if (quarries == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (quarries.isEmpty) {
      return ListView(
        children: [
          SizedBox(height: (Dimensions.height10 * 4)),
          EmptyState(
            icon: Icons.terrain_outlined,
            title: 'No quarries yet',
            message: 'Create the first one to get started.',
            action: ElevatedButton.icon(
              onPressed: _openCreateQuarry,
              icon: const Icon(Icons.add),
              label: const Text('New Quarry'),
            ),
          ),
        ],
      );
    }

    return ListView.separated(
      padding: EdgeInsets.fromLTRB(
        (Dimensions.width10 * 1.6),
        (Dimensions.height10 * 0.8),
        (Dimensions.width10 * 1.6),
        (Dimensions.height10 * 9.6),
      ),
      itemCount: quarries.length,
      separatorBuilder: (_, _) => SizedBox(height: Dimensions.height10),
      itemBuilder: (_, i) => _QuarryTile(
        quarry: quarries[i],
        onTap: () => _openQuarry(quarries[i]),
      ),
    );
  }
}

enum _AdminMenuAction { changePassword, logout }

class _QuarryTile extends StatelessWidget {
  const _QuarryTile({required this.quarry, required this.onTap});

  final AdminQuarry quarry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dimmed = !quarry.isActive;
    return Opacity(
      // Visibly dimmed when inactive, rather than a badge being the only
      // signal — a quarry nobody can sign in to should look obviously
      // different at a glance, not just on close reading.
      opacity: dimmed ? 0.55 : 1,
      child: InkWell(
        borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
        onTap: onTap,
        child: SectionCard(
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
                        Expanded(
                          child: Text(
                            quarry.name.isEmpty
                                ? 'Unnamed quarry'
                                : quarry.name,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: colors.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        SizedBox(width: (Dimensions.width10 * 0.8)),
                        _statusBadge(quarry.isActive),
                      ],
                    ),
                    SizedBox(height: (Dimensions.height10 * 0.4)),
                    Text(
                      '${quarry.userCount ?? 0} user(s) · '
                      '${quarry.superuserCount ?? 0} superuser(s)',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: (Dimensions.font16 * 0.78125),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: colors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusBadge(bool isActive) {
    final color = isActive ? AppColors.ok : AppColors.warn;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(Dimensions.radius20),
      ),
      child: Text(
        isActive ? 'Active' : 'Inactive',
        style: TextStyle(
          color: color,
          fontSize: (Dimensions.font16 * 0.65),
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
