import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../model/truck.dart';

/// The white, softly outlined 16-radius card of the Trucks reference screens.
/// Tappable when [onTap] is set.
class FleetCard extends StatelessWidget {
  const FleetCard({super.key, required this.child, this.onTap, this.padding});

  final Widget child;
  final VoidCallback? onTap;

  /// Defaults to 16 on every side.
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final content = Padding(
      padding: padding ?? EdgeInsets.all(d.width(16)),
      child: child,
    );
    return Material(
      color: context.colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(d.scale(16)),
        side: const BorderSide(color: AppColors.cardOutline),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
    );
  }
}

/// The hairline divider inside a [FleetCard].
class FleetDivider extends StatelessWidget {
  const FleetDivider({super.key});

  @override
  Widget build(BuildContext context) =>
      Container(height: 1, color: AppColors.cardDivider);
}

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
