// Pure helpers for filtering the small in-memory lists (customers, trucks,
// products, labour). Nothing here touches the widget tree or the repository.

/// Whether [query] matches any of [fields].
///
/// The query is trimmed and compared case-insensitively as a substring. An
/// empty (or all-whitespace) query matches everything, so a list with no search
/// text applied is not filtered at all. Null fields are skipped.
bool matchesQuery(String query, Iterable<String?> fields) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  for (final field in fields) {
    if (field != null && field.toLowerCase().contains(q)) return true;
  }
  return false;
}

/// Reduces a phone number to its digits, so "+91 98470-12345", "98470 12345"
/// and "9847012345" all become "9847012345".
///
/// Spaces and dashes are ignored, and so is a leading "+91" (the country code
/// is only dropped when it is written with the plus sign, which is how the
/// numbers are typed in). Any other non-digit character is dropped too.
///
/// A query made only of separators ("-", " ", "+91") normalises to the empty
/// string. An empty result means "nothing to compare", so callers should treat
/// it as no digit filter, not as a match for every number.
String normalizeDigits(String input) {
  var s = input.replaceAll(RegExp(r'[\s\-]'), '');
  if (s.startsWith('+91')) s = s.substring(3);
  return s.replaceAll(RegExp(r'\D'), '');
}

/// Reduces a vehicle plate (or any code) to its letters and digits, lower
/// case, so "KL-07 AB 1234", "kl07ab1234" and "KL07-AB-1234" are all equal.
///
/// Every character that is not a letter or a digit (dashes, spaces, dots,
/// slashes) is dropped. As with [normalizeDigits], an empty result means
/// "nothing to compare".
String normalizeAlnum(String input) => input.toLowerCase().replaceAll(
  // Letters, the combining marks that belong to letters in Indic scripts, and
  // digits stay; everything else goes.
  RegExp(r'[^\p{L}\p{M}\p{N}]', unicode: true),
  '',
);
