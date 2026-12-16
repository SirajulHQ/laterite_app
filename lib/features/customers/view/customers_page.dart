import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/coalescer.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/list_filter_bar.dart';
import '../model/customer.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_controller.dart';
import '../../loading/controller/repository_provider.dart';
import 'customer_detail_page.dart';
import '../model/customer_filters.dart';
import 'customer_form_page.dart';

/// Customer master list with search, a balance filter and outstanding balance
/// indicators.
class CustomersPage extends StatefulWidget {
  const CustomersPage({super.key});

  @override
  State<CustomersPage> createState() => _CustomersPageState();
}

class _CustomersPageState extends State<CustomersPage> {
  /// How long a burst of repository notifications is gathered into one
  /// balances read (the same window the Trucks page uses).
  static const _repoChangeWindow = Duration(seconds: 1);

  final _search = TextEditingController();
  String _query = '';
  CustomerFilter _filter = CustomerFilter.all;

  /// Outstanding amount per customer id. Null until the first read answers (or
  /// if it never does); once loaded it is only ever replaced by a newer read.
  Map<String, double>? _balances;

  /// The first balances read failed and there is nothing to show yet.
  bool _balancesFailed = false;

  /// Latest request wins: an answer that is not for the newest read is
  /// dropped, so an older, slower response can never overwrite a newer one.
  int _balancesSeq = 0;

  QuarryRepository? _repository;
  late final Coalescer _reloadOnChange = Coalescer(
    window: _repoChangeWindow,
    onFire: _reloadQuietly,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final repo = RepositoryScope.read(context);
    if (!identical(repo, _repository)) {
      _repository?.removeListener(_onRepositoryChanged);
      _repository = repo..addListener(_onRepositoryChanged);
      _loadBalances();
    }
  }

  void _onRepositoryChanged() => _reloadOnChange.trigger();

  void _reloadQuietly() {
    if (!mounted) return;
    _loadBalances();
  }

  @override
  void dispose() {
    _reloadOnChange.dispose();
    _repository?.removeListener(_onRepositoryChanged);
    _search.dispose();
    super.dispose();
  }

  Future<Object?> _loadBalances() async {
    final seq = ++_balancesSeq;
    final repo = RepositoryScope.read(context);
    try {
      final rows = await repo.fetchCustomerBalances();
      if (!mounted || seq != _balancesSeq) return null;
      setState(() {
        _balances = {
          for (final row in rows)
            row['customer_id'] as String:
                (row['outstanding'] as num?)?.toDouble() ?? 0,
        };
        _balancesFailed = false;
      });
      return null;
    } catch (error) {
      if (!mounted || seq != _balancesSeq) return null;
      // Keep the balances already on screen; only a screen with none says so.
      if (_balances == null) setState(() => _balancesFailed = true);
      return error;
    }
  }

  Future<void> _refresh() async {
    final repo = RepositoryScope.read(context);
    try {
      await repo.refresh();
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
      return;
    }
    final balanceError = await _loadBalances();
    if (balanceError != null && mounted) {
      ToastificationHelper.showError(
        context,
        friendlyErrorMessage(balanceError),
      );
    }
  }

  void _clearFilters() {
    _search.clear();
    setState(() {
      _query = '';
      _filter = CustomerFilter.all;
    });
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final all = repo.customers;
    final balances = _balances;
    final customers = CustomerFilters.apply(
      customers: all,
      balances: balances,
      query: _query,
      filter: _filter,
    );

    final balancesTip = _balancesFailed
        ? 'Balances unavailable'
        : 'Balances loading';

    return Scaffold(
      appBar: AppBar(title: const Text('Customers')),
      floatingActionButton: (!canWrite || all.isEmpty)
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
          if (all.isNotEmpty)
            ListFilterBar<CustomerFilter>(
              searchHint: 'Search name, phone or company',
              query: _query,
              searchController: _search,
              onSearchChanged: (v) => setState(() => _query = v),
              options: [
                const FilterOption(value: CustomerFilter.all, label: 'All'),
                FilterOption(
                  value: CustomerFilter.owing,
                  label: 'Owing',
                  enabled: balances != null,
                  disabledTooltip: balancesTip,
                ),
                FilterOption(
                  value: CustomerFilter.settled,
                  label: 'Settled',
                  enabled: balances != null,
                  disabledTooltip: balancesTip,
                ),
              ],
              selected: _filter,
              allValue: CustomerFilter.all,
              onSelected: (v) => setState(() => _filter = v),
              onClear: _clearFilters,
              shownCount: customers.length,
              totalCount: all.length,
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: all.isEmpty
                  ? ListView(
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
                    )
                  : customers.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        NoMatchesState(
                          message: CustomerFilters.noMatchesMessage(
                            _query,
                            _filter,
                          ),
                          onClear: _clearFilters,
                        ),
                      ],
                    )
                  : ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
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
                        outstanding: balances == null
                            ? null
                            : CustomerFilters.outstandingFor(
                                customers[i],
                                balances,
                              ),
                        balancesFailed: _balancesFailed,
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
  const _CustomerTile({
    required this.customer,
    required this.outstanding,
    required this.balancesFailed,
  });

  final Customer customer;

  /// Null while balances have not loaded: the tile shows "…" (or "—" if the
  /// read failed) rather than a ₹0 that would read as "Settled".
  final double? outstanding;
  final bool balancesFailed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final amount = outstanding;
    final owes = amount != null && CustomerFilters.isOwing(amount);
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
            if (amount == null)
              Text(
                balancesFailed ? '—' : '…',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: colors.textTertiary,
                ),
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    Fmt.money(amount),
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
