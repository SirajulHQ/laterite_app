import 'package:flutter/material.dart';

import '../../auth/model/permissions.dart';
import '../../customers/view/customers_page.dart';
import '../../dashboard/view/dashboard_page.dart';
import '../../more/view/more_page.dart';
import '../../sales/view/load_form_page.dart';
import '../../sales/view/sales_history_page.dart';
import '../widgets/floating_nav_bar.dart';

/// Root navigation shell with a center Load action and four persistent tabs.
class MainNavigationPage extends StatefulWidget {
  const MainNavigationPage({super.key, this.initialIndex = 0});

  final int initialIndex;

  @override
  State<MainNavigationPage> createState() => _MainNavigationPageState();
}

class _MainNavigationPageState extends State<MainNavigationPage> {
  // IndexedStack page index: Dashboard, Sales, Customers, More.
  late int _index;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, 3);
  }

  int get _navigationIndex => _index < 2 ? _index : _index + 1;

  Future<void> _selectDestination(int navigationIndex) async {
    if (navigationIndex == 2) {
      if (!Permissions.of(context).canWrite) return;
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const LoadFormPage()),
      );
      return;
    }
    setState(
      () =>
          _index = navigationIndex > 2 ? navigationIndex - 1 : navigationIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      DashboardPage(
        onSeeAll: () => setState(() => _index = 1),
        onViewCustomers: () => setState(() => _index = 2),
      ),
      const SalesHistoryPage(),
      const CustomersPage(),
      const MorePage(),
    ];

    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: FloatingNavBar(
        selectedIndex: _navigationIndex,
        onDestinationSelected: _selectDestination,
        items: const [
          FloatingNavItem(
            icon: Icons.dashboard_outlined,
            selectedIcon: Icons.dashboard_rounded,
            label: 'Dashboard',
          ),
          FloatingNavItem(
            icon: Icons.receipt_long_outlined,
            selectedIcon: Icons.receipt_long_rounded,
            label: 'Sales',
          ),
          FloatingNavItem(
            icon: Icons.local_shipping_outlined,
            selectedIcon: Icons.local_shipping_rounded,
            label: 'Load',
            emphasized: true,
          ),
          FloatingNavItem(
            icon: Icons.groups_outlined,
            selectedIcon: Icons.groups_rounded,
            label: 'Customers',
          ),
          FloatingNavItem(
            icon: Icons.more_horiz_rounded,
            selectedIcon: Icons.more_horiz_rounded,
            label: 'More',
          ),
        ],
      ),
    );
  }
}
