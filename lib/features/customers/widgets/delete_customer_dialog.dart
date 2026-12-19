import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/data/quarry_data_source.dart';
import '../../../core/utils/delete_confirmation.dart';

/// Confirmation dialog for deleting a customer. It counts the customer's loads
/// and payments on the server (exact counts, no rows transferred) so the
/// sentence can say what will lose its customer, and keeps Delete disabled
/// until that count answers (or fails, in which case the numbers are dropped
/// but Delete is still allowed).
///
/// Returns `true` when the user confirms.
class DeleteCustomerDialog extends StatefulWidget {
  const DeleteCustomerDialog({
    super.key,
    required this.customerName,
    required this.countHistory,
  });

  final String customerName;
  final Future<CustomerHistoryCounts> Function() countHistory;

  @override
  State<DeleteCustomerDialog> createState() => _DeleteCustomerDialogState();
}

class _DeleteCustomerDialogState extends State<DeleteCustomerDialog> {
  CustomerHistoryCounts? _counts;
  bool _countFailed = false;

  @override
  void initState() {
    super.initState();
    _count();
  }

  Future<void> _count() async {
    try {
      final counts = await widget.countHistory();
      if (!mounted) return;
      setState(() => _counts = counts);
    } catch (_) {
      if (!mounted) return;
      setState(() => _countFailed = true);
    }
  }

  bool get _counting => _counts == null && !_countFailed;

  @override
  Widget build(BuildContext context) {
    final name = widget.customerName;
    final counts = _counts;

    final Widget content;
    if (_counting) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Delete "$name"?'),
          const SizedBox(height: 12),
          const Row(
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 12),
              Expanded(child: Text('Checking their loads and payments…')),
            ],
          ),
        ],
      );
    } else if (counts != null && counts.hasHistory) {
      content = Text(
        'Delete "$name"? Their ${counts.loads} load(s) and '
        '${counts.payments} payment(s) will show no customer until '
        'restored. $recentlyDeletedNote',
      );
    } else if (counts != null) {
      content = Text('Delete "$name"? $recentlyDeletedNote');
    } else {
      // The count failed: no numbers, and nothing that reads as "none".
      content = Text(
        'Delete "$name"? Their loads and payments will show no customer '
        'until restored. $recentlyDeletedNote',
      );
    }

    return AlertDialog(
      title: const Text('Delete customer?'),
      content: content,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _counting ? null : () => Navigator.pop(context, true),
          style: TextButton.styleFrom(foregroundColor: AppColors.warn),
          child: const Text('Delete'),
        ),
      ],
    );
  }
}
