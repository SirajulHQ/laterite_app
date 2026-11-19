import 'package:flutter/material.dart';

import 'ledger_entry.dart';

/// Immutable snapshot of the active filters on a customer's ledger.
///
/// A new instance is created each time the user changes a filter; the
/// customer screen reloads the ledger from the top on every change. The header
/// balance is deliberately *not* filtered: it is the whole customer's balance.
@immutable
class LedgerFilters {
  const LedgerFilters({this.dateRange, this.type});

  final DateTimeRange? dateRange;

  /// Null means both loads and payments.
  final LedgerEntryType? type;

  bool get isEmpty => dateRange == null && type == null;

  LedgerFilters copyWith({
    DateTimeRange? dateRange,
    bool clearDateRange = false,
    LedgerEntryType? type,
    bool clearType = false,
  }) {
    return LedgerFilters(
      dateRange: clearDateRange ? null : (dateRange ?? this.dateRange),
      type: clearType ? null : (type ?? this.type),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LedgerFilters &&
      other.dateRange == dateRange &&
      other.type == type;

  @override
  int get hashCode => Object.hash(dateRange, type);
}
