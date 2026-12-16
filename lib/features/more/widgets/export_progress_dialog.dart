import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../controller/csv_exporter.dart';

/// Modal progress dialog shown while exporting CSV files.
class ExportProgressDialog extends StatelessWidget {
  const ExportProgressDialog({
    super.key,
    required this.progress,
    required this.cancelling,
    required this.onCancel,
  });

  final ValueListenable<ExportProgress> progress;

  /// True once Cancel has been pressed.
  final ValueListenable<bool> cancelling;

  final VoidCallback onCancel;

  static final NumberFormat _count = NumberFormat.decimalPattern();

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('Exporting your data'),
        content: ValueListenableBuilder<ExportProgress>(
          valueListenable: progress,
          builder: (context, p, _) {
            final stepText = p.stepCount > 0
                ? ' (${p.stepIndex + 1} of ${p.stepCount})'
                : '';
            final total = p.total;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Writing ${p.label}$stepText'),
                const SizedBox(height: 12),
                LinearProgressIndicator(value: p.fraction),
                if (p.countsRows) ...[
                  const SizedBox(height: 8),
                  Text(
                    total == null
                        ? '${_count.format(p.rows)} rows'
                        : '${_count.format(p.rows)} of ${_count.format(total)} '
                              'rows',
                  ),
                ],
              ],
            );
          },
        ),
        actions: [
          ValueListenableBuilder<bool>(
            valueListenable: cancelling,
            builder: (context, isCancelling, _) => TextButton(
              onPressed: isCancelling ? null : onCancel,
              child: Text(isCancelling ? 'Cancelling…' : 'Cancel'),
            ),
          ),
        ],
      ),
    );
  }
}
