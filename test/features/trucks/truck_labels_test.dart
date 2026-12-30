import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/data/supabase_mapper.dart';
import 'package:quarry_manager/core/utils/formatters.dart';
import 'package:quarry_manager/features/trucks/model/truck.dart';
import 'package:quarry_manager/features/trucks/model/truck_labels.dart';
import 'package:quarry_manager/features/trucks/model/truck_period_stats.dart';

/// The text on the Trucks screens, the tons / "mixed units" rule, the ₹
/// format, the status model and the period stats row.
void main() {
  final ashraf = Truck(
    id: 't1',
    number: 'KL-10-BK-4821',
    ownerName: 'Quarry Fleet',
    driverName: 'Ashraf K.',
    driverPhone: '9847155210',
    truckType: '10-Wheeler',
    capacity: 28,
    createdAt: DateTime(2026, 1, 1),
  );

  TruckPeriodStats stats({
    int trips = 14,
    double quantity = 348,
    String? unit = 'tonnes',
  }) => TruckPeriodStats(
    truckId: 't1',
    tripCount: trips,
    earnings: 214500,
    quantity: quantity,
    quantityUnit: unit,
    expenseTotal: 42800,
  );

  group('quantity: tons and mixed units', () {
    test('tonnes read as tons', () {
      expect(TruckLabels.quantity(348, 'tonnes'), '348 tons');
      expect(TruckLabels.quantity(26.4, 'tonnes'), '26.4 tons');
      expect(TruckLabels.quantity(1, 'tonnes'), '1 ton');
    });

    test('other units read as themselves', () {
      expect(TruckLabels.quantity(12, 'truckLoad'), '12 loads');
      expect(TruckLabels.quantity(1, 'truckLoad'), '1 load');
      expect(TruckLabels.quantity(40, 'cubicMetre'), '40 cu m');
      expect(TruckLabels.quantity(3, 'pieces'), '3 pieces');
    });

    test('mixed units never show a false sum; no unit shows nothing', () {
      expect(TruckLabels.quantity(15, 'mixed'), 'mixed units');
      expect(TruckLabels.quantity(0, null), '');
      expect(TruckLabels.quantity(0, ''), '');
    });

    test('the Month Earnings line', () {
      expect(
        TruckLabels.monthTrips(stats(), failed: false),
        '14 trips · 348 tons',
      );
      expect(
        TruckLabels.monthTrips(stats(unit: 'mixed'), failed: false),
        '14 trips · mixed units',
      );
      expect(
        TruckLabels.monthTrips(stats(trips: 1, quantity: 1), failed: false),
        '1 trip · 1 ton',
      );
      expect(
        TruckLabels.monthTrips(
          stats(trips: 0, quantity: 0, unit: null),
          failed: false,
        ),
        '0 trips',
      );
      expect(TruckLabels.monthTrips(null, failed: false), '…');
      expect(TruckLabels.monthTrips(null, failed: true), '—');
    });
  });

  group('list labels', () {
    test('fleet count', () {
      expect(TruckLabels.fleetCount(12), '12 vehicles');
      expect(TruckLabels.fleetCount(1), '1 vehicle');
      expect(TruckLabels.fleetCount(0), '0 vehicles');
    });

    test('trips', () {
      expect(TruckLabels.trips(stats(), failed: false), '14 trips');
      expect(TruckLabels.trips(stats(trips: 1), failed: false), '1 trip');
      expect(TruckLabels.trips(null, failed: false), '… trips');
      expect(TruckLabels.trips(null, failed: true), '— trips');
    });

    test('people, with and without the phone', () {
      expect(
        TruckLabels.people(ashraf),
        'Driver: Ashraf K. · Owner: Quarry Fleet',
      );
      expect(
        TruckLabels.people(ashraf, withPhone: true),
        'Driver: Ashraf K. (+91 98471 55210) · Owner: Quarry Fleet',
      );
      expect(
        TruckLabels.people(ashraf.copyWith(ownerName: '')),
        'Driver: Ashraf K.',
      );
      expect(
        TruckLabels.people(ashraf.copyWith(driverName: '', driverPhone: '')),
        'Owner: Quarry Fleet',
      );
      expect(
        TruckLabels.people(
          Truck(id: 'x', number: 'KL-1', createdAt: DateTime(2026)),
        ),
        'No driver or owner set',
      );
    });

    test('type and capacity', () {
      expect(TruckLabels.typeAndCapacity(ashraf), '10-Wheeler · 28 tons');
      expect(
        TruckLabels.typeAndCapacity(ashraf.copyWith(truckType: '')),
        '28 tons',
      );
      expect(
        TruckLabels.typeAndCapacityLong(
          ashraf.copyWith(truckType: '10-Wheeler Tipper'),
        ),
        '10-Wheeler Tipper · Capacity 28 tons',
      );
      expect(
        TruckLabels.typeAndCapacity(
          Truck(id: 'x', number: 'KL-1', createdAt: DateTime(2026)),
        ),
        'Type not set',
      );
    });

    test('phone and challan display', () {
      expect(TruckLabels.displayPhone('9847155210'), '+91 98471 55210');
      expect(TruckLabels.displayPhone('0484 234567'), '0484 234567');
      expect(TruckLabels.challan('CH-2048'), '#CH-2048');
      expect(TruckLabels.challan('#CH-2048'), '#CH-2048');
      expect(TruckLabels.challan(' '), '');
    });
  });

  group('₹ with a space and Indian grouping', () {
    test('whole rupees, paise only when present, negatives', () {
      expect(Fmt.rupees(214500), '₹ 2,14,500');
      expect(Fmt.rupees(42800), '₹ 42,800');
      expect(Fmt.rupees(0), '₹ 0');
      expect(Fmt.rupees(912.5), '₹ 912.50');
      expect(Fmt.rupees(10000000), '₹ 1,00,00,000');
      expect(Fmt.rupees(-3200), '-₹ 3,200');
    });
  });

  group('truck status', () {
    test('defaults to active, round-trips, maps to the database', () {
      expect(TruckStatus.fromName(null), TruckStatus.active);
      expect(TruckStatus.fromName('unknown'), TruckStatus.active);
      final service = ashraf.copyWith(status: TruckStatus.service);
      expect(service.toJson()['status'], 'service');
      expect(Truck.fromJson(service.toJson()).status, TruckStatus.service);
      expect(
        Truck.fromJson(ashraf.toJson()..remove('status')).status,
        TruckStatus.active,
        reason: 'a row saved before 0046',
      );
      expect(
        SupabaseRowMapper.truckUpdateRow(service.toJson())['status'],
        'service',
      );
      expect(
        Truck.fromJson(
          SupabaseRowMapper.truckFromRow({
            'id': 't1',
            'number': 'KL-1',
            'capacity': 0,
            'status': 'service',
            'created_at': '2026-01-01T00:00:00Z',
          }),
        ).status,
        TruckStatus.service,
      );
    });
  });

  group('period stats rows', () {
    test('parse numbers and numeric strings; no row is zero', () {
      final row = TruckPeriodStats.fromRow({
        'truck_id': 't1',
        'trip_count': '14',
        'earnings': '214500.00',
        'quantity': 348,
        'quantity_unit': 'tonnes',
        'expense_total': '42800',
      });
      expect(row.tripCount, 14);
      expect(row.earnings, 214500);
      expect(row.quantity, 348);
      expect(row.quantityUnit, 'tonnes');
      expect(row.expenseTotal, 42800);

      final none = TruckPeriodStats.forTruck([row], 't2');
      expect(none.tripCount, 0);
      expect(none.earnings, 0);
      expect(none.quantityUnit, isNull);
      expect(none.expenseTotal, 0);
    });
  });
}
