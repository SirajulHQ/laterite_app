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
import 'admin_quarries_tab.dart';
import 'admin_users_tab.dart';
import 'quarry_detail_page.dart';
import 'quarry_form_page.dart';
import 'user_form_page.dart';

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

  /// The form picks the user's quarry itself.
  Future<void> _addUser() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => UserFormPage(quarries: _quarries)),
    );
    if (saved == true && mounted) _load();
  }

  Future<void> _confirmLogout() async {
    final confirmed = await confirmActionDialog(
      context,
      title: 'Log out',
      message: 'You will need your phone number and password to sign in again.',
      confirmLabel: 'Log Out',
      icon: Icons.logout_rounded,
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
        title: switch (_tab) {
          _AdminTab.overview => 'Admin Console',
          _AdminTab.users => 'Users',
          _AdminTab.quarries => 'Quarries',
          _AdminTab.settings => 'Admin Settings',
        },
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
        _AdminTab.users => AdminUsersTab(quarries: _quarries),
        _AdminTab.quarries => AdminQuarriesTab(
          quarries: _quarries,
          loadError: _loadError,
          onRefresh: _refresh,
          onOpen: _openQuarry,
          onAdd: _openCreateQuarry,
        ),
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

  /// Loading / error states for the Overview tab.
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
    return _buildOverview(quarries);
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

  /// Admin Settings. Every row describes how the platform actually behaves;
  /// nothing here is a toggle the server does not enforce.
  Widget _buildSettings() {
    final d = context.dimensions;
    final session = AuthScope.of(context).session;
    final name = session?.name.trim() ?? '';
    return ListView(
      padding: d.insets(left: 16, top: 16, right: 16, bottom: 32),
      children: [
        _ProfileCard(name: name.isEmpty ? 'Admin' : name),
        const _SettingsSectionLabel('Regional & Billing'),
        AppOutlinedCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              const _SettingsRow(
                title: 'Default Currency',
                subtitle: 'Indian Rupee (₹)',
                value: 'INR',
              ),
              const AppOutlinedDivider(),
              _SettingsRow(
                title: 'Challan Prefix',
                subtitle: 'Set per quarry · new quarries start at LQ',
                value: 'LQ-',
                onTap: () => setState(() => _tab = _AdminTab.quarries),
              ),
              const AppOutlinedDivider(),
              const _SettingsRow(
                title: 'Auto-generate Challan',
                subtitle: 'Opens the printable challan after each new load',
                checked: true,
              ),
            ],
          ),
        ),
        const _SettingsSectionLabel('Security & Retention'),
        AppOutlinedCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              const _SettingsRow(
                title: 'Require Admin Approval',
                subtitle: 'Permanent deletions are admin-only and confirmed',
                checked: true,
              ),
              const AppOutlinedDivider(),
              const _SettingsRow(
                title: 'Trash Retention',
                subtitle: 'Deleted items can be restored for this long',
                value: '30 days',
              ),
              const AppOutlinedDivider(),
              const _SettingsRow(
                title: 'Daily Cloud Backup',
                subtitle: 'Encrypted every night at 02:00 IST',
                checked: true,
              ),
              const AppOutlinedDivider(),
              _SettingsRow(
                title: 'Change Password',
                subtitle: 'Update your admin sign-in password',
                chevron: true,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ChangePasswordPage()),
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: d.height(24)),
        SizedBox(
          height: d.touchHeight(50),
          child: OutlinedButton.icon(
            key: const ValueKey('admin-settings-logout'),
            onPressed: _confirmLogout,
            icon: Icon(Icons.logout_rounded, size: d.scale(19)),
            label: Text(
              'Logout',
              style: TextStyle(
                fontSize: d.font(14.5),
                fontWeight: FontWeight.w600,
              ),
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.warn,
              backgroundColor: context.colors.card,
              side: const BorderSide(color: AppColors.warn),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return AppOutlinedCard(
      child: Row(
        children: [
          InitialsAvatar(
            name: name,
            size: d.scale(48),
            background: AppColors.primary,
            foreground: Colors.white,
          ),
          SizedBox(width: d.width(14)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: d.font(16.5),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: d.height(2)),
                Text(
                  'Super Admin · ${AppInfo.adminRegion}',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: d.font(13.5),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: d.width(8)),
          Container(
            padding: d.insets(left: 10, top: 4, right: 10, bottom: 4),
            decoration: BoxDecoration(
              color: AppColors.accentContainer,
              borderRadius: BorderRadius.circular(AppRadii.full),
            ),
            child: Text(
              'Verified',
              style: TextStyle(
                color: AppColors.onAccentContainer,
                fontSize: d.font(12),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsSectionLabel extends StatelessWidget {
  const _SettingsSectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Padding(
      padding: d.insets(left: 4, top: 22, right: 4, bottom: 10),
      child: Text(
        text,
        style: TextStyle(
          color: context.colors.textSecondary,
          fontSize: d.font(13.5),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// One settings line: title and caption, then a value, an amber tick for
/// built-in behaviour, or a chevron for a page to open.
class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.title,
    required this.subtitle,
    this.value,
    this.checked = false,
    this.chevron = false,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final String? value;
  final bool checked;
  final bool chevron;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final trailing = checked
        ? Icon(Icons.check_circle, size: d.scale(24), color: AppColors.accent)
        : chevron
        ? Icon(
            Icons.chevron_right,
            size: d.scale(22),
            color: colors.textSecondary,
          )
        : value == null
        ? null
        : Text(
            value!,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: d.font(14.5),
              fontWeight: FontWeight.w600,
            ),
          );
    final content = Padding(
      padding: d.insets(left: 16, top: 14, right: 16, bottom: 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: d.font(16),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: d.height(2)),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: d.font(13.5),
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[SizedBox(width: d.width(12)), trailing],
        ],
      ),
    );
    return onTap == null ? content : InkWell(onTap: onTap, child: content);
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
