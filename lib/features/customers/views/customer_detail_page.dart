import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_widgets.dart';
import '../models/customer.dart';
import '../../loading/controllers/repository_provider.dart';
import '../../loading/views/load_form_page.dart';
import '../../payments/views/payment_form_page.dart';
import '../../sales/views/load_detail_page.dart';
import 'customer_form_page.dart';

/// Customer ledger: profile, outstanding balance, loads and payments.
class CustomerDetailPage extends StatelessWidget {
  const CustomerDetailPage({super.key, required this.customerId});

  final String customerId;

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final customer = repo.customerById(customerId);
    if (customer == null) {
      return const Scaffold(body: Center(child: Text('Customer not found')));
    }

    final loads = repo.loadsForCustomer(customerId)
      ..sort((a, b) => b.loadedAt.compareTo(a.loadedAt));
    final payments = repo.paymentsForCustomer(customerId);
    final outstanding = repo.outstandingBalance(customerId);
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
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => CustomerFormPage(customer: customer),
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab_record_payment',
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PaymentFormPage(customerId: customerId),
          ),
        ),
        icon: const Icon(Icons.payments_outlined),
        label: const Text('Record Payment'),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          Dimensions.w(16),
          Dimensions.h(16),
          Dimensions.w(16),
          Dimensions.h(96),
        ),
        children: [
          _header(context, customer),
          SizedBox(height: Dimensions.h(16)),
          _balanceCard(context, repo, outstanding),
          SizedBox(height: Dimensions.h(16)),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          LoadFormPage(initialCustomerId: customerId),
                    ),
                  ),
                  icon: Icon(
                    Icons.local_shipping_outlined,
                    size: Dimensions.r(18),
                  ),
                  label: const Text('New Load'),
                ),
              ),
            ],
          ),
          SizedBox(height: Dimensions.h(16)),
          Text(
            'Ledger',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: Dimensions.sp(15),
              color: colors.textPrimary,
            ),
          ),
          SizedBox(height: Dimensions.h(8)),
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
          InitialsAvatar(name: c.name, size: Dimensions.r(52)),
          SizedBox(width: Dimensions.w(14)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.name,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: Dimensions.sp(16),
                    color: colors.textPrimary,
                  ),
                ),
                if (c.company.isNotEmpty)
                  Text(
                    c.company,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: Dimensions.sp(13),
                    ),
                  ),
                if (c.phone.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: Dimensions.h(4)),
                    child: Row(
                      children: [
                        Icon(
                          Icons.phone,
                          size: Dimensions.r(14),
                          color: colors.textTertiary,
                        ),
                        SizedBox(width: Dimensions.w(4)),
                        Text(
                          c.phone,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: Dimensions.sp(13),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (c.address.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: Dimensions.h(2)),
                    child: Text(
                      c.address,
                      style: TextStyle(
                        color: colors.textTertiary,
                        fontSize: Dimensions.sp(12.5),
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
                        fontSize: Dimensions.sp(13),
                      ),
                    ),
                    SizedBox(height: Dimensions.h(4)),
                    Text(
                      Fmt.money(outstanding),
                      style: TextStyle(
                        fontSize: Dimensions.sp(24),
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
                    horizontal: Dimensions.w(10),
                    vertical: Dimensions.h(6),
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.warn.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(Dimensions.r(20)),
                  ),
                  child: Text(
                    'Due',
                    style: TextStyle(
                      color: AppColors.warn,
                      fontWeight: FontWeight.w600,
                      fontSize: Dimensions.sp(12),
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
      padding: EdgeInsets.only(bottom: Dimensions.h(8)),
      child: InkWell(
        borderRadius: BorderRadius.circular(Dimensions.r(12)),
        onTap: e.onTap,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: Dimensions.w(14),
            vertical: Dimensions.h(12),
          ),
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular(Dimensions.r(12)),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            children: [
              Icon(
                e.isDebit ? Icons.north_east : Icons.south_west,
                size: Dimensions.r(18),
                color: e.isDebit ? AppColors.warn : AppColors.ok,
              ),
              SizedBox(width: Dimensions.w(12)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.title,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                        fontSize: Dimensions.sp(13.5),
                      ),
                    ),
                    Text(
                      '${Fmt.date(e.date)}${e.subtitle.isNotEmpty ? ' · ${e.subtitle}' : ''}',
                      style: TextStyle(
                        color: colors.textTertiary,
                        fontSize: Dimensions.sp(12),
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
