import '../../../core/enums/enums.dart';
import '../../../core/utils/formatters.dart';
import 'truck.dart';
import 'truck_period_stats.dart';

/// Text shown on the Trucks screens, as pure functions so it can be tested
/// without a widget.
abstract final class TruckLabels {
  /// "12 vehicles" / "1 vehicle": the whole fleet, never a search result.
  static String fleetCount(int total) =>
      total == 1 ? '1 vehicle' : '$total vehicles';

  /// "14 trips" / "1 trip"; "… trips" while loading, "— trips" if the stats
  /// could not be read.
  static String trips(TruckPeriodStats? stats, {required bool failed}) {
    if (stats == null) return failed ? '— trips' : '… trips';
    return _tripWord(stats.tripCount);
  }

  /// "28 tons" / "1 ton" / "28.5 tons". Capacity is always entered in tons.
  static String capacity(double tons) =>
      '${Fmt.qty(tons)} ${tons == 1 ? 'ton' : 'tons'}';

  /// The list card's bottom-left line: "10-Wheeler · 28 tons".
  static String typeAndCapacity(Truck truck) {
    final parts = [
      if (truck.truckType.trim().isNotEmpty) truck.truckType.trim(),
      if (truck.capacity > 0) capacity(truck.capacity),
    ];
    return parts.isEmpty ? 'Type not set' : parts.join(' · ');
  }

  /// The detail card's second line: "10-Wheeler Tipper · Capacity 28 tons".
  /// Empty when neither is set.
  static String typeAndCapacityLong(Truck truck) => [
    if (truck.truckType.trim().isNotEmpty) truck.truckType.trim(),
    if (truck.capacity > 0) 'Capacity ${capacity(truck.capacity)}',
  ].join(' · ');

  /// "Driver: Ashraf K. · Owner: Quarry Fleet". With [withPhone] the driver's
  /// phone follows the name: "Driver: Ashraf K. (+91 98471 55210)".
  static String people(Truck truck, {bool withPhone = false}) {
    final name = truck.driverName.trim();
    final phone = withPhone && truck.driverPhone.trim().isNotEmpty
        ? displayPhone(truck.driverPhone)
        : '';
    final driver = switch ((name.isEmpty, phone.isEmpty)) {
      (false, false) => 'Driver: $name ($phone)',
      (false, true) => 'Driver: $name',
      (true, false) => 'Driver: $phone',
      (true, true) => '',
    };
    final owner = truck.ownerName.trim().isEmpty
        ? ''
        : 'Owner: ${truck.ownerName.trim()}';
    final parts = [driver, owner].where((p) => p.isNotEmpty).toList();
    return parts.isEmpty ? 'No driver or owner set' : parts.join(' · ');
  }

  /// A stored 10-digit Indian mobile (starting 6–9) as "+91 98471 55210";
  /// anything else, such as a landline, unchanged.
  static String displayPhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (!RegExp(r'^[6-9]\d{9}$').hasMatch(digits)) return raw.trim();
    return '+91 ${digits.substring(0, 5)} ${digits.substring(5)}';
  }

  /// A quantity in the unit frozen on the loads: "26.4 tons", "3 loads",
  /// "40 cu m". [unitName] `mixed` reads "mixed units"; null reads "".
  static String quantity(double value, String? unitName) {
    if (unitName == null || unitName.isEmpty) return '';
    if (unitName == 'mixed') return 'mixed units';
    final unit = MeasurementUnit.fromName(unitName);
    final word = switch (unit) {
      MeasurementUnit.tonnes => value == 1 ? 'ton' : 'tons',
      MeasurementUnit.truckLoad => value == 1 ? 'load' : 'loads',
      MeasurementUnit.pieces => value == 1 ? 'piece' : 'pieces',
      _ => unit.shortLabel,
    };
    return '${Fmt.qty(value)} $word';
  }

  /// The Month Earnings sub-line: "14 trips · 348 tons", "14 trips · mixed
  /// units" or "0 trips". "…" while loading, "—" when unavailable.
  static String monthTrips(TruckPeriodStats? stats, {required bool failed}) {
    if (stats == null) return failed ? '—' : '…';
    final trips = _tripWord(stats.tripCount);
    if (stats.tripCount == 0) return trips;
    final amount = quantity(stats.quantity, stats.quantityUnit);
    return amount.isEmpty ? trips : '$trips · $amount';
  }

  /// "#CH-2048": a challan number with one leading "#".
  static String challan(String number) {
    final trimmed = number.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.startsWith('#') ? trimmed : '#$trimmed';
  }

  static String _tripWord(int count) => count == 1 ? '1 trip' : '$count trips';
}
