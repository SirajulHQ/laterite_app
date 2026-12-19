import 'package:flutter/material.dart';

import '../apptheme/apptheme.dart';
import '../enums/enums.dart';
import '../utils/dimensions.dart';

/// Shows a standard confirmation dialog and returns `true` if the user
/// confirmed. Used before destructive actions like deletes so the behaviour
/// stays consistent across the app.
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Delete',
  String cancelLabel = 'Cancel',
  bool destructive = true,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(cancelLabel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: destructive
              ? TextButton.styleFrom(foregroundColor: AppColors.warn)
              : null,
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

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
    final isLight = Theme.of(context).brightness == Brightness.light;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(Dimensions.radius20),
        border: Border.all(color: colors.border),
        boxShadow: isLight
            ? [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: 0.06),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ]
            : null,
      ),
      padding: padding ?? EdgeInsets.all((Dimensions.width10 * 1.6)),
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
                      fontSize: (Dimensions.font16 * 0.9375),
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
            SizedBox(height: (Dimensions.height10 * 1.2)),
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
    this.referenceStyle = false,
  });

  final PaymentStatus status;
  final bool dense;
  final bool referenceStyle;

  @override
  Widget build(BuildContext context) {
    if (referenceStyle) return _buildReference(context);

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
        horizontal: dense ? (Dimensions.width10 * 0.8) : Dimensions.width10,
        vertical: dense
            ? (Dimensions.height10 * 0.3)
            : (Dimensions.height10 * 0.5),
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Dimensions.radius20),
      ),
      child: Text(
        status.label,
        style: TextStyle(
          color: fg,
          fontSize: dense
              ? (Dimensions.font16 * 0.6875)
              : (Dimensions.font16 * 0.75),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildReference(BuildContext context) {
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
        horizontal: dimensions.width(10),
        vertical: dimensions.height(5),
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadii.full),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: dimensions.scale(13), color: foreground),
          SizedBox(width: dimensions.width(4)),
          Text(
            label,
            style: TextStyle(
              color: foreground,
              fontSize: dimensions.font(12),
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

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
        padding: EdgeInsets.all((Dimensions.width10 * 3.2)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: (Dimensions.radius15 * 3.733333),
              color: colors.textTertiary,
            ),
            SizedBox(height: (Dimensions.height10 * 1.6)),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: Dimensions.font16,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
            if (message != null) ...[
              SizedBox(height: (Dimensions.height10 * 0.6)),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: (Dimensions.font16 * 0.8125),
                ),
              ),
            ],
            if (action != null) ...[
              SizedBox(height: Dimensions.height20),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Shown when a list has rows but a search or filter hides all of them.
///
/// Unlike [EmptyState] for a list with no data, it never offers to add a
/// record: the way out is to clear the search or filter.
class NoMatchesState extends StatelessWidget {
  const NoMatchesState({
    super.key,
    this.title = 'No matches',
    this.message,
    required this.onClear,
  });

  final String title;

  /// Says what is applied, for example "No customer owes anything.".
  final String? message;

  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.search_off,
      title: title,
      message: message,
      action: OutlinedButton(
        key: const ValueKey('no-matches-clear'),
        onPressed: onClear,
        child: const Text('Clear filters'),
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
      padding: EdgeInsets.symmetric(vertical: (Dimensions.height10 * 0.5)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: (Dimensions.width10 * 13),
            child: Text(
              label,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: (Dimensions.font16 * 0.8125),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                color: valueColor ?? colors.textPrimary,
                fontSize: (Dimensions.font16 * 0.84375),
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
///
/// By default it uses a soft tint of [color] (12% fill, [color] text). Pass
/// [background] and [foreground] for the solid two-tone style the reference
/// customer cards use (filled circle, contrasting initials).
class InitialsAvatar extends StatelessWidget {
  const InitialsAvatar({
    super.key,
    required this.name,
    this.size,
    this.color,
    this.background,
    this.foreground,
  });

  final String name;
  final double? size;
  final Color? color;

  /// Solid fill for the two-tone style. When set, [foreground] colors the text.
  final Color? background;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final parts = name.trim().split(RegExp(r'\s+'));
    final initials = parts.isEmpty || parts.first.isEmpty
        ? '?'
        : (parts.length == 1
                  ? parts.first.substring(0, 1)
                  : parts.first.substring(0, 1) + parts.last.substring(0, 1))
              .toUpperCase();
    final solid = background != null;
    final c = color ?? AppColors.primary;
    final fill = solid ? background! : c.withValues(alpha: 0.12);
    final text = solid ? (foreground ?? Colors.white) : c;
    final dim = size ?? (Dimensions.radius15 * 2.933333);
    return Container(
      width: dim,
      height: dim,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
      child: Text(
        initials,
        style: TextStyle(
          color: text,
          fontWeight: FontWeight.w700,
          fontSize: dim * 0.36,
        ),
      ),
    );
  }
}
