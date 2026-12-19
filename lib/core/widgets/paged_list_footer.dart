import 'package:flutter/material.dart';

import '../apptheme/apptheme.dart';
import '../utils/dimensions.dart';
import 'paged_list_controller.dart';

/// Shared footer for lists driven by [PagedListController].
///
/// It renders the controller's incremental-loading spinner, retry state and
/// end marker. The first-page loading/error UI stays with each screen because
/// those states replace the whole body rather than sit after existing rows.
class PagedListFooter<T> extends StatelessWidget {
  const PagedListFooter({super.key, required this.controller});

  final PagedListController<T> controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c.isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (c.error != null && !c.isLoadingFirst) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: Dimensions.height10),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'Could not load more',
              style: TextStyle(
                color: context.colors.textSecondary,
                fontSize: Dimensions.font16 * 0.8125,
              ),
            ),
            SizedBox(width: Dimensions.width10),
            TextButton(onPressed: c.retry, child: const Text('Retry')),
          ],
        ),
      );
    }
    if (!c.hasMore) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: Dimensions.height10),
        child: Center(
          child: Text(
            '— end of list —',
            style: TextStyle(
              color: context.colors.textTertiary,
              fontSize: Dimensions.font16 * 0.75,
            ),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}
