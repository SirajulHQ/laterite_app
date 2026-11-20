import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/refresh_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import '../../sales/view/load_detail_page.dart';
import 'truck_form_page.dart';

/// Truck history: profile, load count, product split and total sales handled.
class TruckDetailPage extends StatelessWidget {
  const TruckDetailPage({super.key, required this.truckId});

  final String truckId;

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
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
        actions: canWrite
            ? [
                IconButton(
                  tooltip: 'Edit',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => TruckFormPage(truck: truck),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Delete',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final ok = await confirmDialog(
                      context,
                      title: 'Delete truck?',
                      message: loads.isNotEmpty
                          ? 'Delete "${truck.number}"? Its ${loads.length} '
                                'load(s) will show no truck until restored. '
                                '$recentlyDeletedNote'
                          : 'Delete "${truck.number}"? $recentlyDeletedNote',
                    );
                    if (!ok || !context.mounted) return;
                    try {
                      await RepositoryScope.read(context).deleteTruck(truckId);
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
      body: RefreshIndicator(
        onRefresh: () => refreshRepository(context),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
          children: [
            SectionCard(
              child: Row(
                children: [
                  Container(
                    width: (Dimensions.radius15 * 3.466667),
                    height: (Dimensions.radius15 * 3.466667),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(
                        (Dimensions.radius15 * 0.933333),
                      ),
                    ),
                    child: const Icon(
                      Icons.local_shipping,
                      color: AppColors.primary,
                    ),
                  ),
                  SizedBox(width: (Dimensions.width10 * 1.4)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          truck.number,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: (Dimensions.font16 * 1.0625),
                            color: colors.textPrimary,
                          ),
                        ),
                        if (truck.driverName.isNotEmpty)
                          Text(
                            'Driver: ${truck.driverName}'
                            '${truck.driverPhone.isNotEmpty ? ' · ${truck.driverPhone}' : ''}',
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: (Dimensions.font16 * 0.8125),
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
                              fontSize: (Dimensions.font16 * 0.78125),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 1.2)),
            Row(
              children: [
                Expanded(
                  child: _stat(context, 'Total loads', '${loads.length}'),
                ),
                SizedBox(width: (Dimensions.width10 * 1.2)),
                Expanded(
                  child: _stat(context, 'Sales handled', Fmt.money(totalSales)),
                ),
              ],
            ),
            SizedBox(height: (Dimensions.height10 * 1.6)),
            Text(
              'Load history',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: (Dimensions.font16 * 0.9375),
                color: colors.textPrimary,
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 0.8)),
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
                  padding: EdgeInsets.only(bottom: (Dimensions.height10 * 0.8)),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(
                      (Dimensions.radius15 * 0.8),
                    ),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => LoadDetailPage(loadId: l.id),
                      ),
                    ),
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: (Dimensions.width10 * 1.4),
                        vertical: (Dimensions.height10 * 1.2),
                      ),
                      decoration: BoxDecoration(
                        color: colors.card,
                        borderRadius: BorderRadius.circular(
                          (Dimensions.radius15 * 0.8),
                        ),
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
                                    fontSize: (Dimensions.font16 * 0.84375),
                                  ),
                                ),
                                Text(
                                  '${customer?.name ?? ''} · ${Fmt.date(l.loadedAt)}',
                                  style: TextStyle(
                                    color: colors.textTertiary,
                                    fontSize: (Dimensions.font16 * 0.75),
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
      ),
    );
  }

  Widget _stat(BuildContext context, String label, String value) {
    final colors = context.colors;
    return SectionCard(
      padding: EdgeInsets.all((Dimensions.width10 * 1.4)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: (Dimensions.font16 * 0.78125),
            ),
          ),
          SizedBox(height: (Dimensions.height10 * 0.4)),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: (Dimensions.font16 * 1.125),
              color: colors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
