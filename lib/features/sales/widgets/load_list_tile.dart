import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../loading/controller/repository_scope.dart';
import '../../loading/model/load_entry.dart';
import '../view/load_detail_page.dart';

/// Reusable list tile for a load, used by Sales History and Dashboard.
class LoadListTile extends StatelessWidget {
  const LoadListTile({
    super.key,
    required this.load,
    this.onMutated,
    this.dashboardStyle = false,
  });

  final LoadEntry load;
  final VoidCallback? onMutated;
  final bool dashboardStyle;

  Future<void> _open(BuildContext context) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LoadDetailPage(loadId: load.id, initial: load),
      ),
    );
    onMutated?.call();
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final colors = context.colors;
    final customer = repo.customerById(load.customerId);
    final truck = repo.truckById(load.truckId);
    final unit = MeasurementUnit.fromName(load.unit);

    return _buildTile(
      context,
      colors,
      customer?.name ?? 'Customer',
      truck?.number ?? 'Truck',
      unit,
    );
  }

  Widget _buildTile(
    BuildContext context,
    AppThemeColors colors,
    String customerName,
    String truckNumber,
    MeasurementUnit unit,
  ) {
    final dimensions = context.dimensions;
    final compact = dashboardStyle;
    final challan = load.challanNumber.trim();
    final challanLabel = challan.isEmpty
        ? ''
        : challan.startsWith('#')
        ? challan
        : '#$challan';

    return Material(
      color: colors.card,
      borderRadius: BorderRadius.circular(dimensions.scale(compact ? 8 : 10)),
      child: InkWell(
        borderRadius: BorderRadius.circular(dimensions.scale(compact ? 8 : 10)),
        onTap: () => _open(context),
        child: Container(
          padding: EdgeInsets.all(dimensions.width(compact ? 12 : 14)),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(
              dimensions.scale(compact ? 8 : 10),
            ),
            border: Border.all(color: colors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$truckNumber'
                      '${challanLabel.isEmpty ? '' : ' · $challanLabel'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: dimensions.font(compact ? 12.5 : 15),
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  SizedBox(width: dimensions.width(8)),
                  _LoadStatusChip(status: load.paymentStatus, dense: compact),
                ],
              ),
              SizedBox(height: dimensions.height(4)),
              Text(
                customerName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: dimensions.font(compact ? 10.5 : 13),
                ),
              ),
              Padding(
                padding: EdgeInsets.symmetric(
                  vertical: dimensions.height(compact ? 8 : 10),
                ),
                child: Divider(height: 1, color: colors.border),
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${load.productName} · ${Fmt.qty(load.quantity)} '
                      '${_quantityUnit(unit)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: dimensions.font(compact ? 10.5 : 13),
                      ),
                    ),
                  ),
                  SizedBox(width: dimensions.width(8)),
                  Text(
                    Fmt.money(load.totalAmount),
                    style: TextStyle(
                      color: load.paymentStatus == PaymentStatus.credit
                          ? AppColors.error
                          : colors.textPrimary,
                      fontSize: dimensions.font(compact ? 12.5 : 14),
                      fontWeight: FontWeight.w800,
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

  static String _quantityUnit(MeasurementUnit unit) => switch (unit) {
    MeasurementUnit.tonnes => 'tons',
    MeasurementUnit.truckLoad => 'loads',
    _ => unit.shortLabel,
  };
}

class _LoadStatusChip extends StatelessWidget {
  const _LoadStatusChip({required this.status, this.dense = true});

  final PaymentStatus status;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final (label, background, foreground, icon) = switch (status) {
      PaymentStatus.paid => (
        'Paid',
        AppColors.successContainer,
        AppColors.success,
        Icons.check_circle_outline_rounded,
      ),
      PaymentStatus.partial => (
        'Partial',
        AppColors.warningContainer,
        AppColors.warning,
        Icons.schedule_rounded,
      ),
      PaymentStatus.credit => (
        'Due',
        AppColors.errorContainer,
        AppColors.error,
        Icons.error_outline_rounded,
      ),
    };

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: dimensions.width(dense ? 8 : 10),
        vertical: dimensions.height(dense ? 3 : 5),
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadii.full),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: dimensions.scale(dense ? 11 : 13),
            color: foreground,
          ),
          SizedBox(width: dimensions.width(dense ? 3 : 4)),
          Text(
            label,
            style: TextStyle(
              color: foreground,
              fontSize: dimensions.font(dense ? 9.5 : 11.5),
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
