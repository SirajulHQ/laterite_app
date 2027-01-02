import 'package:flutter/material.dart';
import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../activity_log/view/activity_log_page.dart';
import '../../admin/view/admin_shell_page.dart';
import '../../auth/controller/auth_scope.dart';
import '../../auth/model/auth_session.dart';
import '../../auth/model/permissions.dart';
import '../../auth/view/change_password_page.dart';
import '../../auth/view/login_page.dart';
import '../../expenses/view/expenses_page.dart';
import '../../labour/view/labour_page.dart';
import '../../payments/view/payments_page.dart';
import '../../products/view/products_page.dart';
import '../../recently_deleted/view/recently_deleted_page.dart';
import '../../reports/view/reports_page.dart';
import '../../trucks/view/trucks_page.dart';
import 'export_data.dart';

/// The "More" tab: profile header plus grouped navigation links.
class MorePage extends StatelessWidget {
  const MorePage({super.key});

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final session = AuthScope.of(context).session;
    final canWrite = Permissions.of(context).canWrite;
    final isAdmin = session?.isAdmin ?? false;

    // ── Grouped navigation items ─────────────────────────────────────────
    final masterGroup = <_MoreItem>[
      _MoreItem(
        'Products',
        Icons.grid_view_outlined,
        builder: () => const ProductsPage(),
      ),
      _MoreItem(
        'Trucks',
        Icons.local_shipping_outlined,
        builder: () => const TrucksPage(),
      ),
      _MoreItem(
        'Labour',
        Icons.engineering_outlined,
        builder: () => const LabourPage(),
      ),
    ];

    final financeGroup = <_MoreItem>[
      _MoreItem(
        'Payments',
        Icons.payments_outlined,
        builder: () => const PaymentsPage(),
      ),
      _MoreItem(
        'Expenses',
        Icons.account_balance_wallet_outlined,
        builder: () => const ExpensesPage(),
      ),
      _MoreItem(
        'Reports',
        Icons.bar_chart_outlined,
        builder: () => const ReportsPage(),
      ),
    ];

    final settingsItems = <_MoreItem>[
      if (canWrite) ...[
        _MoreItem(
          'Recently Deleted',
          Icons.restore_from_trash_outlined,
          builder: () => const RecentlyDeletedPage(),
        ),
        _MoreItem(
          'Activity Log',
          Icons.history_outlined,
          builder: () => const ActivityLogPage(),
        ),
        _MoreItem(
          'Export Data',
          Icons.download_outlined,
          onTap: (ctx) => exportQuarryDataAsCsv(ctx),
        ),
      ],
      _MoreItem(
        'Change Password',
        Icons.lock_outline,
        builder: () => const ChangePasswordPage(),
      ),
      if (isAdmin)
        _MoreItem(
          'Admin',
          Icons.admin_panel_settings_outlined,
          builder: () => const AdminShellPage(),
          adminOnly: true,
        ),
    ];

