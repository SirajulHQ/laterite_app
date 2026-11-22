/// How many loads one truck has carried and what they were worth, as the
/// server counts them (`v_truck_stats`, migration 0025). Live loads only: a
/// soft-deleted load is in neither number.
///
/// A truck with no loads has NO row in the view. That is not "unknown", it is
/// zero: such a truck has 0 loads and 0 in sales. Read a truck's stats through
/// [forTruck], which returns [TruckStats.none] for a truck the view did not
/// list, so no screen has to remember to treat a missing row as zero.
class TruckStats {
  const TruckStats({
    required this.truckId,
    required this.loadCount,
    required this.totalSales,
  });

  /// The stats of a truck with no loads: 0 loads, 0 sales.
  const TruckStats.none(this.truckId) : loadCount = 0, totalSales = 0;

  /// [json] is camelCase, as produced by `SupabaseRowMapper.truckStatsFromRow`.
  factory TruckStats.fromJson(Map<String, dynamic> json) => TruckStats(
    truckId: json['truckId'] as String,
    loadCount: (json['loadCount'] as num?)?.toInt() ?? 0,
    totalSales: (json['totalSales'] as num?)?.toDouble() ?? 0,
  );

  final String truckId;

  /// Number of live loads on this truck.
  final int loadCount;

  /// Sum of `total_amount` over this truck's live loads.
  final double totalSales;

  /// The entry for [truckId] in [all], or [TruckStats.none] if the view had no
  /// row for it (which means the truck has no loads).
  static TruckStats forTruck(Iterable<TruckStats> all, String truckId) {
    for (final s in all) {
      if (s.truckId == truckId) return s;
    }
    return TruckStats.none(truckId);
  }
}
