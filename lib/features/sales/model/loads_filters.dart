import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/enums/enums.dart';
import '../../../core/utils/quarry_time.dart';

/// Active filters on the Sales History page.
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
  int get hashCode =>
      Object.hash(dateRange, customerId, productId, paymentStatus, searchQuery);
}

/// The quick date ranges offered on the Sales History filter sheet.
enum LoadsDatePreset { today, thisWeek, thisMonth }

/// Pure date logic for the Sales History filter sheet: quick ranges, calendar
/// selection, calendar rows and labels.
///
/// Every range is whole quarry (IST) days, start and end inclusive. No range runs
/// past today: future days can hold no loads, so the calendar never offers
/// them.
abstract final class LoadsDateRanges {
  /// The earliest day the calendar can reach.
  static final DateTime firstDay = DateTime(2020);

  static final DateFormat _day = DateFormat('dd');
  static final DateFormat _dayMonth = DateFormat('dd MMM');

  /// Midnight at the start of [value]'s local day.
  static DateTime dayOf(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  static bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// The quarry's (IST) calendar day at the instant [now], so "today" is
  /// right even when the phone is set to another timezone.
  static DateTime todayOf(DateTime now) => QuarryTime.today(now);

  /// The last seven quarry days, ending today. This preserves the Sales
  /// History acceptance behavior while the label stays "This Week".
  static DateTimeRange rangeFor(LoadsDatePreset preset, DateTime now) {
    final today = todayOf(now);
    final start = switch (preset) {
      LoadsDatePreset.today => today,
      LoadsDatePreset.thisWeek => today.subtract(const Duration(days: 6)),
      LoadsDatePreset.thisMonth => DateTime(today.year, today.month),
    };
    return DateTimeRange(start: start, end: today);
  }

  /// The preset whose range equals [range], or null for a custom range (or
  /// no range). When two presets cover the same days (Today on a Sunday or on
  /// the 1st), the first in [LoadsDatePreset.values] wins.
  static LoadsDatePreset? presetOf(DateTimeRange? range, DateTime now) {
    if (range == null) return null;
    for (final preset in LoadsDatePreset.values) {
      final candidate = rangeFor(preset, now);
      if (sameDay(candidate.start, range.start) &&
          sameDay(candidate.end, range.end)) {
        return preset;
      }
    }
    return null;
  }

  /// The range after the user taps [day] on the calendar.
  ///
  /// With no range yet, [day] becomes a one-day range. When [editingEnd] is
  /// true, [day] moves the end; a day before the start swaps them. Otherwise
  /// [day] moves the start, keeping the end; a day after the end starts a
  /// fresh one-day range.
  static DateTimeRange pick(
    DateTimeRange? range,
    DateTime day, {
    required bool editingEnd,
  }) {
    final tapped = dayOf(day);
    if (range == null) return DateTimeRange(start: tapped, end: tapped);
    final start = dayOf(range.start);
    final end = dayOf(range.end);
    if (editingEnd) {
      return tapped.isBefore(start)
          ? DateTimeRange(start: tapped, end: start)
          : DateTimeRange(start: start, end: tapped);
    }
    return tapped.isAfter(end)
        ? DateTimeRange(start: tapped, end: tapped)
        : DateTimeRange(start: tapped, end: end);
  }

  /// Whether [day] can be picked on [now]'s day: not in the future, and not
  /// before [firstDay].
  static bool isSelectable(DateTime day, DateTime now) =>
      !dayOf(day).isAfter(todayOf(now)) && !dayOf(day).isBefore(firstDay);

  /// The calendar rows for [month], Sunday first. Each row has seven cells;
  /// `null` pads the days outside the month.
  ///
  /// In [now]'s own month the rows after the current week are left out: they
  /// hold only future days, which cannot be picked.
  static List<List<DateTime?>> weeksOf(DateTime month, DateTime now) {
    final first = DateTime(month.year, month.month);
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final lead = first.weekday % 7;
    final cells = <DateTime?>[
      for (var i = 0; i < lead; i++) null,
      for (var d = 1; d <= daysInMonth; d++)
        DateTime(month.year, month.month, d),
    ];
    while (cells.length % 7 != 0) {
      cells.add(null);
    }
    final weeks = <List<DateTime?>>[
      for (var i = 0; i < cells.length; i += 7) cells.sublist(i, i + 7),
    ];

    final today = todayOf(now);
    if (month.year != today.year || month.month != today.month) return weeks;
    final todayRow = (lead + today.day - 1) ~/ 7;
    return weeks.sublist(0, todayRow + 1);
  }

  /// A short label for [range]: "16 Dec", "15–16 Dec" or "28 Nov–02 Dec".
  static String compactLabel(DateTimeRange range) {
    final start = range.start;
    final end = range.end;
    if (sameDay(start, end)) return _dayMonth.format(start);
    if (start.year == end.year && start.month == end.month) {
      return '${_day.format(start)}–${_dayMonth.format(end)}';
    }
    return '${_dayMonth.format(start)}–${_dayMonth.format(end)}';
  }
}
