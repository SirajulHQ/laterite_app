import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/secure_screen.dart';
import '../../../core/utils/toastification_helper.dart';

/// Shows [phone]/[tempPassword] exactly once, right after `create-quarry`,
/// `create-user`, or `reset-user-password` succeeds — the server never
/// returns either again after this.
///
/// While open, Android's `FLAG_SECURE` is set ([SecureScreen]) so the
/// credentials can't be captured by a screenshot or screen recording, and
/// show as blank in the recent-apps preview; it's cleared again as soon as
/// the dialog closes, success or not, via the `finally`.
///
/// `phone`/`tempPassword` live only as this function's parameters and the
/// dialog widget's constructor fields — never a `TextEditingController`,
/// never assigned to any `State` field on the calling screen. Once
/// [showCredentialsDialog] returns, nothing in the app still holds them;
/// Dart's garbage collector is free to reclaim the strings exactly when a
/// screenshot/log would otherwise have outlived the dialog.
Future<void> showCredentialsDialog(
  BuildContext context, {
  required String title,
  required String phone,
  required String tempPassword,
  String? extraWarning,
}) async {
  await SecureScreen.enable();
  if (!context.mounted) {
    await SecureScreen.disable();
    return;
  }
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CredentialsDialogContent(
        title: title,
        phone: phone,
        tempPassword: tempPassword,
        extraWarning: extraWarning,
      ),
    );
  } finally {
    await SecureScreen.disable();
  }
}

class _CredentialsDialogContent extends StatelessWidget {
  const _CredentialsDialogContent({
    required this.title,
    required this.phone,
    required this.tempPassword,
    this.extraWarning,
  });

  final String title;
  final String phone;
  final String tempPassword;
  final String? extraWarning;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _credentialRow(context, 'Phone', phone),
            SizedBox(height: (Dimensions.height10 * 1.2)),
            _credentialRow(context, 'Temp password', tempPassword),
            SizedBox(height: (Dimensions.height10 * 1.4)),
            Text(
              'Share this with the owner now; it will not be shown again.',
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: (Dimensions.font16 * 0.8125),
              ),
            ),
            SizedBox(height: (Dimensions.height10 * 0.6)),
            Text(
              'Copied text stays on the clipboard until something else '
              'overwrites it.',
              style: TextStyle(
                color: colors.textTertiary,
                fontSize: (Dimensions.font16 * 0.75),
              ),
            ),
            if (extraWarning != null) ...[
              SizedBox(height: (Dimensions.height10 * 0.6)),
              Text(
                extraWarning!,
                style: TextStyle(
                  color: AppColors.warn,
                  fontWeight: FontWeight.w600,
                  fontSize: (Dimensions.font16 * 0.8125),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Clipboard.setData(
              ClipboardData(
                text: 'Phone: $phone\nTemp password: $tempPassword',
              ),
            );
            ToastificationHelper.showSuccess(context, 'Copied to clipboard');
          },
          child: const Text('Copy'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }

  Widget _credentialRow(BuildContext context, String label, String value) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: colors.textSecondary,
            fontSize: (Dimensions.font16 * 0.75),
          ),
        ),
        SelectableText(
          value,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: (Dimensions.font16 * 1.0625),
            color: colors.textPrimary,
          ),
        ),
      ],
    );
  }
}
