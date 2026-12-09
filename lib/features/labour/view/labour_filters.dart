import '../../../core/utils/list_filter.dart';
import '../model/labour.dart';

/// The chips on the Labour screen.
enum LabourFilter { all, hasOvertime, notPaidThisMonth }

/// What the Labour list shows: search, chip filter and order, as pure
/// functions of the data and a clock, so they can be tested without a screen.
abstract final class LabourFilters {
  /// * Search: [query] (trimmed, case-insensitive) against the name and the
  ///   phone. A query that looks like a phone (digits, spaces, dashes, a plus)
  ///   is also matched against the phone through [normalizeDigits], so
  ///   "+91 98470 12345" finds "9847012345". An empty normalised query is
  ///   skipped, never treated as a match.
  /// * [LabourFilter.hasOvertime]: `otHours > 0`.
  /// * [LabourFilter.notPaidThisMonth]: `salary > 0` and no salary payment
  ///   dated in the calendar month of [now], in device-local time. A worker
  ///   with no salary is never listed.
  /// * Order: by name, case-insensitive. Ties fall back to the exact name and
  ///   then the id, so the order never depends on the input order.
  ///
  /// [now] is passed in so tests (and the page) control the clock. Returns a
  /// new list; [workers] is not changed.
  static List<Labour> apply({
    required List<Labour> workers,
    required String query,
    required LabourFilter filter,
    required DateTime now,
  }) {
    final result = workers.where((w) {
      if (!_matchesSearch(w, query)) return false;
      return switch (filter) {
        LabourFilter.all => true,
        LabourFilter.hasOvertime => w.otHours > 0,
        LabourFilter.notPaidThisMonth => isNotPaidThisMonth(w, now),
      };
    }).toList();
    result.sort(_byName);
    return result;
  }

  /// Whether [worker] has a salary to pay and no payment in [now]'s calendar
  /// month (device-local time).
  static bool isNotPaidThisMonth(Labour worker, DateTime now) {
    if (!(worker.salary > 0)) return false;
    final local = now.toLocal();
    for (final p in worker.payments) {
      final paid = p.paidAt.toLocal();
      if (paid.year == local.year && paid.month == local.month) return false;
    }
    return true;
  }

  /// What to tell the user when [query] and [filter] hide every worker.
  static String noMatchesMessage(String query, LabourFilter filter) {
    final q = query.trim();
    if (q.isEmpty) {
      return switch (filter) {
        LabourFilter.hasOvertime => 'No workers have overtime',
        LabourFilter.notPaidThisMonth => 'No unpaid salaries this month',
        LabourFilter.all => 'No workers match',
      };
    }
    return switch (filter) {
      LabourFilter.all => "No workers match '$q'",
      LabourFilter.hasOvertime => "No workers with overtime match '$q'",
      LabourFilter.notPaidThisMonth =>
        "No workers not paid this month match '$q'",
    };
  }

  static final RegExp _phoneLike = RegExp(r'^[\d\s\-+]+$');

  static bool _matchesSearch(Labour w, String query) {
    final q = query.trim();
    if (q.isEmpty) return true;
    if (matchesQuery(q, [w.name, w.phone])) return true;
    if (_phoneLike.hasMatch(q)) {
      final digits = normalizeDigits(q);
      if (digits.isNotEmpty && normalizeDigits(w.phone).contains(digits)) {
        return true;
      }
    }
    return false;
  }

  static int _byName(Labour a, Labour b) {
    final byLower = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (byLower != 0) return byLower;
    final byExact = a.name.compareTo(b.name);
    return byExact != 0 ? byExact : a.id.compareTo(b.id);
  }
}
