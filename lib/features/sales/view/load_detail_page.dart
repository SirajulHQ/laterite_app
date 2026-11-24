import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/by_id_loader.dart';
import '../../../core/enums/enums.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import '../../loading/model/load_entry.dart';
import '../../loading/view/load_form_page.dart';
import '../../challan/view/challan_page.dart';
import '../../payments/view/payment_form_page.dart';

/// Full detail of a single load / sale transaction.
///
/// The load is read by id from the server ([ByIdLoader]), so the screen works
/// whether or not the repository happens to hold the row in memory. Pass
/// [initial] when the caller already has the row (a tile in a list, a load
/// that was just saved): it is shown at once and re-read straight away.
/// Customer, truck and product names still come from the repository's masters.
class LoadDetailPage extends StatelessWidget {
  const LoadDetailPage({super.key, required this.loadId, this.initial});

  final String loadId;
  final LoadEntry? initial;

  @override
  Widget build(BuildContext context) {
    return ByIdLoader<LoadEntry>(
      title: 'Load Details',
      notFoundMessage: 'This load no longer exists',
      initial: initial,
      fetch: (repo) => repo.fetchLoad(loadId),
      equals: (a, b) => mapEquals(a.toJson(), b.toJson()),
      builder: (context, load, handle) => _content(context, load, handle),
    );
  }

  Widget _content(BuildContext context, LoadEntry load, ByIdHandle handle) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final customer = repo.customerById(load.customerId);
    final truck = repo.truckById(load.truckId);
    final product = repo.productById(load.productId);
    final unit = MeasurementUnit.fromName(load.unit);
    final balance = load.totalAmount - load.paidAmount;
    final colors = context.colors;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Load Details'),
        actions: canWrite
            ? [
                IconButton(
                  tooltip: 'Edit',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => LoadFormPage.edit(load)),
                  ),
                ),
                IconButton(
                  tooltip: 'Delete',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final ok = await confirmDialog(
                      context,
                      title: 'Delete load?',
                      message:
                          'Delete this load? $loadPaymentsCascadeNote '
                          '$recentlyDeletedNote',
                    );
                    if (!ok || !context.mounted) return;
                    try {
                      // Marks the page as closing BEFORE the repository
                      // notifies, so no reload lands on "no longer exists".
                      final repository = RepositoryScope.read(context);
                      await handle.closeAfter(
                        () => repository.deleteLoad(loadId),
                      );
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
        onRefresh: handle.refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
          children: [
            SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          product?.name ?? 'Product',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: (Dimensions.font16 * 1.0625),
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                      PaymentStatusChip(status: load.paymentStatus),
                    ],
                  ),
                  SizedBox(height: (Dimensions.height10 * 0.4)),
                  Text(
                    'Challan ${load.challanNumber}',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.8125),
                    ),
                  ),
                  Divider(height: (Dimensions.height10 * 2.4)),
                  DetailRow(label: 'Date', value: Fmt.dateTime(load.loadedAt)),
                  DetailRow(label: 'Customer', value: customer?.name ?? '—'),
                  DetailRow(label: 'Truck', value: truck?.number ?? '—'),
                  if (load.driverName.isNotEmpty)
                    DetailRow(
                      label: 'Driver',
                      value:
                          '${load.driverName}${load.driverPhone.isNotEmpty ? ' · ${load.driverPhone}' : ''}',
                    ),
                  DetailRow(
                    label: 'Quantity',
                    value: '${Fmt.qty(load.quantity)} ${unit.shortLabel}',
                  ),
                  DetailRow(
                    label: 'Rate',
                    value: '${Fmt.money(load.rate)} / ${unit.shortLabel}',
                  ),
                  if (load.notes.isNotEmpty)
                    DetailRow(label: 'Notes', value: load.notes),
                ],
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 1.2)),
            SectionCard(
              title: 'Amount',
              child: Column(
                children: [
                  DetailRow(
                    label: 'Total',
                    value: Fmt.money(load.totalAmount),
                    bold: true,
                  ),
                  DetailRow(
                    label: 'Paid',
                    value: Fmt.money(load.paidAmount),
                    valueColor: AppColors.ok,
                  ),
                  DetailRow(
                    label: 'Balance',
                    value: Fmt.money(balance),
                    valueColor: balance > 0.5 ? AppColors.warn : AppColors.ok,
                    bold: true,
                  ),
                  DetailRow(label: 'Method', value: load.paymentMethod.label),
                ],
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 1.6)),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            ChallanPage(loadId: loadId, initial: load),
                      ),
                    ),
                    icon: Icon(
                      Icons.receipt_long,
                      size: (Dimensions.radius15 * 1.2),
                    ),
                    label: const Text('Challan'),
                  ),
                ),
                if (canWrite && balance > 0.5) ...[
                  SizedBox(width: (Dimensions.width10 * 1.2)),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PaymentFormPage(
                            customerId: load.customerId,
                            loadId: loadId,
                            suggestedAmount: balance,
                          ),
                        ),
                      ),
                      icon: Icon(
                        Icons.payments_outlined,
                        size: (Dimensions.radius15 * 1.2),
                      ),
                      label: const Text('Collect'),
                    ),
                  ),
                ],
              ],
            ),
            if (canWrite) ...[
              SizedBox(height: (Dimensions.height10 * 1.2)),
              // Quickly record another trip with this load's details prefilled.
              ElevatedButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => LoadFormPage.duplicate(load),
                  ),
                ),
                icon: Icon(Icons.add, size: (Dimensions.radius15 * 1.2)),
                label: const Text('New Load'),
                style: ElevatedButton.styleFrom(
                  padding: EdgeInsets.symmetric(
                    vertical: (Dimensions.height10 * 1.4),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
