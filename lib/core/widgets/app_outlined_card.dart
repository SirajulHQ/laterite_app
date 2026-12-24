import 'package:flutter/material.dart';

import '../apptheme/apptheme.dart';
import '../utils/dimensions.dart';

/// Neutral outlined surface used by reference-driven list and detail screens.
class AppOutlinedCard extends StatelessWidget {
  const AppOutlinedCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// Defaults to 16 logical reference pixels on every side.
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final content = Padding(
      padding: padding ?? EdgeInsets.all(dimensions.width(16)),
      child: child,
    );
    return Material(
      color: context.colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(dimensions.scale(16)),
        side: const BorderSide(color: AppColors.cardOutline),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
    );
  }
}

/// Hairline divider used inside [AppOutlinedCard].
class AppOutlinedDivider extends StatelessWidget {
  const AppOutlinedDivider({super.key});

  @override
  Widget build(BuildContext context) =>
      Container(height: 1, color: AppColors.cardDivider);
}
