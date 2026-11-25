import 'package:flutter/material.dart';

import 'expense.dart';

/// Active filters on the Expenses page.
@immutable
class ExpensesFilters {
  const ExpensesFilters({this.dateRange, this.category, this.searchQuery = ''});

  final DateTimeRange? dateRange;
  final ExpenseCategory? category;
  final String searchQuery;

  bool get isEmpty =>
      dateRange == null && category == null && searchQuery.isEmpty;

  ExpensesFilters copyWith({
    DateTimeRange? dateRange,
    bool clearDateRange = false,
    ExpenseCategory? category,
    bool clearCategory = false,
    String? searchQuery,
  }) {
    return ExpensesFilters(
      dateRange: clearDateRange ? null : (dateRange ?? this.dateRange),
      category: clearCategory ? null : (category ?? this.category),
      searchQuery: searchQuery ?? this.searchQuery,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ExpensesFilters &&
      other.dateRange == dateRange &&
      other.category == category &&
      other.searchQuery == searchQuery;

  @override
  int get hashCode => Object.hash(dateRange, category, searchQuery);
}
