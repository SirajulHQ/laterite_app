import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/quarry_time.dart';
import '../../../core/widgets/app_segmented_control.dart';

enum LabourRelativeDate { today, yesterday }

extension LabourRelativeDateValue on LabourRelativeDate {
  DateTime resolve([DateTime? now]) {
    final today = QuarryTime.today(now);
    return this == LabourRelativeDate.today
        ? today
        : today.subtract(const Duration(days: 1));
  }
}

class LabourDateSelector extends StatelessWidget {
  const LabourDateSelector({
    super.key,
    required this.value,
    required this.onChanged,
    this.today,
    this.periodStart,
  });

  final LabourRelativeDate value;
  final ValueChanged<LabourRelativeDate>? onChanged;
  final DateTime? today;
  final DateTime? periodStart;

  bool _isOpen(DateTime date) =>
      periodStart == null || !date.isBefore(periodStart!);

  @override
  Widget build(BuildContext context) {
    final current = LabourRelativeDate.today.resolve(today);
    final yesterday = LabourRelativeDate.yesterday.resolve(today);
    return AppSegmentedControl<LabourRelativeDate>(
      key: const ValueKey('labour-date-selector'),
      options: [
        AppSegmentedOption(
          value: LabourRelativeDate.today,
          label: 'Today · ${Fmt.dayMonth(current)}',
          enabled: _isOpen(current),
        ),
        AppSegmentedOption(
          value: LabourRelativeDate.yesterday,
          label: 'Yesterday · ${Fmt.dayMonth(yesterday)}',
          enabled: _isOpen(yesterday),
        ),
      ],
      value: value,
      onChanged: onChanged,
    );
  }
}

Future<T?> showLabourSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool isDismissible = true,
  bool enableDrag = true,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  isDismissible: isDismissible,
  enableDrag: enableDrag,
  useSafeArea: true,
  backgroundColor: context.colors.card,
  barrierColor: Colors.black54,
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(
      top: Radius.circular(context.dimensions.scale(24)),
    ),
  ),
  clipBehavior: Clip.antiAlias,
  builder: builder,
);

class LabourSheetShell extends StatelessWidget {
  const LabourSheetShell({
    super.key,
    required this.title,
    required this.subtitle,
    required this.body,
    required this.footer,
    required this.submitting,
  });

  final String title;
  final String subtitle;
  final Widget body;
  final Widget footer;
  final bool submitting;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;

    return PopScope(
      canPop: !submitting,
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        padding: EdgeInsets.only(bottom: keyboard),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(height: dimensions.height(10)),
              Container(
                width: dimensions.width(42),
                height: dimensions.height(4),
                decoration: BoxDecoration(
                  color: colors.border,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              Padding(
                padding: dimensions.insets(
                  left: 16,
                  top: 12,
                  right: 8,
                  bottom: 12,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: dimensions.font(18),
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          SizedBox(height: dimensions.height(3)),
                          Text(
                            subtitle,
                            style: TextStyle(
                              color: AppColors.textMuted,
                              fontSize: dimensions.font(12.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('labour-sheet-close'),
                      tooltip: 'Close',
                      onPressed: submitting
                          ? null
                          : () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: SingleChildScrollView(
                  padding: dimensions.insets(
                    left: 16,
                    top: 16,
                    right: 16,
                    bottom: 16,
                  ),
                  child: body,
                ),
              ),
              footer,
            ],
          ),
        ),
      ),
    );
  }
}

class LabourSheetFooter extends StatelessWidget {
  const LabourSheetFooter({
    super.key,
    required this.actionKey,
    required this.label,
    required this.onSubmit,
    required this.enabled,
    required this.submitting,
  });

  final Key actionKey;
  final String label;
  final VoidCallback onSubmit;
  final bool enabled;
  final bool submitting;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(dimensions.scale(12)),
    );
    return Container(
      decoration: BoxDecoration(
        color: colors.card,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: SafeArea(
        top: false,
        minimum: dimensions.insets(left: 16, top: 12, right: 16, bottom: 12),
        child: Row(
          children: [
            Expanded(
              child: SizedBox(
                height: dimensions.touchHeight(48),
                child: OutlinedButton(
                  key: const ValueKey('labour-sheet-cancel'),
                  onPressed: submitting ? null : () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(shape: shape),
                  child: const Text('Cancel'),
                ),
              ),
            ),
            SizedBox(width: dimensions.width(10)),
            Expanded(
              flex: 2,
              child: SizedBox(
                height: dimensions.touchHeight(48),
                child: ElevatedButton(
                  key: actionKey,
                  onPressed: enabled && !submitting ? onSubmit : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: AppColors.onAccent,
                    shape: shape,
                    elevation: 0,
                  ),
                  child: submitting
                      ? SizedBox(
                          width: dimensions.scale(22),
                          height: dimensions.scale(22),
                          child: const CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: AppColors.onAccent,
                          ),
                        )
                      : Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class LabourDarkSummary extends StatelessWidget {
  const LabourDarkSummary({
    super.key,
    required this.label,
    required this.value,
    required this.secondary,
  });

  final String label;
  final String value;
  final String secondary;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    return Container(
      width: double.infinity,
      padding: dimensions.insets(left: 16, top: 14, right: 16, bottom: 14),
      decoration: BoxDecoration(
        color: AppColors.primary,
        borderRadius: BorderRadius.circular(dimensions.scale(14)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: AppColors.onPrimaryMuted,
                    fontSize: dimensions.font(12.5),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: dimensions.height(3)),
                Text(
                  secondary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: dimensions.font(13),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: dimensions.width(12)),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                value,
                maxLines: 1,
                style: TextStyle(
                  color: AppColors.accent,
                  fontSize: dimensions.font(20),
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

@immutable
class LabourQuickOption {
  const LabourQuickOption({required this.value, required this.label});

  final String value;
  final String label;
}

class LabourQuickChips extends StatelessWidget {
  const LabourQuickChips({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final List<LabourQuickOption> options;
  final String? selected;
  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: context.dimensions.width(8),
    runSpacing: context.dimensions.height(8),
    children: [
      for (final option in options)
        ChoiceChip(
          key: ValueKey('labour-quick-${option.value}'),
          label: Text(option.label),
          selected: selected == option.value,
          onSelected: onSelected == null
              ? null
              : (_) => onSelected!(option.value),
        ),
    ],
  );
}
