/// Parsed result of `public.daily_report_range(p_from, p_to)` (migration 0033).
///
/// The RPC returns one zero-filled row per IST day followed by exactly one
/// `is_total = true` row whose figures are the exact sums of the day rows. The
/// total row is recognised **only** by its `is_total` flag, never by position
/// or by a null `day`. A response with no total row is an error, not a silent
/// zero — the caller would otherwise show a total it never received.
library;

import 'report_numbers.dart';

/// One day's figures (`is_total = false`). Column names mirror `v_daily_summary`.
class DailyReportDay {
  const DailyReportDay({
    required this.day,
    required this.totalLoads,
    required this.totalSales,
    required this.totalExpenses,
    required this.cashCollected,
    required this.upiCollected,
    required this.bankCollected,
    required this.chequeCollected,
    required this.totalCollected,
    required this.creditOutstanding,
    required this.netProfit,
  });

  /// The IST calendar date this row covers (date-only, UTC midnight).
  final DateTime day;
  final int totalLoads;
  final double totalSales;
  final double totalExpenses;
  final double cashCollected;
  final double upiCollected;
  final double bankCollected;
  final double chequeCollected;
  final double totalCollected;
  final double creditOutstanding;
  final double netProfit;

  factory DailyReportDay.fromRow(Map<String, dynamic> row) {
    final day = reportDate(row['day']);
    if (day == null) {
      throw StateError('A day row in the report is missing its date.');
    }
    return DailyReportDay(
      day: day,
      totalLoads: reportInt(row['total_loads']),
      totalSales: reportNum(row['total_sales']),
      totalExpenses: reportNum(row['total_expenses']),
      cashCollected: reportNum(row['cash_collected']),
      upiCollected: reportNum(row['upi_collected']),
      bankCollected: reportNum(row['bank_collected']),
      chequeCollected: reportNum(row['cheque_collected']),
      totalCollected: reportNum(row['total_collected']),
      creditOutstanding: reportNum(row['credit_outstanding']),
      netProfit: reportNum(row['net_profit']),
    );
  }
}

/// The `is_total = true` row: the exact sums across the range. It has no [day].
class DailyReportTotals {
  const DailyReportTotals({
    required this.totalLoads,
    required this.totalSales,
    required this.totalExpenses,
    required this.cashCollected,
    required this.upiCollected,
    required this.bankCollected,
    required this.chequeCollected,
    required this.totalCollected,
    required this.creditOutstanding,
    required this.netProfit,
  });

  final int totalLoads;
  final double totalSales;
  final double totalExpenses;
  final double cashCollected;
  final double upiCollected;
  final double bankCollected;
  final double chequeCollected;
  final double totalCollected;
  final double creditOutstanding;
  final double netProfit;

  factory DailyReportTotals.fromRow(Map<String, dynamic> row) =>
      DailyReportTotals(
        totalLoads: reportInt(row['total_loads']),
        totalSales: reportNum(row['total_sales']),
        totalExpenses: reportNum(row['total_expenses']),
        cashCollected: reportNum(row['cash_collected']),
        upiCollected: reportNum(row['upi_collected']),
        bankCollected: reportNum(row['bank_collected']),
        chequeCollected: reportNum(row['cheque_collected']),
        totalCollected: reportNum(row['total_collected']),
        creditOutstanding: reportNum(row['credit_outstanding']),
        netProfit: reportNum(row['net_profit']),
      );
}

/// The ordered day rows plus the single total row.
class DailyReport {
  const DailyReport({required this.days, required this.totals});

  final List<DailyReportDay> days;
  final DailyReportTotals totals;

  /// Parses the RPC rows. Day rows keep the server's order (IST day ascending);
  /// the total is taken from the single `is_total` row wherever it appears.
  /// Throws [StateError] if no total row is present.
  factory DailyReport.fromRows(List<Map<String, dynamic>> rows) {
    final days = <DailyReportDay>[];
    DailyReportTotals? totals;
    for (final row in rows) {
      if (reportBool(row['is_total'])) {
        totals = DailyReportTotals.fromRow(row);
      } else {
        days.add(DailyReportDay.fromRow(row));
      }
    }
    if (totals == null) {
      throw StateError('The report did not include a total row.');
    }
    return DailyReport(days: List.unmodifiable(days), totals: totals);
  }
}
