import 'labour.dart';

/// Pure local search and deterministic ordering for the Labour master list.
abstract final class LabourFilters {
  /// Matches worker name and role only, case-insensitively. The result is a
  /// new alphabetically ordered list and never mutates [workers].
  static List<Labour> search({
    required Iterable<Labour> workers,
    required String query,
  }) {
    final normalized = query.trim().toLowerCase();
    final result = workers.where((worker) {
      if (normalized.isEmpty) return true;
      return worker.name.toLowerCase().contains(normalized) ||
          worker.role.toLowerCase().contains(normalized);
    }).toList();
    result.sort(_byName);
    return result;
  }

  static int _byName(Labour a, Labour b) {
    final byLower = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (byLower != 0) return byLower;
    final byExact = a.name.compareTo(b.name);
    if (byExact != 0) return byExact;
    return a.id.compareTo(b.id);
  }
}
