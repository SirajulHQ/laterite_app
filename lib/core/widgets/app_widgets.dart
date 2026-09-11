import 'package:flutter/material.dart';

import '../apptheme/apptheme.dart';
import '../enums/enums.dart';
import '../utils/dimensions.dart';

/// A titled surface card used throughout the app.
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    this.title,
    this.trailing,
    required this.child,
    this.padding,
  });

  final String? title;
  final Widget? trailing;
  final Widget child;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(Dimensions.r(14)),
        border: Border.all(color: colors.border),
      ),
      padding: padding ?? EdgeInsets.all(Dimensions.w(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    title!,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: Dimensions.sp(15),
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
            SizedBox(height: Dimensions.h(12)),
          ],
          child,
        ],
      ),
    );
  }
}

/// Colored pill for a payment status.
class PaymentStatusChip extends StatelessWidget {
  const PaymentStatusChip({
    super.key,
    required this.status,
    this.dense = false,
  });

  final PaymentStatus status;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (status) {
      PaymentStatus.paid => (
        AppColors.ok.withValues(alpha: 0.12),
        AppColors.ok,
      ),
      PaymentStatus.partial => (
        AppColors.warning.withValues(alpha: 0.15),
        AppColors.warning,
      ),
      PaymentStatus.credit => (
        AppColors.warn.withValues(alpha: 0.12),
        AppColors.warn,
      ),
    };
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: dense ? Dimensions.w(8) : Dimensions.w(10),
        vertical: dense ? Dimensions.h(3) : Dimensions.h(5),
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Dimensions.r(20)),
      ),
      child: Text(
        status.label,
        style: TextStyle(
          color: fg,
          fontSize: dense ? Dimensions.sp(11) : Dimensions.sp(12),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Generic empty-state placeholder.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(Dimensions.w(32)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: Dimensions.r(56), color: colors.textTertiary),
            SizedBox(height: Dimensions.h(16)),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: Dimensions.sp(16),
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
            if (message != null) ...[
              SizedBox(height: Dimensions.h(6)),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: Dimensions.sp(13),
                ),
              ),
            ],
            if (action != null) ...[
              SizedBox(height: Dimensions.h(20)),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// A small labelled key/value row used in detail screens.
class DetailRow extends StatelessWidget {
  const DetailRow({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
    this.bold = false,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: Dimensions.h(5)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: Dimensions.w(130),
            child: Text(
              label,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: Dimensions.sp(13),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                color: valueColor ?? colors.textPrimary,
                fontSize: Dimensions.sp(13.5),
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Circle avatar with initials from a name.
class InitialsAvatar extends StatelessWidget {
  const InitialsAvatar({super.key, required this.name, this.size, this.color});

  final String name;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final parts = name.trim().split(RegExp(r'\s+'));
    final initials = parts.isEmpty || parts.first.isEmpty
        ? '?'
        : (parts.length == 1
                  ? parts.first.substring(0, 1)
                  : parts.first.substring(0, 1) + parts.last.substring(0, 1))
              .toUpperCase();
    final c = color ?? AppColors.primary;
    final dim = size ?? Dimensions.r(44);
    return Container(
      width: dim,
      height: dim,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        shape: BoxShape.circle,
      ),
      child: Text(
        initials,
        style: TextStyle(
          color: c,
          fontWeight: FontWeight.w700,
          fontSize: dim * 0.36,
        ),
      ),
    );
  }
}
