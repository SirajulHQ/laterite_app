import 'package:flutter/widgets.dart';

import '../../features/loading/controller/repository_provider.dart';
import 'error_helper.dart';
import 'toastification_helper.dart';

/// Pull-to-refresh for a screen that shows records from the repository's
/// in-memory copy (the detail screens): reloads the whole repository and tells
/// the user ONCE if that fails.
///
/// A failed reload leaves what is on screen exactly as it was: the repository
/// reads everything first and only swaps its data in when all of it arrived.
///
/// Meant to be passed straight to a `RefreshIndicator`:
/// `onRefresh: () => refreshRepository(context)`.
Future<void> refreshRepository(BuildContext context) async {
  try {
    await RepositoryScope.read(context).refresh();
  } catch (error) {
    if (context.mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }
}
