/// The date range a report covers, as inclusive IST calendar dates.
///
/// A range is a pair of date-only values (`from`..`to`, both inclusive) with no
/// time-of-day and no time zone: a day here means an IST calendar day, the same
/// bucket the server (`private.app_timezone()`) uses. The dates are held as
/// UTC-midnight [DateTime]s purely so that [Duration] arithmetic cannot be
/// skewed by a device time zone that observes DST — only the year/month/day are
/// ever read.
///
/// "Today" is always computed from an injected instant in **IST** (a fixed
/// UTC+05:30 offset, no DST), never from the device's local zone: a phone set to
/// Dubai must still report the Indian quarry's day.
library;

/// Which preset built a range, or [ReportPreset.custom] for a hand-picked one.
enum ReportPreset { today, yesterday, last7Days, thisMonth, custom }

/// The fixed IST offset (UTC+05:30, no DST) the whole app agrees on.
const Duration kIstOffset = Duration(hours: 5, minutes: 30);

class ReportRange {
  const ReportRange._(this.from, this.to, this.preset);

  /// Inclusive start of the range (an IST calendar date, held at UTC midnight).
  final DateTime from;

  /// Inclusive end of the range (an IST calendar date, held at UTC midnight).
  final DateTime to;

  /// Which preset built this range, or [ReportPreset.custom].
  final ReportPreset preset;

  // ── The three messages, identical to private.check_report_range (0033) ────
  static const String missingDatesMessage =
      'Choose a start date and an end date';
  static const String reversedMessage = 'The end date is before the start date';
  static const String tooLongMessage = 'A report can cover at most 31 days';

  /// The IST calendar date of [now], as a UTC-midnight date-only value.
  ///
  /// [now] is any instant; it is shifted to UTC and then by [kIstOffset] so the
  /// device's own zone never decides which day is meant.
  static DateTime istToday(DateTime now) {
    final ist = now.toUtc().add(kIstOffset);
    return DateTime.utc(ist.year, ist.month, ist.day);
  }

  /// Strips any time-of-day/zone, keeping the calendar date at UTC midnight.
  static DateTime _dateOnly(DateTime d) => DateTime.utc(d.year, d.month, d.day);

  /// Builds a range from a [preset], computing "today" in IST from [now].
  ///
  /// Throws [ArgumentError] for [ReportPreset.custom]; use [ReportRange.custom].
  factory ReportRange.preset(ReportPreset preset, {required DateTime now}) {
    final today = istToday(now);
    switch (preset) {
      case ReportPreset.today:
        return ReportRange._(today, today, preset);
      case ReportPreset.yesterday:
        final y = DateTime.utc(today.year, today.month, today.day - 1);
        return ReportRange._(y, y, preset);
      case ReportPreset.last7Days:
        final start = DateTime.utc(today.year, today.month, today.day - 6);
        return ReportRange._(start, today, preset);
      case ReportPreset.thisMonth:
        final first = DateTime.utc(today.year, today.month, 1);
        return ReportRange._(first, today, preset);
      case ReportPreset.custom:
        throw ArgumentError.value(
          preset,
          'preset',
          'Use ReportRange.custom(from, to) for a hand-picked range.',
        );
    }
  }

  /// A hand-picked range. The dates are reduced to date-only; validity is not
  /// enforced here (so the UI can hold an invalid draft) — call [validate].
  factory ReportRange.custom(DateTime from, DateTime to) =>
      ReportRange._(_dateOnly(from), _dateOnly(to), ReportPreset.custom);

  /// Number of inclusive days the range spans (always ≥ 1 for a valid range).
  int get dayCount => to.difference(from).inDays + 1;

  /// `null` when the range is acceptable, otherwise the exact message the
  /// server would raise (same rules, same order: missing, reversed, too long).
  /// The client refuses before calling the server; the server stays the judge.
  String? validate() => validateDates(from, to);

  /// Validates a (possibly incomplete) date pair, as the UI holds it before a
  /// [ReportRange] exists. Mirrors `private.check_report_range` exactly.
  static String? validateDates(DateTime? from, DateTime? to) {
    if (from == null || to == null) return missingDatesMessage;
    final f = _dateOnly(from);
    final t = _dateOnly(to);
    if (t.isBefore(f)) return reversedMessage;
    // 31 days inclusive: t may be at most 30 days after f.
    if (t.difference(f).inDays > 30) return tooLongMessage;
    return null;
  }

  /// `{p_from: 'yyyy-MM-dd', p_to: 'yyyy-MM-dd'}` for the range RPCs.
  Map<String, String> toRpcArgs() => {'p_from': _fmt(from), 'p_to': _fmt(to)};

  /// A stable key for de-duplicating in-flight reads of the same range.
  String get cacheKey => '${_fmt(from)}..${_fmt(to)}';

  static String _fmt(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  @override
  bool operator ==(Object other) =>
      other is ReportRange &&
      other.from == from &&
      other.to == to &&
      other.preset == preset;

  @override
  int get hashCode => Object.hash(from, to, preset);

  @override
  String toString() =>
      'ReportRange(${_fmt(from)}..${_fmt(to)}, ${preset.name})';
}
