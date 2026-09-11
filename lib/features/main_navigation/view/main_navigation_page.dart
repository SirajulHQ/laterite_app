import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/utils/dimensions.dart';
import '../../customers/views/customers_page.dart';
import '../../dashboard/views/dashboard_page.dart';
import '../../payments/views/payments_page.dart';
import '../../products/views/products_page.dart';
import '../../reports/views/reports_page.dart';
import '../../sales/views/sales_history_page.dart';
import '../../trucks/views/trucks_page.dart';
import 'floating_nav_bar.dart';

/// Root navigation shell with a bottom bar for the primary modules and a
/// "More" tab for the rest.
class MainNavigationPage extends StatefulWidget {
  const MainNavigationPage({super.key});

  @override
  State<MainNavigationPage> createState() => _MainNavigationPageState();
}

class _MainNavigationPageState extends State<MainNavigationPage> {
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
      bottomNavigationBar: FloatingNavBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        items: const [
          FloatingNavItem(
            icon: Icons.dashboard_outlined,
            selectedIcon: Icons.dashboard,
            label: 'Dashboard',
          ),
          FloatingNavItem(
            icon: Icons.receipt_long_outlined,
            selectedIcon: Icons.receipt_long,
            label: 'Sales',
          ),
          FloatingNavItem(
            icon: Icons.people_outline,
            selectedIcon: Icons.people,
            label: 'Customers',
          ),
          FloatingNavItem(
            icon: Icons.grid_view_outlined,
            selectedIcon: Icons.grid_view,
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
          ...items.map(
            (item) => Padding(
              padding: EdgeInsets.only(bottom: Dimensions.height10),
              child: InkWell(
                borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => item.builder()),
                ),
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
                          color: AppColors.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.8)),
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
