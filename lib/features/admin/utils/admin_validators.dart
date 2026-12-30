import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../auth/utils/phone_normalizer.dart';

// ── Phone validators ──────────────────────────────────────────────────────────

String? validateRequiredAdminPhone(String? value) {
  final raw = value?.trim() ?? '';
  if (raw.isEmpty) return 'Enter a phone number';
  if (normalizePhoneDigits(raw) == null) {
    return 'Enter a valid 10-digit phone number';
  }
  return null;
}

String? validateOptionalAdminPhone(String? value) {
  final raw = value?.trim() ?? '';
  if (raw.isEmpty) return null;
  if (normalizePhoneDigits(raw) == null) {
    return 'Enter a valid 10-digit phone number, or leave it blank';
  }
  return null;
}

/// The quarry's contact number: a mobile or a landline with its STD code
/// (e.g. 0483 276 4100), 10 digits once +91 / 0 is dropped. Display only, so
/// unlike a login phone it need not start with 6–9.
String? validateOptionalQuarryPhone(String? value) {
  final raw = value?.trim() ?? '';
  if (raw.isEmpty) return null;
  var digits = raw.replaceAll(RegExp(r'\D'), '');
  if (digits.length == 12 && digits.startsWith('91')) {
    digits = digits.substring(2);
  }
  if (digits.length == 11 && digits.startsWith('0')) {
    digits = digits.substring(1);
  }
  if (!RegExp(r'^[1-9][0-9]{9}$').hasMatch(digits)) {
    return 'Enter a 10-digit number with STD code, or leave it blank';
  }
  return null;
}

/// "+91 98470 12345" for a mobile, "+91 483 276 4100" for a landline.
String displayQuarryPhone(String phone) {
  var digits = phone.replaceAll(RegExp(r'\D'), '');
  if (digits.length == 12 && digits.startsWith('91')) {
    digits = digits.substring(2);
  }
  if (digits.length == 11 && digits.startsWith('0')) {
    digits = digits.substring(1);
  }
  if (digits.length != 10) return phone.trim();
  if (RegExp(r'^[6-9]').hasMatch(digits)) {
    return '+91 ${digits.substring(0, 5)} ${digits.substring(5)}';
  }
  return '+91 ${digits.substring(0, 3)} ${digits.substring(3, 6)} '
      '${digits.substring(6)}';
}

String? validateOptionalGstin(String? value) {
  final gstin = value?.trim().toUpperCase() ?? '';
  if (gstin.isEmpty) return null;
  if (!RegExp(
    r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$',
  ).hasMatch(gstin)) {
    return 'Enter a valid 15-character GSTIN';
  }
  return null;
}

// ── Password validators ───────────────────────────────────────────────────────

const int kMinPasswordLength = 8;

String? validateNewPassword(String? value) {
  final v = value ?? '';
  if (v.isEmpty) return 'Enter a password';
  if (v.length < kMinPasswordLength) {
    return 'At least $kMinPasswordLength characters';
  }
  if (v.contains(' ')) return 'No spaces';
  if (!RegExp(r'[a-zA-Z]').hasMatch(v)) return 'At least one letter';
  if (!RegExp(r'[0-9]').hasMatch(v)) return 'At least one digit';
  if (!RegExp(r'[^a-zA-Z0-9 ]').hasMatch(v)) return 'At least one symbol';
  return null;
}

// ── Live password checklist ───────────────────────────────────────────────────

class PasswordChecklist extends StatelessWidget {
  const PasswordChecklist({super.key, required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final v = value.text;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _rule(
              context,
              RegExp(r'.{8,}').hasMatch(v),
              'At least 8 characters',
            ),
            _rule(context, !v.contains(' '), 'No spaces'),
            _rule(
              context,
              RegExp(r'[a-zA-Z]').hasMatch(v),
              'At least one letter',
            ),
            _rule(context, RegExp(r'[0-9]').hasMatch(v), 'At least one digit'),
            _rule(
              context,
              RegExp(r'[^a-zA-Z0-9 ]').hasMatch(v),
              'At least one symbol (e.g. @, #, !)',
            ),
          ],
        );
      },
    );
  }

  Widget _rule(BuildContext context, bool met, String label) {
    final colors = context.colors;
    return Padding(
      padding: EdgeInsets.only(top: Dimensions.height10 * 0.3),
      child: Row(
        children: [
          Icon(
            met ? Icons.check_circle_outline : Icons.radio_button_unchecked,
            size: Dimensions.font16 * 0.9,
            color: met ? Colors.green.shade600 : colors.textTertiary,
          ),
          SizedBox(width: Dimensions.width10 * 0.5),
          Text(
            label,
            style: TextStyle(
              fontSize: Dimensions.font16 * 0.75,
              color: met ? Colors.green.shade600 : colors.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}
