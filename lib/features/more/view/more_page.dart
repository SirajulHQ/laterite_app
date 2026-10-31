import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/apptheme/theme_controller.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../activity_log/view/activity_log_page.dart';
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

/// The "More" tab: business header, appearance control, and links to the
/// secondary modules that don't have a dedicated bottom-bar slot.
class MorePage extends StatelessWidget {
  const MorePage({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final canWrite = Permissions.of(context).canWrite;
    final items = <_MoreItem>[
      _MoreItem(
        'Trucks & Drivers',
        'Reusable truck records',
        Icons.local_shipping_outlined,
        builder: () => const TrucksPage(),
      ),
      _MoreItem(
        'Products / Quality',
        'Rates & measurement units',
        Icons.category_outlined,
        builder: () => const ProductsPage(),
      ),
      _MoreItem(
        'Payments',
        'All collections',
        Icons.payments_outlined,
        builder: () => const PaymentsPage(),
      ),
      _MoreItem(
        'Expenses',
        'Fuel, spares, tipper, JCB & more',
        Icons.account_balance_wallet_outlined,
        builder: () => const ExpensesPage(),
      ),
      _MoreItem(
        'Labour',
        'Workers, salary & overtime',
        Icons.engineering_outlined,
        builder: () => const LabourPage(),
      ),
      _MoreItem(
        'Daily Report',
        'Sales, product & payment mix',
        Icons.bar_chart_outlined,
        builder: () => const ReportsPage(),
      ),
      // Superuser-only. Hidden here (first line of defence) and also
      // self-guarded (ReadOnlyFormGuard, second line) — see each page.
      if (canWrite) ...[
        _MoreItem(
          'Recently Deleted',
          'Restore anything removed in the last 30 days',
          Icons.restore_from_trash_outlined,
          builder: () => const RecentlyDeletedPage(),
        ),
        _MoreItem(
          'Activity Log',
          'Who changed what, and when',
          Icons.receipt_long_outlined,
          builder: () => const ActivityLogPage(),
        ),
        _MoreItem(
          'Export My Data',
          'One CSV per record type, shared from this device',
          Icons.ios_share_outlined,
          onTap: exportQuarryDataAsCsv,
        ),
      ],
      // Every signed-in role gets this — admin reaches the same page from
      // AdminShellPage, which never shows this list at all.
      _MoreItem(
        'Change Password',
        'Update your sign-in password',
        Icons.password_outlined,
        builder: () => const ChangePasswordPage(),
      ),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('More')),
      body: ListView(
        padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
        children: [
          Text(
            AppInfo.businessName,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: (Dimensions.font16 * 1.125),
              color: colors.textPrimary,
            ),
          ),
          Text(
            AppInfo.businessTagline,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: (Dimensions.font16 * 0.8125),
            ),
          ),
          SizedBox(height: (Dimensions.height10 * 1.6)),
          const _ProfileCard(),
          SizedBox(height: (Dimensions.height10 * 1.6)),
          const _AppearanceCard(),
          SizedBox(height: (Dimensions.height10 * 1.6)),
          ...items.map(
            (item) => Padding(
              padding: EdgeInsets.only(bottom: Dimensions.height10),
              child: InkWell(
                borderRadius: BorderRadius.circular(
                  (Dimensions.radius15 * 0.933333),
                ),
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
                child: Container(
                  padding: EdgeInsets.all((Dimensions.width10 * 1.4)),
                  decoration: BoxDecoration(
                    color: colors.card,
                    borderRadius: BorderRadius.circular(
                      (Dimensions.radius15 * 0.933333),
                    ),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: (Dimensions.radius15 * 2.933333),
                        height: (Dimensions.radius15 * 2.933333),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(
                            (Dimensions.radius15 * 0.8),
                          ),
                        ),
                        child: Icon(item.icon, color: AppColors.primary),
                      ),
                      SizedBox(width: (Dimensions.width10 * 1.4)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: colors.textPrimary,
                              ),
                            ),
                            Text(
                              item.subtitle,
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
            ),
          ),
          SizedBox(height: (Dimensions.height10 * 1.6)),
          _LogoutRow(onTap: () => _confirmLogout(context)),
        ],
      ),
    );
  }

  Future<void> _confirmLogout(BuildContext context) async {
    final confirmed = await confirmDialog(
      context,
      title: 'Log out',
      message: 'You will need your phone number and password to sign in again.',
      confirmLabel: 'Log out',
      destructive: false,
    );
    if (!confirmed) return;
    if (!context.mounted) return;

    // RepositoryGate (above this page's Navigator) reacts to the session
    // going to null and disposes the current QuarryRepository on its own —
    // nothing here needs to manage that.
    await AuthScope.read(context).logout();
    if (!context.mounted) return;

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (route) => false,
    );
  }
}

