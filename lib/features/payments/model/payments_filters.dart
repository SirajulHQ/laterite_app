import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/enums/enums.dart';

/// Active filters on the Payments page.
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
      searchQuery.trim().isEmpty;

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

/// Labels for the Payments screen, as pure functions of the data.
abstract final class PaymentsLabels {
  static final DateFormat _monthYear = DateFormat('MMM yyyy');
  static final DateFormat _dayMonthYear = DateFormat('dd MMM yyyy');
  static final DateFormat _dayMonth = DateFormat('dd MMM');
  static final DateFormat _day = DateFormat('dd');

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// The period the "Total Received" figure covers, for [range] on [now]'s day:
  ///
  /// * no range: "All time";
  /// * a whole calendar month, or the current month so far: "Dec 2026";
  /// * one day: "16 Dec 2026";
  /// * otherwise "15–16 Dec 2026" or "28 Nov – 02 Dec 2026".
  static String period(DateTimeRange? range, DateTime now) {
    if (range == null) return 'All time';
    final start = range.start;
    final end = range.end;
    final sameMonth = start.year == end.year && start.month == end.month;
    final lastOfMonth = DateTime(end.year, end.month + 1, 0).day;
    final monthSoFar =
        sameMonth &&
        _sameDay(end, now) &&
        end.year == now.year &&
        end.month == now.month;
    if (sameMonth && start.day == 1 && (end.day == lastOfMonth || monthSoFar)) {
      return _monthYear.format(start);
    }
    if (_sameDay(start, end)) return _dayMonthYear.format(start);
    if (sameMonth) {
      return '${_day.format(start)}–${_dayMonthYear.format(end)}';
    }
    if (start.year == end.year) {
      return '${_dayMonth.format(start)} – ${_dayMonthYear.format(end)}';
    }
    return '${_dayMonthYear.format(start)} – ${_dayMonthYear.format(end)}';
  }

  /// "1 entry", "28 entries".
  static String entries(int count) =>
      '$count ${count == 1 ? 'entry' : 'entries'}';
}
