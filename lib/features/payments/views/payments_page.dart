import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../loading/controllers/repository_provider.dart';
import '../../customers/views/customer_detail_page.dart';

/// All payments received, newest first, with a running total.
class PaymentsPage extends StatelessWidget {
  const PaymentsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final payments = repo.payments.toList()
      ..sort((a, b) => b.paidAt.compareTo(a.paidAt));
    final total = payments.fold(0.0, (sum, p) => sum + p.amount);
    final colors = context.colors;

    return Scaffold(
      appBar: AppBar(title: const Text('Payments')),
      body: payments.isEmpty
          ? const EmptyState(
              icon: Icons.payments_outlined,
              title: 'No payments yet',
              message: 'Payments collected on loads appear here.',
            )
          : Column(
              children: [
                Padding(
                  padding: EdgeInsets.all(Dimensions.w(16)),
                  child: SectionCard(
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Total collected',
                                style: TextStyle(
                                  color: colors.textSecondary,
                                  fontSize: Dimensions.sp(13),
                                ),
                              ),
                              Text(
                                Fmt.money(total),
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: Dimensions.sp(22),
                                  color: AppColors.ok,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '${payments.length} payments',
                          style: TextStyle(
                            color: colors.textTertiary,
                            fontSize: Dimensions.sp(12.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    padding: EdgeInsets.fromLTRB(
                      Dimensions.w(16),
                      0,
                      Dimensions.w(16),
                      Dimensions.h(24),
                    ),
                    itemCount: payments.length,
                    separatorBuilder: (_, _) =>
                        SizedBox(height: Dimensions.h(10)),
                    itemBuilder: (context, i) {
                      final p = payments[i];
                      final customer = repo.customerById(p.customerId);
                      return InkWell(
                        borderRadius: BorderRadius.circular(Dimensions.r(14)),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                CustomerDetailPage(customerId: p.customerId),
                          ),
                        ),
                        child: SectionCard(
                          padding: EdgeInsets.symmetric(
                            horizontal: Dimensions.w(14),
                            vertical: Dimensions.h(12),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: Dimensions.r(40),
                                height: Dimensions.r(40),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: AppColors.ok.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(
                                    Dimensions.r(10),
                                  ),
                                ),
                                child: Icon(
                                  Icons.south_west,
                                  color: AppColors.ok,
                                  size: Dimensions.r(20),
                                ),
                              ),
                              SizedBox(width: Dimensions.w(12)),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      customer?.name ?? 'Customer',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        color: colors.textPrimary,
                                      ),
                                    ),
                                    Text(
                                      '${p.method.label} · ${Fmt.date(p.paidAt)}',
                                      style: TextStyle(
                                        color: colors.textTertiary,
                                        fontSize: Dimensions.sp(12),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                Fmt.money(p.amount),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ok,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}
