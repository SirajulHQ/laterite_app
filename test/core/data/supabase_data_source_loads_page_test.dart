import 'package:flutter_test/flutter_test.dart';
import 'package:quarry_manager/core/data/supabase_mapper.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/features/loading/model/load_entry.dart';

/// Row-mapping tests for [SupabaseRowMapper.loadFromRow] and day windows.
void main() {
  group('SupabaseRowMapper.loadFromRow', () {
    test('maps snake_case PostgREST response to camelCase for LoadEntry', () {
      // Simulate a real PostgREST response (snake_case)
      final fakeRow = <String, dynamic>{
        'id': 'load-123',
        'customer_id': 'cust-456',
        'truck_id': 'truck-789',
        'product_id': 'prod-111',
        'driver_name': 'Rajesh Kumar',
        'driver_phone': '9876543210',
        'quantity': 15.5,
        'unit': 'cubicFeet',
        'rate': 850.0,
        'total_amount': 13175.0,
        'payment_status': 'credit',
        'payment_method': 'upi',
        'paid_amount': 5000.0,
        'notes': 'Delivery at site B',
        'loaded_at': '2024-11-15T14:30:00.000Z',
        'challan_number': 'LQ-2024-0042',
        'labour_ids': ['labour-2', 'labour-1'],
        'labour_names': ['Bina', 'Asha'],
        'dispatcher_name': 'Supervisor Dev',
      };

      // Map through the shared mapper
      final mapped = SupabaseRowMapper.loadFromRow(fakeRow);

      // Verify all snake_case -> camelCase conversions
      expect(mapped['id'], 'load-123');
      expect(mapped['customerId'], 'cust-456');
      expect(mapped['truckId'], 'truck-789');
      expect(mapped['productId'], 'prod-111');
      expect(mapped['driverName'], 'Rajesh Kumar');
      expect(mapped['driverPhone'], '9876543210');
      expect(mapped['quantity'], 15.5);
      expect(mapped['unit'], 'cubicFeet');
      expect(mapped['rate'], 850.0);
      expect(mapped['totalAmount'], 13175.0);
      expect(mapped['paymentStatus'], 'credit');
      expect(mapped['paymentMethod'], 'upi');
      expect(mapped['paidAmount'], 5000.0);
      expect(mapped['notes'], 'Delivery at site B');
      expect(mapped['challanNumber'], 'LQ-2024-0042');
      expect(mapped['labourAssignments'], [
        {'id': 'labour-2', 'name': 'Bina'},
        {'id': 'labour-1', 'name': 'Asha'},
      ]);
      expect(mapped['dispatcherName'], 'Supervisor Dev');

      // Timestamp should be converted to local time
      expect(mapped['loadedAt'], isA<String>());
      final loadedAt = DateTime.parse(mapped['loadedAt'] as String);
      expect(loadedAt.isUtc, false, reason: 'should be local time');

      // Verify LoadEntry.fromJson can parse it without errors
      final entry = LoadEntry.fromJson(mapped);
      expect(entry.id, 'load-123');
      expect(entry.customerId, 'cust-456');
      expect(entry.truckId, 'truck-789');
      expect(entry.productId, 'prod-111');
      expect(entry.driverName, 'Rajesh Kumar');
      expect(entry.driverPhone, '9876543210');
      expect(entry.quantity, 15.5);
      expect(entry.unit, 'cubicFeet');
      expect(entry.rate, 850.0);
      expect(entry.totalAmount, 13175.0);
      expect(entry.paymentStatus, PaymentStatus.credit);
      expect(entry.paymentMethod, PaymentMethod.upi);
      expect(entry.paidAmount, 5000.0);
      expect(entry.notes, 'Delivery at site B');
      expect(entry.challanNumber, 'LQ-2024-0042');
      expect(entry.labourAssignments.map((item) => item.id), [
        'labour-2',
        'labour-1',
      ]);
      expect(entry.labourAssignments.map((item) => item.name), [
        'Bina',
        'Asha',
      ]);
      expect(entry.dispatcherName, 'Supervisor Dev');
    });

    test('handles null/empty optional fields correctly', () {
      final fakeRow = <String, dynamic>{
        'id': 'load-999',
        'customer_id': 'cust-999',
        'truck_id': 'truck-999',
        'product_id': 'prod-999',
        'driver_name': null, // null in DB
        'driver_phone': null,
        'quantity': 1.0,
        'unit': 'truckLoad',
        'rate': 5000.0,
        'total_amount': 5000.0,
        'payment_status': 'paid',
        'payment_method': 'cash',
        'paid_amount': 5000.0,
        'notes': null,
        'loaded_at': '2024-11-16T10:00:00.000Z',
        'challan_number': 'LQ-2024-0100',
      };

      final mapped = SupabaseRowMapper.loadFromRow(fakeRow);
      final entry = LoadEntry.fromJson(mapped);

      // Nulls should become empty strings (per _nullToEmpty)
      expect(entry.driverName, '');
      expect(entry.driverPhone, '');
      expect(entry.notes, '');
    });

    test('handles all payment statuses correctly', () {
      for (final status in ['credit', 'paid']) {
        final fakeRow = <String, dynamic>{
          'id': 'load-$status',
          'customer_id': 'cust-1',
          'truck_id': 'truck-1',
          'product_id': 'prod-1',
          'driver_name': '',
          'driver_phone': '',
          'quantity': 1.0,
          'unit': 'truckLoad',
          'rate': 1000.0,
          'total_amount': 1000.0,
          'payment_status': status,
          'payment_method': 'cash',
          'paid_amount': status == 'paid' ? 1000.0 : 0.0,
          'notes': '',
          'loaded_at': '2024-11-16T10:00:00.000Z',
          'challan_number': 'LQ-2024-0001',
        };

        final mapped = SupabaseRowMapper.loadFromRow(fakeRow);
        final entry = LoadEntry.fromJson(mapped);

        expect(
          entry.paymentStatus,
          status == 'paid' ? PaymentStatus.paid : PaymentStatus.credit,
        );
      }
    });

    test('rejects mismatched labour id and name arrays', () {
      expect(
        () => SupabaseRowMapper.loadFromRow({
          'labour_ids': ['labour-1', 'labour-2'],
          'labour_names': ['Asha'],
        }),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'Load labour assignment data is inconsistent',
          ),
        ),
      );
    });

    test('a 23:50 loaded_at keeps its own local day after mapping', () {
      final lateEvening = DateTime(2026, 3, 5, 23, 50);
      final mapped = SupabaseRowMapper.loadFromRow(<String, dynamic>{
        'id': 'load-late',
        'customer_id': 'cust-1',
        'truck_id': 'truck-1',
        'product_id': 'prod-1',
        'driver_name': '',
        'driver_phone': '',
        'quantity': 1.0,
        'unit': 'truckLoad',
        'rate': 1000.0,
        'total_amount': 1000.0,
        'payment_status': 'credit',
        'payment_method': 'cash',
        'paid_amount': 0.0,
        'notes': '',
        // What PostgREST sends for that instant.
        'loaded_at': lateEvening.toUtc().toIso8601String(),
        'challan_number': 'LQ-2026-0001',
      });

      final entry = LoadEntry.fromJson(mapped);
      expect(entry.loadedAt, lateEvening);
      expect(entry.loadedAt.day, 5);
      expect(entry.loadedAt.hour, 23);
      expect(entry.loadedAt.minute, 50);
    });
  });

  // ── Day window helpers ──────────────────────────────────────────────────
  group('SupabaseRowMapper day windows', () {
    test('a 23:50 IST row falls inside its own day window only', () {
      final day = DateTime(2026, 3, 5);
      final instant = DateTime.utc(2026, 3, 5, 18, 20); // 23:50 IST

      final start = DateTime.parse(SupabaseRowMapper.dayStartUtcIso(day)!);
      final endExclusive = DateTime.parse(
        SupabaseRowMapper.dayEndExclusiveUtcIso(day)!,
      );

      // gte(start) and lt(end) — exactly what the query builder sends.
      expect(instant.isBefore(start), isFalse, reason: 'at or after the start');
      expect(instant.isBefore(endExclusive), isTrue, reason: 'before the end');

      // The day before must not catch it...
      final dayBefore = DateTime(2026, 3, 4);
      final beforeEnd = DateTime.parse(
        SupabaseRowMapper.dayEndExclusiveUtcIso(dayBefore)!,
      );
      expect(instant.isBefore(beforeEnd), isFalse);

      // ...and neither must the day after.
      final dayAfter = DateTime(2026, 3, 6);
      final afterStart = DateTime.parse(
        SupabaseRowMapper.dayStartUtcIso(dayAfter)!,
      );
      expect(instant.isBefore(afterStart), isTrue);
    });

    test('one day ends exactly where the next begins', () {
      final day = DateTime(2026, 3, 5);
      expect(
        SupabaseRowMapper.dayEndExclusiveUtcIso(day),
        SupabaseRowMapper.dayStartUtcIso(DateTime(2026, 3, 6)),
      );
    });

    test('the window starts at midnight IST, independent of device zone', () {
      final start = DateTime.parse(
        SupabaseRowMapper.dayStartUtcIso(DateTime(2026, 3, 5))!,
      );
      expect(start, DateTime.utc(2026, 3, 4, 18, 30));
    });

    test('a stray time component does not move the boundary', () {
      expect(
        SupabaseRowMapper.dayStartUtcIso(DateTime(2026, 3, 5, 14, 37)),
        SupabaseRowMapper.dayStartUtcIso(DateTime(2026, 3, 5)),
      );
      expect(
        SupabaseRowMapper.dayEndExclusiveUtcIso(DateTime(2026, 3, 5, 14, 37)),
        SupabaseRowMapper.dayEndExclusiveUtcIso(DateTime(2026, 3, 5)),
      );
    });

    test('a month boundary rolls over correctly in IST', () {
      final end = DateTime.parse(
        SupabaseRowMapper.dayEndExclusiveUtcIso(DateTime(2026, 3, 31))!,
      );
      expect(end, DateTime.utc(2026, 3, 31, 18, 30));
    });

    test('no date means no filter on that side', () {
      expect(SupabaseRowMapper.dayStartUtcIso(null), isNull);
      expect(SupabaseRowMapper.dayEndExclusiveUtcIso(null), isNull);
    });
  });
}
