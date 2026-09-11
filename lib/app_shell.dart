import 'package:flutter/material.dart';

import 'core/apptheme/apptheme.dart';
import 'core/constants/app_constants.dart';
import 'core/utils/dimensions.dart';
import 'features/customers/views/customers_page.dart';
import 'features/dashboard/views/dashboard_page.dart';
import 'features/payments/views/payments_page.dart';
import 'features/products/views/products_page.dart';
import 'features/reports/views/reports_page.dart';
import 'features/sales/views/sales_history_page.dart';
import 'features/trucks/views/trucks_page.dart';

/// Root navigation shell with a bottom bar for the primary modules and a
/// "More" tab for the rest.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      DashboardPage(onSeeAll: () => setState(() => _index = 1)),
      const SalesHistoryPage(),
      const CustomersPage(),
      const _MorePage(),
    ];

    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      // Each tab page owns its own contextual FAB (e.g. "Add load" on the
      // dashboard, "Add customer" on the customers tab). The shell does not
      // add a global FAB, which previously collided with the page FABs and
      // produced a duplicate button + Hero-tag animation error.
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'Dashboard',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'Sales',
          ),
          NavigationDestination(
            icon: Icon(Icons.people_outline),
            selectedIcon: Icon(Icons.people),
            label: 'Customers',
          ),
          NavigationDestination(
            icon: Icon(Icons.grid_view_outlined),
            selectedIcon: Icon(Icons.grid_view),
            label: 'More',
          ),
        ],
      ),
    );
  }
}

class _MorePage extends StatelessWidget {
  const _MorePage();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final items = <_MoreItem>[
      _MoreItem(
        'Trucks & Drivers',
        'Reusable truck records',
        Icons.local_shipping_outlined,
        () => const TrucksPage(),
      ),
      _MoreItem(
        'Products / Quality',
        'Rates & measurement units',
        Icons.category_outlined,
        () => const ProductsPage(),
      ),
      _MoreItem(
        'Payments',
        'All collections',
        Icons.payments_outlined,
        () => const PaymentsPage(),
      ),
      _MoreItem(
        'Daily Report',
        'Sales, product & payment mix',
        Icons.bar_chart_outlined,
        () => const ReportsPage(),
      ),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('More')),
      body: ListView(
        padding: EdgeInsets.all(Dimensions.w(16)),
        children: [
          Text(
            AppInfo.businessName,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: Dimensions.sp(18),
              color: colors.textPrimary,
            ),
          ),
          Text(
            AppInfo.businessTagline,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: Dimensions.sp(13),
            ),
          ),
          SizedBox(height: Dimensions.h(16)),
          ...items.map(
            (item) => Padding(
              padding: EdgeInsets.only(bottom: Dimensions.h(10)),
              child: InkWell(
                borderRadius: BorderRadius.circular(Dimensions.r(14)),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => item.builder()),
                ),
                child: Container(
                  padding: EdgeInsets.all(Dimensions.w(14)),
                  decoration: BoxDecoration(
                    color: colors.card,
                    borderRadius: BorderRadius.circular(Dimensions.r(14)),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: Dimensions.r(44),
                        height: Dimensions.r(44),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(Dimensions.r(12)),
                        ),
                        child: Icon(item.icon, color: AppColors.primary),
                      ),
                      SizedBox(width: Dimensions.w(14)),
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
                                fontSize: Dimensions.sp(12.5),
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
        ],
      ),
    );
  }
}

class _MoreItem {
  _MoreItem(this.title, this.subtitle, this.icon, this.builder);
  final String title;
  final String subtitle;
  final IconData icon;
  final Widget Function() builder;
}
