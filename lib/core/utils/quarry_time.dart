/// Calendar and instant conversions for Laterite's fixed quarry timezone:
/// Asia/Kolkata (IST, UTC+05:30, with no daylight-saving changes).
///
/// Business dates (loads, payments, expenses, reports) must not change when a
/// phone uses another timezone. Instants stay UTC for storage; this helper is
/// used only to derive quarry-calendar fields and UTC day boundaries.
abstract final class QuarryTime {
  static const offset = Duration(hours: 5, minutes: 30);

  /// [instant] shifted so its UTC year/month/day/hour fields are the IST wall
  /// clock components. This is for formatting/components, not persistence.
  static DateTime calendar(DateTime instant) => instant.toUtc().add(offset);

  /// Midnight date components for the IST day containing [instant].
  static DateTime dayOfInstant(DateTime instant) {
    final local = calendar(instant);
    return DateTime(local.year, local.month, local.day);
  }

  /// Midnight date components of [day], ignoring any time/zone it carries.
  static DateTime dateOnly(DateTime day) =>
      DateTime(day.year, day.month, day.day);

  static bool sameDay(DateTime a, DateTime b) {
    final aa = calendar(a);
    final bb = calendar(b);
    return aa.year == bb.year && aa.month == bb.month && aa.day == bb.day;
  }

  /// UTC instant at midnight IST at the start of [day].
  static DateTime dayStartUtc(DateTime day) =>
      DateTime.utc(day.year, day.month, day.day).subtract(offset);

  /// UTC instant at midnight IST immediately after [day].
  static DateTime dayEndExclusiveUtc(DateTime day) =>
      dayStartUtc(DateTime(day.year, day.month, day.day + 1));

  /// [instant] moved to the IST calendar [day], keeping its IST wall-clock
  /// time. Used when a date picker changes only the day of an entry.
  static DateTime onDay(DateTime instant, DateTime day) {
    final wall = calendar(instant);
    return dayStartUtc(day).add(
      Duration(hours: wall.hour, minutes: wall.minute, seconds: wall.second),
    );
  }

  /// Noon IST on a date selected in a date picker. Noon is deliberately far
  /// from either boundary, so storing an historical date cannot spill into a
  /// neighbouring quarry day.
  static DateTime noonUtc(DateTime day) =>
      DateTime.utc(day.year, day.month, day.day, 12).subtract(offset);

  /// Today's quarry-calendar date for [now] (or the real current instant).
  static DateTime today([DateTime? now]) =>
      dayOfInstant((now ?? DateTime.now()).toUtc());
}
