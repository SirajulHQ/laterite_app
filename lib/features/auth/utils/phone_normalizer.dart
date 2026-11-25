/// Normalises an Indian mobile number to 10 digits, or returns null if invalid.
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