/// Name, role badge and quarry name for the signed-in session.
class _ProfileCard extends StatelessWidget {
  const _ProfileCard();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final session = AuthScope.of(context).session;
    if (session == null) return const SizedBox.shrink();

    final (badgeLabel, badgeColor) = switch (session.role) {
      AppRole.admin => ('Admin', AppColors.info),
      AppRole.superuser => ('Superuser', AppColors.ok),
      AppRole.user => ('Read-only', AppColors.statusDraft),
    };

    return Container(
      padding: EdgeInsets.all((Dimensions.width10 * 1.4)),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          InitialsAvatar(name: session.name),
          SizedBox(width: (Dimensions.width10 * 1.4)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        session.name.isEmpty ? session.phone : session.name,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: colors.textPrimary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: (Dimensions.width10 * 0.7),
                        vertical: (Dimensions.height10 * 0.25),
                      ),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(
                          Dimensions.radius20,
                        ),
                      ),
                      child: Text(
                        badgeLabel,
                        style: TextStyle(
                          color: badgeColor,
                          fontSize: (Dimensions.font16 * 0.65),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                if (session.quarryName != null) ...[
                  SizedBox(height: (Dimensions.height10 * 0.2)),
                  Text(
                    session.quarryName!,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.78125),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (session.role == AppRole.user) ...[
                  SizedBox(height: (Dimensions.height10 * 0.5)),
                  Text(
                    'You can view all records. Contact your quarry owner '
                    'to make changes.',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.75),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LogoutRow extends StatelessWidget {
  const _LogoutRow({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.all((Dimensions.width10 * 1.4)),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
          border: Border.all(color: colors.border),
        ),
        child: Row(
          children: [
            Container(
              width: (Dimensions.radius15 * 2.933333),
              height: (Dimensions.radius15 * 2.933333),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.warn.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(
                  (Dimensions.radius15 * 0.8),
                ),
              ),
              child: const Icon(Icons.logout, color: AppColors.warn),
            ),
            SizedBox(width: (Dimensions.width10 * 1.4)),
            Text(
              'Log out',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: AppColors.warn,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Appearance control in the More tab: choose System / Light / Dark.
class _AppearanceCard extends StatelessWidget {
  const _AppearanceCard();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: EdgeInsets.all((Dimensions.width10 * 1.4)),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.brightness_6_outlined, color: AppColors.primary),
              SizedBox(width: (Dimensions.width10 * 1.2)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Appearance',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                    Text(
                      'Choose light or dark',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: (Dimensions.font16 * 0.78125),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: (Dimensions.height10 * 1.2)),
          ValueListenableBuilder<ThemeMode>(
            valueListenable: ThemeController.instance.mode,
            builder: (context, mode, _) {
              return SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(
                    value: ThemeMode.light,
                    label: Text('Light'),
                    icon: Icon(Icons.light_mode_outlined),
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    label: Text('Dark'),
                    icon: Icon(Icons.dark_mode_outlined),
                  ),
                ],
                // Any non-dark preference (including system default) shows as
                // Light in this two-way selector.
                selected: {
                  mode == ThemeMode.dark ? ThemeMode.dark : ThemeMode.light,
                },
                showSelectedIcon: false,
                onSelectionChanged: (selection) => ThemeController.instance
                    .setDark(selection.first == ThemeMode.dark),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _MoreItem {
  _MoreItem(this.title, this.subtitle, this.icon, {this.builder, this.onTap})
    : assert(
        (builder == null) != (onTap == null),
        'Provide exactly one of builder (navigates to a page) or onTap (a '
        'direct action, e.g. export) — never both, never neither.',
      );

  final String title;
  final String subtitle;
  final IconData icon;

  /// Navigates to the returned page. Mutually exclusive with [onTap].
  final Widget Function()? builder;

  /// Runs directly instead of navigating anywhere (e.g. "Export my data",
  /// which just shares some files). Mutually exclusive with [builder].
  final void Function(BuildContext)? onTap;
}
