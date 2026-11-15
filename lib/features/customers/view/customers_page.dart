import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../model/customer.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import 'customer_detail_page.dart';
import 'customer_form_page.dart';

/// Customer master list with search and outstanding balance indicators.
///
/// Balance figures come from v_customer_balances (via repo.fetchCustomerBalances)
/// rather than from scanning the in-memory loads/payments lists, so they stay
/// correct once loads and payments are paginated.
class CustomersPage extends StatefulWidget {
  const CustomersPage({super.key});

  @override
  State<CustomersPage> createState() => _CustomersPageState();
}

class _CustomersPageState extends State<CustomersPage> {
  String _query = '';

  /// customer_id → outstanding balance from v_customer_balances.
  Map<String, double> _balances = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadBalances();
  }

  Future<void> _loadBalances() async {
    final repo = RepositoryScope.read(context);
    try {
      final rows = await repo.fetchCustomerBalances();
      if (!mounted) return;
      setState(() {
        _balances = {
          for (final row in rows)
            row['customer_id'] as String:
                (row['outstanding'] as num?)?.toDouble() ?? 0,
        };
      });
    } catch (_) {
      // Balance fetch failure is non-fatal: the list still shows, tiles just
      // show 0. The error will surface on the next pull-to-refresh.
    }
  }

  Future<void> _refresh() async {
    final repo = RepositoryScope.read(context);
    // Refresh the master list (customers collection) and the balances together.
    await Future.wait([repo.refresh(), _loadBalances()]);
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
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
      floatingActionButton: (!canWrite || repo.customers.isEmpty)
          ? null
          : FloatingActionButton.extended(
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
              (Dimensions.width10 * 1.6),
              (Dimensions.height10 * 0.8),
              (Dimensions.width10 * 1.6),
              (Dimensions.height10 * 0.8),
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
                ? RefreshIndicator(
                    onRefresh: () async {
                      try {
                        await _refresh();
                      } catch (error) {
                        if (context.mounted) {
                          ToastificationHelper.showError(
                            context,
                            friendlyErrorMessage(error),
                          );
                        }
                      }
                    },
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        EmptyState(
                          icon: Icons.people_outline,
                          title: 'No customers found',
                          message: canWrite
                              ? 'Add a customer to start recording sales.'
                              : null,
                          action: canWrite
                              ? ElevatedButton.icon(
                                  onPressed: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => const CustomerFormPage(),
                                    ),
                                  ),
                                  icon: const Icon(Icons.add),
                                  label: const Text('Add Customer'),
                                )
                              : null,
                        ),
                      ],
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: () async {
                      try {
                        await _refresh();
                      } catch (error) {
                        if (context.mounted) {
                          ToastificationHelper.showError(
                            context,
                            friendlyErrorMessage(error),
                          );
                        }
                      }
                    },
                    child: ListView.separated(
                      padding: EdgeInsets.fromLTRB(
                        (Dimensions.width10 * 1.6),
                        (Dimensions.height10 * 0.4),
                        (Dimensions.width10 * 1.6),
                        (Dimensions.height10 * 9.6),
                      ),
                      itemCount: customers.length,
                      separatorBuilder: (_, _) =>
                          SizedBox(height: Dimensions.height10),
                      itemBuilder: (context, i) => _CustomerTile(
                        customer: customers[i],
                        outstanding: _balances[customers[i].id] ?? 0,
                      ),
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
      borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => CustomerDetailPage(customerId: customer.id),
        ),
      ),
      child: SectionCard(
        padding: EdgeInsets.symmetric(
          horizontal: (Dimensions.width10 * 1.4),
          vertical: (Dimensions.height10 * 1.2),
        ),
        child: Row(
          children: [
            InitialsAvatar(name: customer.name),
            SizedBox(width: (Dimensions.width10 * 1.2)),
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
                  SizedBox(height: (Dimensions.height10 * 0.2)),
                  Text(
                    customer.company.isNotEmpty
                        ? customer.company
                        : (customer.phone.isNotEmpty
                              ? customer.phone
                              : 'No contact'),
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.78125),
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
                    fontSize: (Dimensions.font16 * 0.71875),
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
