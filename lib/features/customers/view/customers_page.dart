import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/coalescer.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../model/customer.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_repository.dart';
import '../../loading/controller/repository_scope.dart';
import 'customer_detail_page.dart';
import '../model/customer_filters.dart';
import 'customer_form_page.dart';

/// Customer master list with search, balance filters, a sort control and
/// outstanding-balance indicators, styled to the Quarry Manager reference.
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
  CustomerSort _sort = CustomerSort.name;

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

  /// Sum of every customer's positive outstanding balance — the "due" figure in
  /// the header. Null until balances load so the header can omit it.
  double? _totalDue(List<Customer> all, Map<String, double>? balances) {
    if (balances == null) return null;
    var sum = 0.0;
    for (final c in all) {
      final out = CustomerFilters.outstandingFor(c, balances);
      if (CustomerFilters.isOwing(out)) sum += out;
    }
    return sum;
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final all = repo.customers;
    final balances = _balances;
    final customers = CustomerFilters.apply(
      customers: all,
      balances: balances,
      query: _query,
      filter: _filter,
      sort: _sort,
    );

    final due = _totalDue(all, balances);
    final subtitle = due == null
        ? '${all.length} active'
        : '${all.length} active · ${Fmt.money(due)} due';

    final balancesTip = _balancesFailed
        ? 'Balances unavailable'
        : 'Balances loading';

    return Scaffold(
      appBar: SlateAppBar(
        title: 'Customers',
        subtitle: all.isEmpty ? null : subtitle,
        actions: [
          if (all.isNotEmpty)
            PopupMenuButton<CustomerSort>(
              tooltip: 'Sort',
              icon: const Icon(Icons.sort_rounded, color: Colors.white),
              initialValue: _sort,
              onSelected: (s) => setState(() => _sort = s),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: CustomerSort.name,
                  child: Text('Name (A–Z)'),
                ),
                PopupMenuItem(
                  value: CustomerSort.dueHighToLow,
                  child: Text('Amount due'),
                ),
              ],
            ),
        ],
      ),
      floatingActionButton: (!canWrite || all.isEmpty)
          ? null
          : FloatingActionButton(
              heroTag: 'fab_add_customer',
              backgroundColor: AppColors.accent,
              foregroundColor: AppColors.onAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(d.scale(18)),
              ),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const CustomerFormPage()),
              ),
              child: const Icon(Icons.add_rounded),
            ),
      body: Column(
        children: [
          if (all.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(
                d.width(16),
                d.height(12),
                d.width(16),
                d.height(4),
              ),
              child: Column(
                children: [
                  _SearchPill(
                    controller: _search,
                    onChanged: (v) => setState(() => _query = v),
                  ),
                  SizedBox(height: d.height(12)),
                  Row(
                    children: [
                      _FilterPill(
                        key: const ValueKey('customer-filter-all'),
                        label: 'All',
                        selected: _filter == CustomerFilter.all,
                        onTap: () =>
                            setState(() => _filter = CustomerFilter.all),
                      ),
                      SizedBox(width: d.width(10)),
                      _FilterPill(
                        key: const ValueKey('customer-filter-due'),
                        label: 'Due',
                        selected: _filter == CustomerFilter.owing,
                        enabled: balances != null,
                        disabledTooltip: balancesTip,
                        onTap: () =>
                            setState(() => _filter = CustomerFilter.owing),
                      ),
                      SizedBox(width: d.width(10)),
                      _FilterPill(
                        key: const ValueKey('customer-filter-clear'),
                        label: 'Clear',
                        selected: _filter == CustomerFilter.settled,
                        enabled: balances != null,
                        disabledTooltip: balancesTip,
                        onTap: () =>
                            setState(() => _filter = CustomerFilter.settled),
                      ),
                    ],
                  ),
                ],
              ),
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
                        d.width(16),
                        d.height(8),
                        d.width(16),
                        d.height(96),
                      ),
                      itemCount: customers.length,
                      separatorBuilder: (_, _) =>
                          SizedBox(height: d.height(10)),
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

/// The rounded white search field in the reference.
class _SearchPill extends StatelessWidget {
  const _SearchPill({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => Container(
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular(AppRadii.full),
          border: Border.all(color: colors.border),
        ),
        padding: EdgeInsets.symmetric(horizontal: d.width(14)),
        child: Row(
          children: [
            Icon(
              Icons.search_rounded,
              size: d.scale(20),
              color: colors.textTertiary,
            ),
            SizedBox(width: d.width(8)),
            Expanded(
              child: TextField(
                controller: controller,
                onChanged: onChanged,
                textInputAction: TextInputAction.search,
                style: TextStyle(
                  fontSize: d.font(14),
                  color: colors.textPrimary,
                ),
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: 'Search name or phone...',
                  hintStyle: TextStyle(
                    color: colors.textTertiary,
                    fontSize: d.font(14),
                  ),
                  contentPadding: EdgeInsets.symmetric(vertical: d.height(13)),
                ),
              ),
            ),
            if (value.text.isNotEmpty)
              GestureDetector(
                key: const ValueKey('list-search-clear'),
                onTap: () {
                  controller.clear();
                  onChanged('');
                },
                child: Icon(
                  Icons.close_rounded,
                  size: d.scale(18),
                  color: colors.textTertiary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One pill in the All / Due / Clear filter row.
class _FilterPill extends StatelessWidget {
  const _FilterPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.enabled = true,
    this.disabledTooltip,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool enabled;
  final String? disabledTooltip;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final pill = Material(
      color: selected ? AppColors.primary : colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.full),
        side: BorderSide(color: selected ? AppColors.primary : colors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.full),
        onTap: enabled && !selected ? onTap : null,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: d.width(18),
            vertical: d.height(8),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: d.font(13),
              fontWeight: FontWeight.w600,
              color: selected
                  ? Colors.white
                  : (enabled ? colors.textPrimary : colors.textTertiary),
            ),
          ),
        ),
      ),
    );

    if (enabled || disabledTooltip == null) return pill;
    return Tooltip(
      message: disabledTooltip!,
      triggerMode: TooltipTriggerMode.tap,
      child: pill,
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
  /// read failed) rather than a ₹0 that would read as "Clear".
  final double? outstanding;
  final bool balancesFailed;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final amount = outstanding;
    final owes = amount != null && CustomerFilters.isOwing(amount);
    // A stable two-tone so the list looks like the reference without depending
    // on scroll position: half the avatars filled slate, half soft grey.
    final dark = customer.id.hashCode.isEven;

    return Material(
      color: colors.card,
      borderRadius: BorderRadius.circular(d.scale(14)),
      child: InkWell(
        borderRadius: BorderRadius.circular(d.scale(14)),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => CustomerDetailPage(customerId: customer.id),
          ),
        ),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(d.scale(14)),
            border: Border.all(color: colors.border),
          ),
          padding: EdgeInsets.symmetric(
            horizontal: d.width(14),
            vertical: d.height(12),
          ),
          child: Row(
            children: [
              InitialsAvatar(
                name: customer.name,
                size: d.scale(44),
                background: dark ? AppColors.primary : colors.surfaceLight,
                foreground: dark ? Colors.white : AppColors.primary,
              ),
              SizedBox(width: d.width(12)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      customer.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: d.font(15),
                        color: colors.textPrimary,
                      ),
                    ),
                    SizedBox(height: d.height(2)),
                    Text(
                      customer.phone.isNotEmpty
                          ? customer.phone
                          : (customer.company.isNotEmpty
                                ? customer.company
                                : 'No contact'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: d.font(13),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(width: d.width(8)),
              if (amount == null)
                Text(
                  balancesFailed ? '—' : '…',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: d.font(15),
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
                        fontSize: d.font(15),
                        color: owes ? AppColors.warn : AppColors.ok,
                      ),
                    ),
                    SizedBox(height: d.height(2)),
                    Text(
                      owes ? 'Due' : 'Clear',
                      style: TextStyle(
                        color: owes ? AppColors.warn : AppColors.ok,
                        fontWeight: FontWeight.w600,
                        fontSize: d.font(11.5),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
