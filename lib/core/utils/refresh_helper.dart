import 'package:flutter/widgets.dart';

import '../../features/loading/controller/repository_provider.dart';
import 'error_helper.dart';
import 'toastification_helper.dart';

/// Pull-to-refresh helper that reloads the repository and shows a toast on error.
Future<void> refreshRepository(BuildContext context) async {
  try {
    await RepositoryScope.read(context).refresh();
  } catch (error) {
    if (context.mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }
}
