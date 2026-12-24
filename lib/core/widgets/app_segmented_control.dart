import 'package:flutter/material.dart';

import '../apptheme/apptheme.dart';
import '../utils/dimensions.dart';

@immutable
class AppSegmentedOption<T> {
  const AppSegmentedOption({
    required this.value,
    required this.label,
    this.enabled = true,
  });

  final T value;
  final String label;
  final bool enabled;
}

/// Equal-width 48px segmented selector used for compact form choices.
class AppSegmentedControl<T> extends StatelessWidget {
  const AppSegmentedControl({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final List<AppSegmentedOption<T>> options;
  final T value;

  /// Null disables every segment while preserving the selected value.
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final globallyEnabled = onChanged != null;
    final radius = BorderRadius.circular(dimensions.scale(12));

    return Container(
      height: dimensions.touchHeight(48),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: radius,
        border: Border.all(color: AppColors.cardOutline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          for (var index = 0; index < options.length; index++) ...[
            if (index > 0) Container(width: 1, color: AppColors.cardOutline),
            Expanded(
              child: _Segment<T>(
                option: options[index],
                selected: options[index].value == value,
                enabled: globallyEnabled && options[index].enabled,
                onTap: globallyEnabled && options[index].enabled
                    ? () => onChanged!(options[index].value)
                    : null,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Segment<T> extends StatelessWidget {
  const _Segment({
    required this.option,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final AppSegmentedOption<T> option;
  final bool selected;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final foreground = selected ? Colors.white : colors.textPrimary;

    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: option.label,
      child: Material(
        color: selected ? AppColors.primary : colors.card,
        child: InkWell(
          onTap: onTap,
          child: Center(
            child: Text(
              option.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: enabled
                    ? foreground
                    : foreground.withValues(alpha: 0.45),
                fontSize: dimensions.font(13.5),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
