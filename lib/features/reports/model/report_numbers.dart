/// Robust parsing of the values the report RPCs return.
///
/// PostgREST may hand a `numeric`/`bigint` back as a JSON int, a JSON double or
/// a numeric string (and `null` for an absent aggregate). These helpers accept
/// all of those shapes and refuse anything genuinely unparseable, so a bad
/// payload fails loudly instead of silently reading as zero.
library;

/// A numeric column as a [double]. `null` is `0`; a string is parsed.
double reportNum(dynamic v) {
  if (v == null) return 0;
  if (v is num) return v.toDouble();
  if (v is String) {
    final parsed = double.tryParse(v.trim());
    if (parsed != null) return parsed;
  }
  throw StateError('Expected a number in the report, got ${v.runtimeType}: $v');
}

/// A `bigint` count column as an [int]. `null` is `0`; a string is parsed.
int reportInt(dynamic v) {
  if (v == null) return 0;
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) {
    final asInt = int.tryParse(v.trim());
    if (asInt != null) return asInt;
    final asDouble = double.tryParse(v.trim());
    if (asDouble != null) return asDouble.toInt();
  }
  throw StateError(
    'Expected an integer in the report, got ${v.runtimeType}: $v',
  );
}

/// A boolean flag. Only a real `true` (JSON bool or the string `'true'`) counts.
bool reportBool(dynamic v) {
  if (v is bool) return v;
  if (v is String) return v.trim().toLowerCase() == 'true';
  return false;
}

/// A `date` column (`'yyyy-MM-dd'`, or any ISO instant) as a UTC-midnight
/// date-only value, or `null` when absent (the total row's `day` is null).
DateTime? reportDate(dynamic v) {
  if (v == null) return null;
  if (v is DateTime) return DateTime.utc(v.year, v.month, v.day);
  if (v is String) {
    final s = v.trim();
    if (s.isEmpty) return null;
    final parsed = DateTime.tryParse(s);
    if (parsed != null) {
      return DateTime.utc(parsed.year, parsed.month, parsed.day);
    }
  }
  throw StateError('Expected a date in the report, got ${v.runtimeType}: $v');
}
