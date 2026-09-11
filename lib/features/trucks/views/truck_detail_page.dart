import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../loading/controllers/repository_provider.dart';
import '../../sales/views/load_detail_page.dart';
import 'truck_form_page.dart';

/// Truck history: profile, load count, product split and total sales handled.
class TruckDetailPage extends StatelessWidget {
  const TruckDetailPage({super.key, required this.truckId});

  final String truckId;

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final truck = repo.truckById(truckId);
    if (truck == null) {
      return const Scaffold(body: Center(child: Text('Truck not found')));
    }

    final loads = repo.loadsForTruck(truckId)
      ..sort((a, b) => b.loadedAt.compareTo(a.loadedAt));
    final totalSales = loads.fold(0.0, (sum, l) => sum + l.totalAmount);
    final colors = context.colors;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Truck'),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => TruckFormPage(truck: truck)),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.all(Dimensions.w(16)),
        children: [
          SectionCard(
            child: Row(
              children: [
                Container(
                  width: Dimensions.r(52),
                  height: Dimensions.r(52),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(Dimensions.r(14)),
                  ),
                  child: const Icon(
                    Icons.local_shipping,
                    color: AppColors.primary,
                  ),
                ),
                SizedBox(width: Dimensions.w(14)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        truck.number,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: Dimensions.sp(17),
                          color: colors.textPrimary,
                        ),
                      ),
                      if (truck.driverName.isNotEmpty)
                        Text(
                          'Driver: ${truck.driverName}'
                          '${truck.driverPhone.isNotEmpty ? ' · ${truck.driverPhone}' : ''}',
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: Dimensions.sp(13),
                          ),
                        ),
                      if (truck.truckType.isNotEmpty || truck.capacity > 0)
                        Text(
                          [
                            if (truck.truckType.isNotEmpty) truck.truckType,
                            if (truck.capacity > 0)
                              '${Fmt.qty(truck.capacity)} t',
                          ].join(' · '),
                          style: TextStyle(
                            color: colors.textTertiary,
                            fontSize: Dimensions.sp(12.5),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: Dimensions.h(12)),
          Row(
            children: [
              Expanded(child: _stat(context, 'Total loads', '${loads.length}')),
              SizedBox(width: Dimensions.w(12)),
              Expanded(
                child: _stat(context, 'Sales handled', Fmt.money(totalSales)),
              ),
            ],
          ),
          SizedBox(height: Dimensions.h(16)),
          Text(
            'Load history',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: Dimensions.sp(15),
              color: colors.textPrimary,
            ),
          ),
          SizedBox(height: Dimensions.h(8)),
          if (loads.isEmpty)
            SectionCard(
              child: Text(
                'No loads recorded for this truck yet.',
                style: TextStyle(color: colors.textSecondary),
              ),
            )
          else
            ...loads.map((l) {
              final product = repo.productById(l.productId);
              final customer = repo.customerById(l.customerId);
              return Padding(
                padding: EdgeInsets.only(bottom: Dimensions.h(8)),
                child: InkWell(
                  borderRadius: BorderRadius.circular(Dimensions.r(12)),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => LoadDetailPage(loadId: l.id),
                    ),
                  ),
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
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                product?.name ?? 'Product',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: colors.textPrimary,
                                  fontSize: Dimensions.sp(13.5),
                                ),
                              ),
                              Text(
                                '${customer?.name ?? ''} · ${Fmt.date(l.loadedAt)}',
                                style: TextStyle(
                                  color: colors.textTertiary,
                                  fontSize: Dimensions.sp(12),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              Fmt.money(l.totalAmount),
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: colors.textPrimary,
                              ),
                            ),
                            PaymentStatusChip(
                              status: l.paymentStatus,
                              dense: true,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _stat(BuildContext context, String label, String value) {
    final colors = context.colors;
    return SectionCard(
      padding: EdgeInsets.all(Dimensions.w(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: Dimensions.sp(12.5),
            ),
          ),
          SizedBox(height: Dimensions.h(4)),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: Dimensions.sp(18),
              color: colors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
