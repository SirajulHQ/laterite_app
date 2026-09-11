import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_widgets.dart';
import '../models/customer.dart';
import '../../loading/controllers/repository_provider.dart';
import 'customer_detail_page.dart';
import 'customer_form_page.dart';

/// Customer master list with search and outstanding balance indicators.
class CustomersPage extends StatefulWidget {
  const CustomersPage({super.key});

  @override
  State<CustomersPage> createState() => _CustomersPageState();
}

class _CustomersPageState extends State<CustomersPage> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final q = _query.trim().toLowerCase();
    final customers =
        repo.customers.where((c) {
          if (q.isEmpty) return true;
          return c.name.toLowerCase().contains(q) ||
              c.phone.contains(q) ||
              c.company.toLowerCase().contains(q);
        }).toList()..sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('Customers')),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab_add_customer',
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const CustomerFormPage()),
        ),
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Customer'),
      ),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              Dimensions.w(16),
              Dimensions.h(8),
              Dimensions.w(16),
              Dimensions.h(8),
            ),
            child: TextField(
              decoration: const InputDecoration(
                hintText: 'Search name, phone or company',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: customers.isEmpty
                ? EmptyState(
                    icon: Icons.people_outline,
                    title: 'No customers found',
                    message: 'Add a customer to start recording sales.',
                    action: ElevatedButton.icon(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const CustomerFormPage(),
                        ),
                      ),
                      icon: const Icon(Icons.add),
                      label: const Text('Add Customer'),
                    ),
                  )
                : ListView.separated(
                    padding: EdgeInsets.fromLTRB(
                      Dimensions.w(16),
                      Dimensions.h(4),
                      Dimensions.w(16),
                      Dimensions.h(96),
                    ),
                    itemCount: customers.length,
                    separatorBuilder: (_, _) =>
                        SizedBox(height: Dimensions.h(10)),
                    itemBuilder: (context, i) => _CustomerTile(
                      customer: customers[i],
                      outstanding: repo.outstandingBalance(customers[i].id),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _CustomerTile extends StatelessWidget {
  const _CustomerTile({required this.customer, required this.outstanding});

  final Customer customer;
  final double outstanding;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final owes = outstanding > 0.5;
    return InkWell(
      borderRadius: BorderRadius.circular(Dimensions.r(14)),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => CustomerDetailPage(customerId: customer.id),
        ),
      ),
      child: SectionCard(
        padding: EdgeInsets.symmetric(
          horizontal: Dimensions.w(14),
          vertical: Dimensions.h(12),
        ),
        child: Row(
          children: [
            InitialsAvatar(name: customer.name),
            SizedBox(width: Dimensions.w(12)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    customer.name,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                    ),
                  ),
                  SizedBox(height: Dimensions.h(2)),
                  Text(
                    customer.company.isNotEmpty
                        ? customer.company
                        : (customer.phone.isNotEmpty
                              ? customer.phone
                              : 'No contact'),
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: Dimensions.sp(12.5),
                    ),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  Fmt.money(outstanding),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: owes ? AppColors.warn : AppColors.ok,
                  ),
                ),
                Text(
                  owes ? 'Due' : 'Settled',
                  style: TextStyle(
                    color: colors.textTertiary,
                    fontSize: Dimensions.sp(11.5),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
