import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../model/truck.dart';

/// Compatibility names kept for existing Truck callers. The visual primitives
/// live in core so other features share one implementation.
typedef FleetCard = AppOutlinedCard;
typedef FleetDivider = AppOutlinedDivider;

/// Green "Active" or peach "Service" pill.
class TruckStatusPill extends StatelessWidget {
  const TruckStatusPill({super.key, required this.status});

  final TruckStatus status;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Container(
      height: d.scale(24),
      padding: EdgeInsets.symmetric(horizontal: d.width(12)),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: status == TruckStatus.active
            ? AppColors.successContainer
            : AppColors.serviceContainer,
        borderRadius: BorderRadius.circular(AppRadii.full),
      ),
      child: Text(
        status.label,
        style: TextStyle(
          color: context.colors.textPrimary,
          fontSize: d.font(12),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
