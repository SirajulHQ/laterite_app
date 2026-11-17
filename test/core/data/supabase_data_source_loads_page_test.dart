import 'package:flutter_test/flutter_test.dart';
import 'package:laterite_app/core/data/supabase_mapper.dart';
import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/features/loading/model/load_entry.dart';

/// Test that SupabaseDataSource.readLoadsPage correctly maps snake_case
/// PostgREST responses to camelCase for LoadEntry.fromJson.
///
/// This test caught the bug where loads paging returned snake_case keys but
/// LoadEntry.fromJson expected camelCase, causing type cast errors on phone.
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
  });
}
