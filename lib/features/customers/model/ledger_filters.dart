import 'package:flutter/material.dart';

import 'ledger_entry.dart';

/// Active filters on a customer's ledger.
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