    return Scaffold(
      backgroundColor: context.colors.background,
      appBar: SlateAppBar(
        title: 'More',
        titleFontSize: 17,
        titleSpacing: context.dimensions.width(16),
        toolbarHeight: context.dimensions.height(66, minScale: 0.9),
        actions: [
          if (session?.quarryName != null)
            Center(
              child: Padding(
                padding: EdgeInsets.only(right: d.width(16)),
                child: Text(
                  session!.quarryName!,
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
      body: ListView(
        padding: d.insets(left: 16, top: 16, right: 16, bottom: 32),
        children: [
          // ── Profile card ────────────────────────────────────────────────
          if (session != null) ...[
            _ProfileCard(session: session),
            SizedBox(height: d.height(16)),
          ],

          // ── Master data ─────────────────────────────────────────────────
          _NavGroup(items: masterGroup),
          SizedBox(height: d.height(12)),

          // ── Finance ─────────────────────────────────────────────────────
          _NavGroup(items: financeGroup),
          SizedBox(height: d.height(12)),

          // ── Settings / Admin / Logout ────────────────────────────────────
          _SettingsGroup(
            items: settingsItems,
            onLogout: () => _confirmLogout(context),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmLogout(BuildContext context) async {
    final confirmed = await confirmActionDialog(
      context,
      title: 'Log out',
      message: 'You will need your phone number and password to sign in again.',
      confirmLabel: 'Log Out',
      icon: Icons.logout_rounded,
    );
    if (!confirmed) return;
    if (!context.mounted) return;

    await AuthScope.read(context).logout();
    if (!context.mounted) return;

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (route) => false,
    );
  }
}

// ── Profile card ─────────────────────────────────────────────────────────────

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({required this.session});

  final AuthSession session;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;

    final badgeLabel = session.role.label;

    // Role · phone subtitle line
    final subtitleParts = <String>[
      badgeLabel,
      if (session.phone.isNotEmpty) '+91 ${session.phone}',
    ];

    return AppOutlinedCard(
      child: Row(
        children: [
          InitialsAvatar(
            name: session.name.isEmpty ? session.phone : session.name,
            size: d.scale(44),
          ),
          SizedBox(width: d.width(12)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  session.name.isEmpty ? session.phone : session.name,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: d.font(15),
                    color: colors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                SizedBox(height: d.height(3)),
                Text(
                  subtitleParts.join(' · '),
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: d.font(13),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          SizedBox(width: d.width(10)),
          _RoleBadge(label: badgeLabel, role: session.role),
        ],
      ),
    );
  }
}

class _RoleBadge extends StatelessWidget {
  const _RoleBadge({required this.label, required this.role});

  final String label;
  final AppRole role;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    // Dark pill on the reference (looks like AppColors.primary background)
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: d.width(10),
        vertical: d.height(5),
      ),
      decoration: BoxDecoration(
        color: AppColors.primary,
        borderRadius: BorderRadius.circular(d.scale(99)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: Colors.white,
          fontSize: d.font(12),
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

// ── Navigation group card ─────────────────────────────────────────────────────

class _NavGroup extends StatelessWidget {
  const _NavGroup({required this.items});

  final List<_MoreItem> items;

  @override
  Widget build(BuildContext context) {
    return AppOutlinedCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const AppOutlinedDivider(),
            _NavRow(item: items[i]),
          ],
        ],
      ),
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({required this.item});

  final _MoreItem item;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;

    return InkWell(
      onTap: () {
        final onTap = item.onTap;
        if (onTap != null) {
          onTap(context);
          return;
        }
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => item.builder!()),
        );
      },
      child: Padding(
        padding: d.insets(left: 16, top: 14, right: 16, bottom: 14),
        child: Row(
          children: [
            Icon(item.icon, color: colors.textPrimary, size: d.scale(22)),
            SizedBox(width: d.width(14)),
            Expanded(
              child: Text(
                item.title,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: d.font(15),
                  color: colors.textPrimary,
                ),
              ),
            ),
            if (item.adminOnly)
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: d.width(10),
                  vertical: d.height(4),
                ),
                decoration: BoxDecoration(
                  color: AppColors.accentContainer,
                  borderRadius: BorderRadius.circular(d.scale(99)),
                ),
                child: Text(
                  'Admin only',
                  style: TextStyle(
                    color: AppColors.secondary,
                    fontSize: d.font(12),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            SizedBox(width: d.width(4)),
            Icon(
              Icons.chevron_right,
              color: colors.textTertiary,
              size: d.scale(20),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Settings group (includes logout at the bottom) ───────────────────────────

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.items, required this.onLogout});

  final List<_MoreItem> items;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;

    return AppOutlinedCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final item in items) ...[
            _NavRow(item: item),
            const AppOutlinedDivider(),
          ],
          // Logout row
          InkWell(
            onTap: onLogout,
            child: Padding(
              padding: d.insets(left: 16, top: 14, right: 16, bottom: 14),
              child: Row(
                children: [
                  Icon(
                    Icons.logout_rounded,
                    color: AppColors.warn,
                    size: d.scale(22),
                  ),
                  SizedBox(width: d.width(14)),
                  Text(
                    'Logout',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: d.font(15),
                      color: AppColors.warn,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Data class ───────────────────────────────────────────────────────────────

class _MoreItem {
  _MoreItem(
    this.title,
    this.icon, {
    this.builder,
    this.onTap,
    this.adminOnly = false,
  }) : assert(
         (builder == null) != (onTap == null),
         'Provide exactly one of builder or onTap.',
       );

  final String title;
  final IconData icon;
  final Widget Function()? builder;
  final void Function(BuildContext)? onTap;

  /// When true an amber "Admin only" pill is shown next to the chevron.
  final bool adminOnly;
}
