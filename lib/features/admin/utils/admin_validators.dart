import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../auth/utils/phone_normalizer.dart';

// ── Phone validators ──────────────────────────────────────────────────────────

/// Validates a required phone number using the exact same rule the server
/// applies (`normalizePhoneDigits` — 10 digits, starting 6-9), so a number
/// the form accepts is always one `create-user`/`create-quarry` will too.
/// Returns a `TextFormField`-style error string, or null if valid.
String? validateRequiredAdminPhone(String? value) {
  final raw = value?.trim() ?? '';
  if (raw.isEmpty) return 'Enter a phone number';
  if (normalizePhoneDigits(raw) == null) {
    return 'Enter a valid 10-digit phone number';
  }
  return null;
}

/// Validates an *optional* contact phone (a quarry's own landline/office
/// number, not a login identifier) — blank is fine, but anything typed must
/// still be a valid 10-digit number.
String? validateOptionalAdminPhone(String? value) {
  final raw = value?.trim() ?? '';
  if (raw.isEmpty) return null;
  if (normalizePhoneDigits(raw) == null) {
    return 'Enter a valid 10-digit phone number, or leave it blank';
  }
  return null;
}

// ── Password validators ───────────────────────────────────────────────────────

/// Password rules for a NEW password (admin-set temp password, or the user
/// changing their own). Extracted here so the rule is in exactly one place
/// across all four entry points: create-quarry, add-user, reset-user-password,
/// and change-password.
///
/// Rule: minimum 8 characters, no spaces, at least one letter, one digit,
/// and one symbol (any character that is not a letter, digit, or space).
///
/// NOTE: a matching server-side check in
/// `supabase/functions/_shared/validate.ts` would close the gap for direct
/// API calls. Left as a TODO for a separate batch (Edge Function change only,
/// no migration required).
const int kMinPasswordLength = 8;

/// Returns the first broken rule as a user-facing string, or null if the
/// password satisfies all rules. Used for single-field validation in
/// `TextFormField.validator` and in the live checklist.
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

/// Minimal live checklist shown beneath a new-password field. Rebuilds on
/// every keystroke via [ValueListenableBuilder] on the field's
/// [TextEditingController]. Shows each rule with a ✓ (green) or ✗ (muted)
/// as the user types so they know exactly what is still missing.
///
/// Usage:
/// ```dart
/// PasswordChecklist(controller: _passwordController)
/// ```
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
