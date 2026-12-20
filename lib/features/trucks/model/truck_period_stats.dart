import '../../reports/model/report_numbers.dart';

/// One truck's trips, earnings and linked expenses over a date range, from
/// `public.truck_stats_range` (migration 0048).
///
/// The Trucks list and the truck detail both read the current IST month
/// through this one model, so the trip count matches on both screens.
class TruckPeriodStats {
  const TruckPeriodStats({
    required this.truckId,
    required this.tripCount,
    required this.earnings,
    required this.quantity,
    required this.quantityUnit,
    required this.expenseTotal,
  });

  /// A truck with no row: nothing carried, nothing spent.
  const TruckPeriodStats.none(this.truckId)
    : tripCount = 0,
      earnings = 0,
      quantity = 0,
      quantityUnit = null,
      expenseTotal = 0;

  final String truckId;

  /// Live loads on the truck in the range.
  final int tripCount;

  /// Sum of those loads' total amount.
  final double earnings;

  /// Sum of those loads' quantity, in [quantityUnit].
  final double quantity;

  /// The `MeasurementUnit` name frozen on those loads, `mixed` when they used
  /// more than one, or null when there are no loads.
  final String? quantityUnit;

  /// Sum of live expenses linked to the truck (migration 0047).
  final double expenseTotal;

  /// [row] is the RPC's snake_case row. Numbers may arrive as JSON numbers or
  /// numeric strings; [reportNum] / [reportInt] accept both.
  factory TruckPeriodStats.fromRow(Map<String, dynamic> row) =>
      TruckPeriodStats(
        truckId: (row['truck_id'] as String?) ?? '',
        tripCount: reportInt(row['trip_count']),
        earnings: reportNum(row['earnings']),
        quantity: reportNum(row['quantity']),
        quantityUnit: row['quantity_unit'] as String?,
        expenseTotal: reportNum(row['expense_total']),
      );

  static TruckPeriodStats forTruck(
    Iterable<TruckPeriodStats> all,
    String truckId,
  ) {
    for (final s in all) {
      if (s.truckId == truckId) return s;
    }
    return TruckPeriodStats.none(truckId);
  }
}
