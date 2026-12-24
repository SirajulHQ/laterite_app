import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../model/attendance_status.dart';
import 'labour_sheet_widgets.dart';

class AttendanceChoice {
  const AttendanceChoice(this.status);

  final AttendanceStatus? status;
}

Future<AttendanceChoice?> showAttendanceStatusSheet(
  BuildContext context, {
  required DateTime date,
  required AttendanceStatus? current,
}) => showLabourSheet<AttendanceChoice>(
  context,
  builder: (_) => _AttendanceStatusSheet(date: date, current: current),
);

class _AttendanceStatusSheet extends StatelessWidget {
  const _AttendanceStatusSheet({required this.date, required this.current});

  final DateTime date;
  final AttendanceStatus? current;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final choices = <(AttendanceStatus, String, Color)>[
      (AttendanceStatus.present, 'Present', AppColors.success),
      (AttendanceStatus.absent, 'Absent', AppColors.warn),
      (AttendanceStatus.off, 'Weekly off', AppColors.textMuted),
    ];

    return SafeArea(
      top: false,
      child: Padding(
        padding: dimensions.insets(left: 16, top: 10, right: 16, bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: dimensions.width(42),
                height: dimensions.height(4),
                decoration: BoxDecoration(
                  color: colors.border,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
            SizedBox(height: dimensions.height(16)),
            Text(
              'Mark Attendance',
              style: TextStyle(
                fontSize: dimensions.font(18),
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              Fmt.date(date),
              style: TextStyle(
                color: AppColors.textMuted,
                fontSize: dimensions.font(12.5),
              ),
            ),
            SizedBox(height: dimensions.height(10)),
            for (final choice in choices)
              ListTile(
                key: ValueKey('attendance-choice-${choice.$1.name}'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.circle, color: choice.$3, size: 16),
                title: Text(choice.$2),
                trailing: current == choice.$1
                    ? const Icon(Icons.check_rounded, color: AppColors.primary)
                    : null,
                selected: current == choice.$1,
                onTap: () =>
                    Navigator.pop(context, AttendanceChoice(choice.$1)),
              ),
            const Divider(),
            ListTile(
              key: const ValueKey('attendance-choice-clear'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.clear_rounded),
              title: const Text('Clear'),
              enabled: current != null,
              onTap: current == null
                  ? null
                  : () => Navigator.pop(context, const AttendanceChoice(null)),
            ),
          ],
        ),
      ),
    );
  }
}
