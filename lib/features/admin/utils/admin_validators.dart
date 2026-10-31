import '../../auth/utils/phone_normalizer.dart';

/// Minimum length for a temp password an admin sets for someone else —
/// matches `requirePassword` server-side (`supabase/functions/_shared/
/// validate.ts`), so a form never lets through something the server would
/// reject anyway.
const int kMinTempPasswordLength = 8;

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

/// Validates a temp password an admin is setting for someone else (new
/// quarry's first superuser, a new user, or a password reset).
String? validateTempPassword(String? value) {
  final raw = value ?? '';
  if (raw.isEmpty) return 'Enter a temporary password';
  if (raw.length < kMinTempPasswordLength) {
    return 'At least $kMinTempPasswordLength characters';
  }
  return null;
}
