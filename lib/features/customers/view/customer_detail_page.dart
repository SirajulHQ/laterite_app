import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../model/customer.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import '../../loading/view/load_form_page.dart';
import '../../payments/view/payment_form_page.dart';
import '../../sales/view/load_detail_page.dart';
import 'customer_form_page.dart';

/// Customer ledger: profile, outstanding balance, loads and payments.
///
/// The outstanding balance is read from v_customer_balances (server view) rather
/// than computed from the in-memory loads/payments lists, so it stays correct
/// once transaction lists are paginated in a later step.
///
/// The merged ledger still uses in-memory data for now; it will be converted to
/// a server-side paginated RPC (migration 0020) in Step 5.
class CustomerDetailPage extends StatefulWidget {
  const CustomerDetailPage({super.key, required this.customerId});

  final String customerId;

  @override
  State<CustomerDetailPage> createState() => _CustomerDetailPageState();
}

class _CustomerDetailPageState extends State<CustomerDetailPage> {
  double? _outstanding;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadBalance();
  }

  Future<void> _loadBalance() async {
    final repo = RepositoryScope.read(context);
    try {
      final rows = await repo.fetchCustomerBalances();
      if (!mounted) return;
      final row = rows
          .where((r) => r['customer_id'] == widget.customerId)
          .firstOrNull;
      if (!mounted) return;
      setState(() {
        _outstanding =
            (row?['outstanding'] as num?)?.toDouble() ??
            // Fall back to in-memory calc if the view returned nothing.
            repo.outstandingBalance(widget.customerId);
      });
    } catch (_) {
      if (!mounted) return;
      // Fall back to in-memory calc on error so the page still shows.
      setState(() {
        _outstanding = RepositoryScope.read(
          context,
        ).outstandingBalance(widget.customerId);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final customer = repo.customerById(widget.customerId);
    if (customer == null) {
      return const Scaffold(body: Center(child: Text('Customer not found')));
    }

    final loads = repo.loadsForCustomer(widget.customerId)
      ..sort((a, b) => b.loadedAt.compareTo(a.loadedAt));
    final payments = repo.paymentsForCustomer(widget.customerId);
    // Use server balance if loaded, otherwise fall back to in-memory.
    final outstanding =
        _outstanding ?? repo.outstandingBalance(widget.customerId);
    final colors = context.colors;

    // Merge loads + payments into a single chronological ledger.
    final entries = <_LedgerEntry>[
      for (final l in loads)
        _LedgerEntry(
          date: l.loadedAt,
          title: repo.productById(l.productId)?.name ?? 'Load',
          subtitle: 'Challan ${l.challanNumber}',
          amount: l.totalAmount,
          isDebit: true,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => LoadDetailPage(loadId: l.id)),
          ),
        ),
      for (final p in payments)
        _LedgerEntry(
          date: p.paidAt,
          title: 'Payment · ${p.method.label}',
          subtitle: p.reference.isEmpty ? p.notes : p.reference,
          amount: p.amount,
          isDebit: false,
        ),
    ]..sort((a, b) => b.date.compareTo(a.date));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Customer'),
        actions: canWrite
            ? [
                IconButton(
                  tooltip: 'Edit',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => CustomerFormPage(customer: customer),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Delete',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final hasHistory = loads.isNotEmpty || payments.isNotEmpty;
                    final ok = await confirmDialog(
                      context,
                      title: 'Delete customer?',
                      message: hasHistory
                          ? 'Delete "${customer.name}"? Their ${loads.length} '
                                'load(s) and ${payments.length} payment(s) will '
                                'show no customer until restored. '
                                '$recentlyDeletedNote'
                          : 'Delete "${customer.name}"? $recentlyDeletedNote',
                    );
                    if (!ok || !context.mounted) return;
                    try {
                      await RepositoryScope.read(
                        context,
                      ).deleteCustomer(widget.customerId);
                      if (context.mounted) Navigator.pop(context);
                    } catch (error) {
                      if (context.mounted) {
                        ToastificationHelper.showError(
                          context,
                          friendlyErrorMessage(error),
                        );
                      }
                    }
                  },
                ),
              ]
            : null,
      ),
      floatingActionButton: canWrite
          ? FloatingActionButton.extended(
              heroTag: 'fab_record_payment',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      PaymentFormPage(customerId: widget.customerId),
                ),
              ),
              icon: const Icon(Icons.payments_outlined),
              label: const Text('Record Payment'),
            )
          : null,
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          (Dimensions.width10 * 1.6),
          (Dimensions.height10 * 1.6),
          (Dimensions.width10 * 1.6),
          (Dimensions.height10 * 9.6),
        ),
        children: [
          _header(context, customer),
          SizedBox(height: (Dimensions.height10 * 1.6)),
          _balanceCard(context, repo, outstanding),
          if (canWrite) ...[
            SizedBox(height: (Dimensions.height10 * 1.6)),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            LoadFormPage(initialCustomerId: widget.customerId),
                      ),
                    ),
                    icon: Icon(
                      Icons.local_shipping_outlined,
                      size: (Dimensions.radius15 * 1.2),
                    ),
                    label: const Text('New Load'),
                  ),
                ),
              ],
            ),
          ],
          SizedBox(height: (Dimensions.height10 * 1.6)),
          Text(
            'Ledger',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: (Dimensions.font16 * 0.9375),
              color: colors.textPrimary,
            ),
          ),
          SizedBox(height: (Dimensions.height10 * 0.8)),
          if (entries.isEmpty)
            SectionCard(
              child: Text(
                'No transactions yet.',
                style: TextStyle(color: colors.textSecondary),
              ),
            )
          else
            ...entries.map((e) => _ledgerTile(context, e)),
        ],
      ),
    );
  }

  Widget _header(BuildContext context, Customer c) {
    final colors = context.colors;
    return SectionCard(
      child: Row(
        children: [
          InitialsAvatar(name: c.name, size: (Dimensions.radius15 * 3.466667)),
          SizedBox(width: (Dimensions.width10 * 1.4)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.name,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: Dimensions.font16,
                    color: colors.textPrimary,
                  ),
                ),
                if (c.company.isNotEmpty)
                  Text(
                    c.company,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.8125),
                    ),
                  ),
                if (c.phone.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: (Dimensions.height10 * 0.4)),
                    child: Row(
                      children: [
                        Icon(
                          Icons.phone,
                          size: (Dimensions.radius15 * 0.933333),
                          color: colors.textTertiary,
                        ),
                        SizedBox(width: (Dimensions.width10 * 0.4)),
                        Text(
                          c.phone,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: (Dimensions.font16 * 0.8125),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (c.address.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: (Dimensions.height10 * 0.2)),
                    child: Text(
                      c.address,
                      style: TextStyle(
                        color: colors.textTertiary,
                        fontSize: (Dimensions.font16 * 0.78125),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _balanceCard(BuildContext context, repo, double outstanding) {
    final overdue = outstanding > 0;
    return SectionCard(
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Outstanding balance',
                      style: TextStyle(
                        color: context.colors.textSecondary,
                        fontSize: (Dimensions.font16 * 0.8125),
                      ),
                    ),
                    SizedBox(height: (Dimensions.height10 * 0.4)),
                    Text(
                      Fmt.money(outstanding),
                      style: TextStyle(
                        fontSize: (Dimensions.font16 * 1.5),
                        fontWeight: FontWeight.w800,
                        color: overdue ? AppColors.warn : AppColors.ok,
                      ),
                    ),
                  ],
                ),
              ),
              if (overdue)
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: Dimensions.width10,
                    vertical: (Dimensions.height10 * 0.6),
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.warn.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(Dimensions.radius20),
                  ),
                  child: Text(
                    'Due',
                    style: TextStyle(
                      color: AppColors.warn,
                      fontWeight: FontWeight.w600,
                      fontSize: (Dimensions.font16 * 0.75),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _ledgerTile(BuildContext context, _LedgerEntry e) {
    final colors = context.colors;
    return Padding(
      padding: EdgeInsets.only(bottom: (Dimensions.height10 * 0.8)),
      child: InkWell(
        borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.8)),
        onTap: e.onTap,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: (Dimensions.width10 * 1.4),
            vertical: (Dimensions.height10 * 1.2),
          ),
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.8)),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            children: [
              Icon(
                e.isDebit ? Icons.north_east : Icons.south_west,
                size: (Dimensions.radius15 * 1.2),
                color: e.isDebit ? AppColors.warn : AppColors.ok,
              ),
              SizedBox(width: (Dimensions.width10 * 1.2)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.title,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                        fontSize: (Dimensions.font16 * 0.84375),
                      ),
                    ),
                    Text(
                      '${Fmt.date(e.date)}${e.subtitle.isNotEmpty ? ' · ${e.subtitle}' : ''}',
                      style: TextStyle(
                        color: colors.textTertiary,
                        fontSize: (Dimensions.font16 * 0.75),
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                '${e.isDebit ? '+' : '-'}${Fmt.money(e.amount)}',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: e.isDebit ? colors.textPrimary : AppColors.ok,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LedgerEntry {
  _LedgerEntry({
    required this.date,
    required this.title,
    required this.subtitle,
    required this.amount,
    required this.isDebit,
    this.onTap,
  });

  final DateTime date;
  final String title;
  final String subtitle;
  final double amount;
  final bool isDebit; // debit = billed to customer; credit = payment
  final VoidCallback? onTap;
}
