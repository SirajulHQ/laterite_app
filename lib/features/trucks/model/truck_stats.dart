/// Per-truck load count and sales totals from `v_truck_stats`.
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

  static TruckStats forTruck(Iterable<TruckStats> all, String truckId) {
    for (final s in all) {
      if (s.truckId == truckId) return s;
    }
    return TruckStats.none(truckId);
  }
}
