import '../../expenses/model/expense.dart';
import 'admin_quarry.dart';

/// Status filter pills on the admin Quarries tab.
enum AdminQuarryFilter { all, active, deactivated }

/// Pure search, filter and label logic for the admin quarry screens.
abstract final class AdminQuarryFilters {
  /// The only currency the app keeps money in.
  static const currency = 'INR (₹)';

  static String filterLabel(AdminQuarryFilter filter) => switch (filter) {
    AdminQuarryFilter.all => 'All',
    AdminQuarryFilter.active => 'Active',
    AdminQuarryFilter.deactivated => 'Deactivated',
  };

  static int count(List<AdminQuarry> quarries, AdminQuarryFilter filter) =>
      quarries.where((q) => _matches(q, filter)).length;

  static bool _matches(AdminQuarry q, AdminQuarryFilter filter) =>
      switch (filter) {
        AdminQuarryFilter.all => true,
        AdminQuarryFilter.active => q.isActive,
        AdminQuarryFilter.deactivated => !q.isActive,
      };

  /// Quarries matching [filter] and [query] (name or location), in order.
  static List<AdminQuarry> apply(
    List<AdminQuarry> quarries, {
    required AdminQuarryFilter filter,
    required String query,
  }) {
    final q = query.trim().toLowerCase();
    return quarries.where((quarry) {
      if (!_matches(quarry, filter)) return false;
      if (q.isEmpty) return true;
      return quarry.name.toLowerCase().contains(q) ||
          quarry.address.toLowerCase().contains(q) ||
          quarry.ownerName.toLowerCase().contains(q);
    }).toList();
  }

  /// "Fuel, blasting, wages" from the month's biggest expense categories.
  static String expenseCaption(List<String> categories) {
    if (categories.isEmpty) return 'No expenses yet';
    final labels = [
      for (final c in categories)
        // The expense screens call salary payouts "Wages".
        c == ExpenseCategory.salary.name
            ? 'Wages'
            : ExpenseCategory.fromName(c).label,
    ];
    // Lower-case after the first, except acronyms such as "JCB".
    String soft(String l) => l == l.toUpperCase() ? l : l.toLowerCase();
    return [labels.first, for (final l in labels.skip(1)) soft(l)].join(', ');
  }

  /// "Owner: Faisal A. · +91 483 276 4100 · INR (₹)", skipping blanks.
  static String ownerLine(AdminQuarry quarry, String displayPhone) => [
    if (quarry.ownerName.trim().isNotEmpty) 'Owner: ${quarry.ownerName.trim()}',
    if (displayPhone.isNotEmpty) displayPhone,
    currency,
  ].join(' · ');
}
