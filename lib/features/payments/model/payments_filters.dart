import 'package:flutter/material.dart';

import '../../../core/enums/enums.dart';

/// Immutable snapshot of the active filters on the Payments page.
///
/// A new instance is created each time the user changes a filter; the
/// [PaymentsPage] state machine calls [PagedListController.reload] and
/// re-reads the server summary on every change, so the list and the
/// "Total collected" card are always describing the same filter set.
@immutable
class PaymentsFilters {
  const PaymentsFilters({
    this.dateRange,
    this.customerId,
    this.method,
    this.searchQuery = '',
  });

  final DateTimeRange? dateRange;
  final String? customerId;
  final PaymentMethod? method;
  final String searchQuery;

  bool get isEmpty =>
      dateRange == null &&
      customerId == null &&
      method == null &&
      searchQuery.isEmpty;

  PaymentsFilters copyWith({
    DateTimeRange? dateRange,
    bool clearDateRange = false,
    String? customerId,
    bool clearCustomer = false,
    PaymentMethod? method,
    bool clearMethod = false,
    String? searchQuery,
  }) {
    return PaymentsFilters(
      dateRange: clearDateRange ? null : (dateRange ?? this.dateRange),
      customerId: clearCustomer ? null : (customerId ?? this.customerId),
      method: clearMethod ? null : (method ?? this.method),
      searchQuery: searchQuery ?? this.searchQuery,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PaymentsFilters &&
      other.dateRange == dateRange &&
      other.customerId == customerId &&
      other.method == method &&
      other.searchQuery == searchQuery;

  @override
  int get hashCode => Object.hash(dateRange, customerId, method, searchQuery);
}
