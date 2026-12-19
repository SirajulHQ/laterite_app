import '../../../core/utils/list_filter.dart';
import 'customer.dart';

/// The balance chips on the Customers screen.
enum CustomerFilter { all, owing, settled }

/// How the Customers list is ordered, chosen from the header sort control.
enum CustomerSort {
  /// Alphabetical by name (case-insensitive). The default.
  name,

  /// Largest outstanding balance first. Falls back to [name] while balances
  /// have not loaded, since the amount to sort by is not known yet.
  dueHighToLow,
}

/// A customer owes when their outstanding balance is more than this many
/// rupees. The same threshold the tile's "Due" label and the dashboard's
/// overdue-customers count use, so the three always agree.
const double kOwingThreshold = 0.5;

/// What the Customers list shows: search, balance filter and order, as pure
/// functions of the data so they can be tested without a screen.
abstract final class CustomerFilters {
  /// [balances] maps a customer id to the outstanding amount the server
  /// reported, or is null while it has not loaded (or could not be read).
  ///
  /// * Search: [query] (trimmed, case-insensitive) against name, phone and
  ///   company. A query that is only digits, spaces, dashes and a plus sign is
  ///   also matched against the phone's digits through [normalizeDigits], so
  ///   "+91 98470 12345" finds "9847012345". If the digits come out empty (a
  ///   query like "-") the digit match is not used at all. A query with letters
  ///   in it is never digit-matched, or "ram 2" would match every phone with a
  ///   2 in it.
  /// * [CustomerFilter.owing]: outstanding greater than [kOwingThreshold].
  ///   [CustomerFilter.settled]: at most [kOwingThreshold], so a customer in
  ///   advance (a negative balance) is settled. With [balances] null a balance
  ///   filter cannot be applied and is ignored, as if "all" were chosen.
  /// * Order: alphabetical, case-insensitive. With Owing, the largest amount
  ///   owed first, ties alphabetical. Remaining ties fall back to the exact
  ///   name and then the id, so the order never depends on the input order.
  static List<Customer> apply({
    required List<Customer> customers,
    required Map<String, double>? balances,
    required String query,
    required CustomerFilter filter,
    CustomerSort sort = CustomerSort.name,
  }) {
    final matched = customers.where((c) => _matchesSearch(c, query));

    final byBalance = (balances == null || filter == CustomerFilter.all)
        ? matched.toList()
        : matched.where((c) {
            final owing = isOwing(outstandingFor(c, balances));
            return filter == CustomerFilter.owing ? owing : !owing;
          }).toList();

    // Largest-first when the user asks for it, and (unchanged) for the Owing
    // chip, which reads most naturally as "who owes the most". Either needs the
    // balances; without them the order falls back to the name.
    final byAmount =
        balances != null &&
        (sort == CustomerSort.dueHighToLow || filter == CustomerFilter.owing);

    if (byAmount) {
      byBalance.sort((a, b) {
        final cmp = outstandingFor(
          b,
          balances,
        ).compareTo(outstandingFor(a, balances));
        return cmp != 0 ? cmp : _byName(a, b);
      });
    } else {
      byBalance.sort(_byName);
    }
    return byBalance;
  }

  /// Whether [outstanding] counts as owing.
  static bool isOwing(double outstanding) => outstanding > kOwingThreshold;

  /// A customer's outstanding amount: the server's figure, or, for a customer
  /// the last balance read does not know yet (just added), their opening
  /// balance, which is exactly what they owe until they have a load or payment.
  static double outstandingFor(Customer c, Map<String, double> balances) =>
      balances[c.id] ?? c.openingBalance;

  /// What to tell the user when [query] and [filter] hide every customer.
  static String noMatchesMessage(String query, CustomerFilter filter) {
    final q = query.trim();
    if (q.isEmpty) {
      return switch (filter) {
        CustomerFilter.owing => 'No customers owe anything',
        CustomerFilter.settled => 'No settled customers',
        CustomerFilter.all => 'No customers match',
      };
    }
    return switch (filter) {
      CustomerFilter.all => "No customers match '$q'",
      CustomerFilter.owing => "No customers owing match '$q'",
      CustomerFilter.settled => "No settled customers match '$q'",
    };
  }

  static final RegExp _phoneLike = RegExp(r'^[\d\s\-+]+$');

  static bool _matchesSearch(Customer c, String query) {
    if (matchesQuery(query, [c.name, c.phone, c.company])) return true;

    final trimmed = query.trim();
    if (!_phoneLike.hasMatch(trimmed)) return false;
    final digits = normalizeDigits(trimmed);
    if (digits.isEmpty) return false;
    return normalizeDigits(c.phone).contains(digits);
  }

  static int _byName(Customer a, Customer b) {
    final byLower = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (byLower != 0) return byLower;
    final byExact = a.name.compareTo(b.name);
    return byExact != 0 ? byExact : a.id.compareTo(b.id);
  }
}
