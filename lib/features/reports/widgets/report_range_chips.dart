import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../model/report_range.dart';

/// Horizontally scrollable row of range presets plus a Custom chip.
///
/// The page owns the selection and the custom date picker; this widget only
/// reports taps. [customLabel] shows the chosen dates once a custom range is
/// active (for example "3 Dec – 12 Dec"), otherwise "Custom".
class ReportRangeChips extends StatelessWidget {
  const ReportRangeChips({
    super.key,
    required this.selected,
    required this.onSelect,
    this.customLabel,
  });

  final ReportPreset selected;
  final ValueChanged<ReportPreset> onSelect;
  final String? customLabel;

  static const _presets = <(ReportPreset, String)>[
    (ReportPreset.today, 'Today'),
    (ReportPreset.yesterday, 'Yesterday'),
    (ReportPreset.last7Days, 'Last 7 days'),
    (ReportPreset.thisMonth, 'This month'),
  ];

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    return SizedBox(
      height: dimensions.touchHeight(44),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: dimensions.width(16)),
        child: Row(
          children: [
            for (final (preset, label) in _presets) ...[
              _Chip(
                label: label,
                selected: selected == preset,
                onTap: () => onSelect(preset),
              ),
              SizedBox(width: dimensions.width(8)),
            ],
            _Chip(
              label: customLabel ?? 'Custom',
              icon: Icons.date_range_outlined,
              selected: selected == ReportPreset.custom,
              onTap: () => onSelect(ReportPreset.custom),
            ),
          ],
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Material(
      color: selected ? AppColors.primary : colors.card,
      shape: StadiumBorder(
        side: BorderSide(color: selected ? AppColors.primary : colors.border),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: dimensions.width(14)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: dimensions.scale(15),
                  color: selected ? Colors.white : colors.textPrimary,
                ),
                SizedBox(width: dimensions.width(6)),
              ],
              Text(
                label,
                style: TextStyle(
                  color: selected ? Colors.white : colors.textPrimary,
                  fontSize: dimensions.font(12),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
