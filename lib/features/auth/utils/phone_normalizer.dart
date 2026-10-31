/// Reduces a phone number to the bare 10 digits Supabase Auth expects, using
/// the exact same rule `requirePhone()` in
/// `supabase/functions/_shared/validate.ts` applies when an admin creates a
/// user. The two must agree, or a phone normalized one way by the app and
/// another way by the Edge Function would silently refer to two different
/// synthetic emails.
///
/// Accepts `+91 98470 12345`, `098470 12345`, `9847012345`. Returns null if
/// the result isn't exactly 10 digits starting 6-9.
String? normalizePhoneDigits(String raw) {
  var digits = raw.replaceAll(RegExp(r'\D'), '');

  if (digits.length == 12 && digits.startsWith('91')) {
    digits = digits.substring(2);
  }
  if (digits.length == 11 && digits.startsWith('0')) {
    digits = digits.substring(1);
  }

  return RegExp(r'^[6-9][0-9]{9}$').hasMatch(digits) ? digits : null;
}

/// The login identifier Supabase Auth actually stores. The user only ever
/// sees the phone field; this synthetic address never receives mail.
String syntheticEmailForPhone(String tenDigitPhone) =>
    '$tenDigitPhone@laterite.app';
