import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../controller/csv_exporter.dart';

/// The modal "Exporting your data" dialog.
///
/// It shows which collection is being written, a running row count and a
/// progress bar: determinate when the server's head-only count is known,
/// indeterminate otherwise (the count failed, or has not arrived yet, or the
/// file is a small one written in one go). The export carries on either way.
///
/// It cannot be dismissed by the system back button or by tapping outside it
/// (the caller shows it with `barrierDismissible: false`, and [PopScope] here
/// refuses a pop): the only ways out are the export finishing or Cancel. Cancel
/// asks the exporter to stop; the dialog then reads "Cancelling…" and stays
/// until the exporter has deleted its partial files and returned.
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
