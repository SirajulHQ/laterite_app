import 'package:flutter/material.dart';

import '../../../core/enums/enums.dart';

/// Immutable snapshot of the active filters on the Sales History page.
///
/// A new instance is created each time the user changes a filter; the
/// [SalesHistoryPage] state machine calls [PagedListController.reload] on
/// every change.
@immutable
class LoadsFilters {
  const LoadsFilters({
    this.dateRange,
    this.customerId,
    this.productId,
    this.paymentStatus,
    this.searchQuery = '',
  });

  final DateTimeRange? dateRange;
  final String? customerId;
  final String? productId;
  final PaymentStatus? paymentStatus;
  final String searchQuery;

  bool get isEmpty =>
      dateRange == null &&
      customerId == null &&
      productId == null &&
      paymentStatus == null &&
      searchQuery.isEmpty;

  LoadsFilters copyWith({
    DateTimeRange? dateRange,
    bool clearDateRange = false,
    String? customerId,
    bool clearCustomer = false,
    String? productId,
    bool clearProduct = false,
    PaymentStatus? paymentStatus,
    bool clearStatus = false,
    String? searchQuery,
  }) {
    return LoadsFilters(
      dateRange: clearDateRange ? null : (dateRange ?? this.dateRange),
      customerId: clearCustomer ? null : (customerId ?? this.customerId),
      productId: clearProduct ? null : (productId ?? this.productId),
      paymentStatus: clearStatus ? null : (paymentStatus ?? this.paymentStatus),
      searchQuery: searchQuery ?? this.searchQuery,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LoadsFilters &&
      other.dateRange == dateRange &&
      other.customerId == customerId &&
      other.productId == productId &&
      other.paymentStatus == paymentStatus &&
      other.searchQuery == searchQuery;

  @override
  int get hashCode => Object.hash(
    dateRange,
    customerId,
    productId,
    paymentStatus,
    searchQuery,
  );
}
