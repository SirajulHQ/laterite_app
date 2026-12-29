import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/controller/auth_scope.dart';
import '../../auth/model/permissions.dart';
import '../../auth/view/change_password_page.dart';
import '../../auth/view/login_page.dart' show LoginPage;
import '../controller/admin_api.dart';
import '../model/admin_quarry.dart';
import 'add_user_page.dart';
import 'quarry_detail_page.dart';
import 'quarry_form_page.dart';

enum _AdminTab { overview, users, quarries, settings }

/// Admin home: overview KPIs, quick actions and the quarry list, with
/// bottom tabs for Users, Quarries and Settings.
class AdminShellPage extends StatefulWidget {
  const AdminShellPage({super.key});

  @override
  State<AdminShellPage> createState() => _AdminShellPageState();
}

class _AdminShellPageState extends State<AdminShellPage>
    with AdminOnlyGuard<AdminShellPage> {
  late final AdminApi _api = AdminApi(Supabase.instance.client);

  bool _loadStarted = false;
  List<AdminQuarry>? _quarries;
  String? _loadError;
  _AdminTab _tab = _AdminTab.overview;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loadStarted) return;
    if (!Permissions.of(context).isAdmin) return;
    _loadStarted = true;
    _load();
  }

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
    if (mounted) _load();
  }

  Future<void> _openQuarry(AdminQuarry quarry) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => QuarryDetailPage(quarry: quarry)),
    );
    if (mounted) _load();
  }

  /// A user belongs to a quarry, so "Add User" first asks which one.
  Future<void> _addUser() async {
    final quarries = _quarries;
    if (quarries == null || quarries.isEmpty) {
      ToastificationHelper.showError(context, 'Create a quarry first.');
      return;
    }
    final AdminQuarry? picked;
    if (quarries.length == 1) {
      picked = quarries.first;
    } else {
      picked = await showModalBottomSheet<AdminQuarry>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(
                title: Text(
                  'Select quarry',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              for (final q in quarries)
                ListTile(
                  title: Text(q.name.isEmpty ? 'Unnamed quarry' : q.name),
                  subtitle: q.address.isEmpty ? null : Text(q.address),
                  onTap: () => Navigator.pop(sheetContext, q),
                ),
            ],
          ),
        ),
      );
    }
    if (picked == null || !mounted) return;
    final quarryId = picked.id;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => AddUserPage(quarryId: quarryId)),
    );
    if (mounted) _load();
  }

  Future<void> _confirmLogout() async {
    final confirmed = await confirmActionDialog(
      context,
      title: 'Log out',
      message: 'You will need your phone number and password to sign in again.',
      confirmLabel: 'Log Out',
      destructive: false,
    );
    if (!confirmed || !mounted) return;
    final navigator = Navigator.of(context);
    await AuthScope.read(context).logout();
    navigator.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Scaffold(
      backgroundColor: context.colors.background,
      appBar: SlateAppBar(
        title: 'Admin Console',
        subtitle: AppInfo.adminRegion,
        automaticallyImplyLeading: false,
        toolbarHeight: d.height(66, minScale: 0.9),
        titleSpacing: d.width(16),
        actions: [
          Padding(
            padding: EdgeInsets.only(right: d.width(16)),
            child: Center(
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: d.width(12),
                  vertical: d.height(5),
                ),
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  borderRadius: BorderRadius.circular(d.scale(999)),
                ),
                child: Text(
                  'Admin',
                  style: TextStyle(
                    color: AppColors.onAccent,
                    fontSize: d.font(12),
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: switch (_tab) {
        _AdminTab.settings => _buildSettings(),
        _ => RefreshIndicator(onRefresh: _refresh, child: _buildTabBody()),
      },
      bottomNavigationBar: _buildNavBar(),
    );
  }

  Widget _buildNavBar() {
    final d = context.dimensions;
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.cardOutline)),
      ),
      child: NavigationBarTheme(
        data: NavigationBarThemeData(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          height: d.height(68, minScale: 0.9),
          indicatorColor: const Color(0xFFE6E8EB),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          iconTheme: WidgetStateProperty.all(
            const IconThemeData(color: AppColors.primary),
          ),
          labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => TextStyle(
              fontSize: d.font(11.5),
              color: states.contains(WidgetState.selected)
                  ? AppColors.primary
                  : AppColors.textMuted,
              fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w700
                  : FontWeight.w600,
            ),
          ),
        ),
        child: NavigationBar(
          selectedIndex: _tab.index,
          onDestinationSelected: (i) =>
              setState(() => _tab = _AdminTab.values[i]),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.dashboard_outlined),
              selectedIcon: Icon(Icons.dashboard),
              label: 'Overview',
            ),
            NavigationDestination(
              icon: Icon(Icons.people_outline),
              selectedIcon: Icon(Icons.people),
              label: 'Users',
            ),
            NavigationDestination(
              icon: Icon(Icons.landscape_outlined),
              selectedIcon: Icon(Icons.landscape),
              label: 'Quarries',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings),
              label: 'Settings',
            ),
          ],
        ),
      ),
    );
  }

  /// Loading / error states shared by the data-driven tabs.
  Widget _buildTabBody() {
    final d = context.dimensions;
    final quarries = _quarries;
    if (quarries == null && _loadError != null) {
      return ListView(
        children: [
          SizedBox(height: d.height(40)),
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
    return switch (_tab) {
      _AdminTab.overview => _buildOverview(quarries),
      _AdminTab.users => _buildQuarryList(
        quarries,
        header: 'Users by quarry',
        subtitleBuilder: (q) =>
            '${q.activeUserCount ?? 0} active of ${q.userCount ?? 0} users · '
            '${q.superuserCount ?? 0} superuser(s)',
      ),
      _ => _buildQuarryList(
        quarries,
        header: 'All quarries',
        subtitleBuilder: _quarrySubtitle,
      ),
    };
  }

  String _quarrySubtitle(AdminQuarry q) {
    final users = q.userCount ?? 0;
    final usersLabel = '$users ${users == 1 ? 'user' : 'users'}';
    final parts = [
      if (q.address.isNotEmpty) q.address,
      usersLabel,
      if (q.todaySales != null) '${Fmt.rupees(q.todaySales!)} today',
    ];
    return parts.join(' · ');
  }

  Widget _buildOverview(List<AdminQuarry> quarries) {
    final d = context.dimensions;
    final colors = context.colors;
    final activeUsers = quarries.fold<int>(
      0,
      (sum, q) => sum + (q.activeUserCount ?? 0),
    );
    final todayLogs = quarries.fold<int>(
      0,
      (sum, q) => sum + (q.todayLogCount ?? 0),
    );

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        d.width(16),
        d.height(16),
        d.width(16),
        d.height(24),
      ),
      children: [
        Row(
          children: [
            Expanded(
              child: _KpiBox(
                icon: Icons.landscape_outlined,
                value: '${quarries.length}',
                label: 'Total Quarries',
              ),
            ),
            SizedBox(width: d.width(10)),
            Expanded(
              child: _KpiBox(
                icon: Icons.manage_accounts_outlined,
                value: '$activeUsers',
                label: 'Active Users',
              ),
            ),
            SizedBox(width: d.width(10)),
            Expanded(
              child: _KpiBox(
                icon: Icons.bolt,
                iconColor: AppColors.success,
                value: '$todayLogs',
                label: "Today's Logs",
              ),
            ),
          ],
        ),
        SizedBox(height: d.height(16)),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: d.height(48),
                child: FilledButton.icon(
                  onPressed: _addUser,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: AppColors.onAccent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(d.scale(12)),
                    ),
                    textStyle: TextStyle(
                      fontSize: d.font(14),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  icon: const Icon(Icons.person_add_alt_1_outlined),
                  label: const Text('Add User'),
                ),
              ),
            ),
            SizedBox(width: d.width(12)),
            Expanded(
              child: SizedBox(
                height: d.height(48),
                child: OutlinedButton.icon(
                  onPressed: _openCreateQuarry,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primary,
                    side: const BorderSide(color: AppColors.cardOutline),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(d.scale(12)),
                    ),
                    textStyle: TextStyle(
                      fontSize: d.font(14),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  icon: const Icon(Icons.add_business_outlined),
                  label: const Text('Add Quarry'),
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: d.height(22)),
        Row(
          children: [
            Expanded(
              child: Text(
                'Quarries',
                style: TextStyle(
                  fontSize: d.font(17),
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                ),
              ),
            ),
            InkWell(
              onTap: () => setState(() => _tab = _AdminTab.quarries),
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: d.height(4)),
                child: Text(
                  'Manage all',
                  style: TextStyle(
                    fontSize: d.font(13),
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: d.height(10)),
        if (quarries.isEmpty)
          const EmptyState(
            icon: Icons.terrain_outlined,
            title: 'No quarries yet',
            message: 'Add the first one to get started.',
          )
        else
          for (final q in quarries) ...[
            _QuarryCard(
              quarry: q,
              subtitle: _quarrySubtitle(q),
              onTap: () => _openQuarry(q),
            ),
            SizedBox(height: d.height(10)),
          ],
      ],
    );
  }

  Widget _buildQuarryList(
    List<AdminQuarry> quarries, {
    required String header,
    required String Function(AdminQuarry) subtitleBuilder,
  }) {
    final d = context.dimensions;
    if (quarries.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(height: d.height(40)),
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
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        d.width(16),
        d.height(16),
        d.width(16),
        d.height(24),
      ),
      children: [
        Text(
          header,
          style: TextStyle(
            fontSize: d.font(17),
            fontWeight: FontWeight.w800,
            color: context.colors.textPrimary,
          ),
        ),
        SizedBox(height: d.height(10)),
        for (final q in quarries) ...[
          _QuarryCard(
            quarry: q,
            subtitle: subtitleBuilder(q),
            onTap: () => _openQuarry(q),
          ),
          SizedBox(height: d.height(10)),
        ],
      ],
    );
  }

  Widget _buildSettings() {
    final d = context.dimensions;
    return ListView(
      padding: EdgeInsets.all(d.width(16)),
      children: [
        AppOutlinedCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.lock_outline),
                title: const Text('Change password'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ChangePasswordPage()),
                ),
              ),
              const AppOutlinedDivider(),
              ListTile(
                leading: const Icon(Icons.logout, color: AppColors.warn),
                title: const Text(
                  'Log out',
                  style: TextStyle(color: AppColors.warn),
                ),
                onTap: _confirmLogout,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _KpiBox extends StatelessWidget {
  const _KpiBox({
    required this.icon,
    required this.value,
    required this.label,
    this.iconColor,
  });

  final IconData icon;
  final String value;
  final String label;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return AppOutlinedCard(
      padding: EdgeInsets.symmetric(
        horizontal: d.width(12),
        vertical: d.height(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: d.scale(22), color: iconColor ?? AppColors.primary),
          SizedBox(height: d.height(8)),
          Text(
            value,
            style: TextStyle(
              fontSize: d.font(22),
              fontWeight: FontWeight.w800,
              color: colors.textPrimary,
            ),
          ),
          SizedBox(height: d.height(2)),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: d.font(11.5),
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _QuarryCard extends StatelessWidget {
  const _QuarryCard({
    required this.quarry,
    required this.subtitle,
    required this.onTap,
  });

  final AdminQuarry quarry;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final active = quarry.isActive;
    final pillColor = active ? AppColors.onSuccessContainer : AppColors.warn;
    return AppOutlinedCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  quarry.name.isEmpty ? 'Unnamed quarry' : quarry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: d.font(16),
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
              ),
              SizedBox(width: d.width(8)),
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: d.width(10),
                  vertical: d.height(3),
                ),
                decoration: BoxDecoration(
                  color: active
                      ? AppColors.successContainer
                      : AppColors.warn.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(d.scale(999)),
                ),
                child: Text(
                  active ? 'Active' : 'Inactive',
                  style: TextStyle(
                    fontSize: d.font(11.5),
                    fontWeight: FontWeight.w800,
                    color: pillColor,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: d.height(6)),
          Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: d.font(12.5),
              fontWeight: FontWeight.w500,
              color: colors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
