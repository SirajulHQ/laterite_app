import 'package:flutter/material.dart';

import '../apptheme/apptheme.dart';
import '../utils/dimensions.dart';

/// Standard label above a field on the redesigned business forms.
class AppFormLabel extends StatelessWidget {
  const AppFormLabel(this.text, {super.key, this.lineHeight});

  final String text;

  /// Optional line height; null keeps the theme's. A screen whose reference
  /// sits labels tighter to their inputs (Trucks) passes a smaller value.
  final double? lineHeight;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    return Padding(
      padding: EdgeInsets.only(bottom: dimensions.height(6)),
      child: Text(
        text,
        style: TextStyle(
          fontSize: dimensions.font(12.5),
          fontWeight: FontWeight.w700,
          color: context.colors.textPrimary,
          height: lineHeight,
        ),
      ),
    );
  }
}

/// Standard filled-field decoration used by the redesigned business forms.
///
/// Field behavior such as validation, formatters, capitalization and line
/// count deliberately stays with each feature.
///
/// [radius], [outline] and [hintColor] default to the original form look. A
/// screen whose reference uses rounder, darker inputs (Trucks) passes them.
InputDecoration appFormInputDecoration(
  BuildContext context, {
  String? hint,
  Widget? suffix,
  double radius = 10,
  Color? outline,
  Color? hintColor,
  double hintSize = 14.5,
  FontWeight hintWeight = FontWeight.w400,
}) {
  final dimensions = context.dimensions;
  final colors = context.colors;
  final normal = outline ?? colors.textTertiary;

  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(dimensions.scale(radius)),
        borderSide: BorderSide(color: color, width: width),
      );

  return InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(
      color: hintColor ?? colors.textTertiary,
      fontSize: dimensions.font(hintSize),
      fontWeight: hintWeight,
    ),
    filled: true,
    fillColor: colors.card,
    isDense: true,
    contentPadding: EdgeInsets.symmetric(
      horizontal: dimensions.width(16),
      vertical: dimensions.height(14),
    ),
    suffixIcon: suffix,
    border: border(normal),
    enabledBorder: border(normal),
    disabledBorder: border(colors.border),
    focusedBorder: border(AppColors.primary, 1.5),
    errorBorder: border(AppColors.error),
    focusedErrorBorder: border(AppColors.error, 1.5),
  );
}

/// Amber Save action shown in a [SlateAppBar] on redesigned forms.
class AppFormSaveAction extends StatelessWidget {
  const AppFormSaveAction({
    super.key,
    this.buttonKey,
    required this.submitting,
    required this.onPressed,
  });

  final Key? buttonKey;
  final bool submitting;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    return Padding(
      padding: EdgeInsets.only(right: dimensions.width(4)),
      child: TextButton(
        key: buttonKey,
        onPressed: submitting ? null : onPressed,
        style: TextButton.styleFrom(
          foregroundColor: AppColors.accent,
          disabledForegroundColor: AppColors.accent.withValues(alpha: 0.5),
          // Built on the theme's label style so the app font is kept: a bare
          // TextStyle here would replace it with the platform default.
          textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
            fontSize: dimensions.font(15),
            fontWeight: FontWeight.w700,
          ),
        ),
        child: const Text('Save'),
      ),
    );
  }
}

/// Fixed amber submit action at the bottom of a redesigned business form.
class AppFormSubmitBar extends StatelessWidget {
  const AppFormSubmitBar({
    super.key,
    this.buttonKey,
    required this.submitting,
    required this.onPressed,
    required this.label,
    this.radius = 10,
    this.icon,
    this.enabled = true,
  });

  final Key? buttonKey;
  final bool submitting;
  final VoidCallback onPressed;
  final String label;
  final IconData? icon;

  /// Explicit business-state gate in addition to [submitting].
  final bool enabled;

  /// Button corner radius before scaling. The original forms use 10.
  final double radius;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: colors.background,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: SafeArea(
        minimum: dimensions.insets(left: 16, top: 16, right: 16, bottom: 12),
        child: SizedBox(
          height: dimensions.touchHeight(48),
          child: ElevatedButton(
            key: buttonKey,
            onPressed: (!enabled || submitting) ? null : onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: AppColors.onAccent,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(dimensions.scale(radius)),
              ),
              // Built on the theme's label style so the app font is kept: a
              // bare TextStyle would replace it with the platform default.
              textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                fontSize: dimensions.font(14.5),
                fontWeight: FontWeight.w700,
              ),
            ),
            child: submitting
                ? SizedBox(
                    width: dimensions.scale(22),
                    height: dimensions.scale(22),
                    child: CircularProgressIndicator(
                      strokeWidth: dimensions.scale(2.4),
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        AppColors.onAccent,
                      ),
                    ),
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (icon != null) ...[
                        Icon(icon, size: dimensions.scale(19)),
                        SizedBox(width: dimensions.width(8)),
                      ],
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
