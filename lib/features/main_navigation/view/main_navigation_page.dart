import 'package:flutter/material.dart';

import '../../customers/view/customers_page.dart';
import '../../dashboard/view/dashboard_page.dart';
import '../../more/view/more_page.dart';
import '../../sales/view/sales_history_page.dart';
import '../widgets/floating_nav_bar.dart';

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
      const MorePage(),
    ];

    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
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
