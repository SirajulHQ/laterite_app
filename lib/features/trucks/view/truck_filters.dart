import '../../../core/utils/list_filter.dart';
import '../model/truck.dart';
import '../model/truck_stats.dart';

/// The load chips on the Trucks screen.
enum TruckFilter { all, withLoads, noLoads }

/// What the Trucks list shows: search, load filter and order, as pure functions
/// of the data so they can be tested without a screen.
abstract final class TruckFilters {
  /// [stats] is the server's per-truck load count (`v_truck_stats`), or null
  /// while it has not loaded (or could not be read).
  ///
  /// * Search: [query] (trimmed, case-insensitive) against the truck number,
  ///   the driver's name and phone, and the owner.
  ///   * A query that looks like a plate (letters, digits, spaces, dashes) is
  ///     also matched against the number through [normalizeAlnum], so
  ///     "KL01AB1234" and "kl 01 ab" find "KL-01-AB-1234".
  ///   * A query that looks like a phone (digits, spaces, dashes, a plus) is
  ///     also matched against the driver's phone through [normalizeDigits].
  ///   * A query with no letter or digit in it ("-", "+", "/") matches nothing.
  ///     Every plate has dashes, so the plain match would otherwise return the
  ///     whole list.
  ///   * Each normalised match is skipped if it comes out empty.
  /// * [TruckFilter.withLoads]: at least one load. [TruckFilter.noLoads]: no
  ///   row in [stats], or a count of 0. With [stats] null a load filter cannot
  ///   be applied and is ignored, as if "all" were chosen.
  /// * Order: by number, case-insensitive. Ties fall back to the exact number
  ///   and then the id, so the order never depends on the input order.
  static List<Truck> apply({
    required List<Truck> trucks,
    required List<TruckStats>? stats,
    required String query,
    required TruckFilter filter,
  }) {
    final matched = trucks.where((t) => _matchesSearch(t, query));

    List<Truck> result;
    if (stats == null || filter == TruckFilter.all) {
      result = matched.toList();
    } else {
      final counts = {for (final s in stats) s.truckId: s.loadCount};
      result = matched.where((t) {
        final has = (counts[t.id] ?? 0) > 0;
        return filter == TruckFilter.withLoads ? has : !has;
      }).toList();
    }
    result.sort(_byNumber);
    return result;
  }

  /// What to tell the user when [query] and [filter] hide every truck.
  static String noMatchesMessage(String query, TruckFilter filter) {
    final q = query.trim();
    if (q.isEmpty) {
      return switch (filter) {
        TruckFilter.withLoads => 'No trucks have any loads yet',
        TruckFilter.noLoads => 'Every truck has loads',
        TruckFilter.all => 'No trucks match',
      };
    }
    return switch (filter) {
      TruckFilter.all => "No trucks match '$q'",
      TruckFilter.withLoads => "No trucks with loads match '$q'",
      TruckFilter.noLoads => "No trucks without loads match '$q'",
    };
  }

  static final RegExp _plateLike = RegExp(r'^[A-Za-z0-9\s\-]+$');
  static final RegExp _phoneLike = RegExp(r'^[\d\s\-+]+$');

  static bool _matchesSearch(Truck t, String query) {
    final q = query.trim();
    if (q.isEmpty) return true;

    // Nothing but punctuation: there is nothing to look for.
    if (normalizeAlnum(q).isEmpty) return false;

    if (matchesQuery(q, [t.number, t.driverName, t.driverPhone, t.ownerName])) {
      return true;
    }

    if (_plateLike.hasMatch(q)) {
      final plate = normalizeAlnum(q);
      if (plate.isNotEmpty && normalizeAlnum(t.number).contains(plate)) {
        return true;
      }
    }

    if (_phoneLike.hasMatch(q)) {
      final digits = normalizeDigits(q);
      if (digits.isNotEmpty &&
          normalizeDigits(t.driverPhone).contains(digits)) {
        return true;
      }
    }
    return false;
  }

  static int _byNumber(Truck a, Truck b) {
    final byLower = a.number.toLowerCase().compareTo(b.number.toLowerCase());
    if (byLower != 0) return byLower;
    final byExact = a.number.compareTo(b.number);
    return byExact != 0 ? byExact : a.id.compareTo(b.id);
  }
}
