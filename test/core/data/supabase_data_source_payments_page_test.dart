import 'package:flutter_test/flutter_test.dart';
import 'package:quarry_manager/core/data/supabase_mapper.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/features/payments/model/payment.dart';

/// Row-mapping tests for [SupabaseRowMapper.paymentFromRow].
void main() {
  group('SupabaseRowMapper.paymentFromRow', () {
    test('maps a real snake_case PostgREST row for Payment.fromJson', () {
      final fakeRow = <String, dynamic>{
        'id': 'pay-123',
        // Columns a real row carries that the client has no business reading.
        'quarry_id': 'quarry-1',
        'created_at': '2026-11-15T09:21:00.000Z',
        'deleted_at': null,
        'deleted_by': null,
        // The real payload.
        'customer_id': 'cust-456',
        'load_id': 'load-789',
        'receipt_number': 'LQ-2026-R0042',
        'amount': 7500.5,
        'method': 'upi',
        'reference': 'UPI-88213',
        'notes': 'Advance against Tuesday load',
        'paid_at': '2026-11-15T09:20:00.000Z',
      };

      final mapped = SupabaseRowMapper.paymentFromRow(fakeRow);

      expect(mapped['id'], 'pay-123');
      expect(mapped['customerId'], 'cust-456');
      expect(mapped['loadId'], 'load-789');
      expect(mapped['receiptNumber'], 'LQ-2026-R0042');
      expect(mapped['amount'], 7500.5);
      expect(mapped['method'], 'upi');
      expect(mapped['reference'], 'UPI-88213');
      expect(mapped['notes'], 'Advance against Tuesday load');

      expect(mapped['paidAt'], '2026-11-15T09:20:00.000Z');
      expect(DateTime.parse(mapped['paidAt'] as String).isUtc, isTrue);

      final payment = Payment.fromJson(mapped);
      expect(payment.id, 'pay-123');
      expect(payment.customerId, 'cust-456');
      expect(payment.loadId, 'load-789');
      expect(payment.receiptNumber, 'LQ-2026-R0042');
      expect(payment.amount, 7500.5);
      expect(payment.method, PaymentMethod.upi);
      expect(payment.reference, 'UPI-88213');
      expect(payment.notes, 'Advance against Tuesday load');
      // Same instant, whatever the device timezone is.
      expect(payment.paidAt.toUtc(), DateTime.utc(2026, 11, 15, 9, 20));
    });

    test('a general balance payment keeps an empty loadId, not null', () {
      final fakeRow = <String, dynamic>{
        'id': 'pay-999',
        'customer_id': 'cust-999',
        'load_id': null,
        'receipt_number': null,
        'amount': 1000,
        'method': 'cash',
        'reference': null,
        'notes': null,
        'paid_at': '2026-11-16T04:30:00.000Z',
      };

      final mapped = SupabaseRowMapper.paymentFromRow(fakeRow);
      expect(mapped['loadId'], '');
      expect(mapped['receiptNumber'], '');
      expect(mapped['reference'], '');
      expect(mapped['notes'], '');

      final payment = Payment.fromJson(mapped);
      expect(payment.loadId, '');
      expect(payment.reference, '');
      expect(payment.notes, '');
      expect(payment.amount, 1000.0);
      expect(payment.method, PaymentMethod.cash);
    });

    test('an embedded load carries its challan number; none reads empty', () {
      Map<String, dynamic> row(Object? load) => {
        'id': 'pay-embed',
        'customer_id': 'cust-1',
        'load_id': load == null ? null : 'load-1',
        'amount': 100,
        'method': 'cash',
        'reference': '',
        'notes': '',
        'paid_at': '2026-11-16T04:30:00.000Z',
        'load': load,
      };

      final linked = Payment.fromJson(
        SupabaseRowMapper.paymentFromRow(
          row({'challan_number': 'LQ-2026-0047'}),
        ),
      );
      expect(linked.loadChallanNumber, 'LQ-2026-0047');

      final general = Payment.fromJson(
        SupabaseRowMapper.paymentFromRow(row(null)),
      );
      expect(general.loadChallanNumber, '');
      expect(
        general.toJson().containsKey('loadChallanNumber'),
        isFalse,
        reason: 'it belongs to the load and is never written',
      );
    });

    test('every payment_method value round-trips', () {
      for (final method in PaymentMethod.values) {
        final mapped = SupabaseRowMapper.paymentFromRow(<String, dynamic>{
          'id': 'pay-${method.name}',
          'customer_id': 'cust-1',
          'load_id': null,
          'amount': 1,
          'method': method.name,
          'reference': '',
          'notes': '',
          'paid_at': '2026-11-16T04:30:00.000Z',
        });
        expect(Payment.fromJson(mapped).method, method);
      }
    });

    test('an amount sent as an int still parses as a double', () {
      final mapped = SupabaseRowMapper.paymentFromRow(<String, dynamic>{
        'id': 'pay-int',
        'customer_id': 'cust-1',
        'load_id': null,
        'amount': 2500,
        'method': 'bank',
        'reference': '',
        'notes': '',
        'paid_at': '2026-11-16T04:30:00.000Z',
      });
      expect(Payment.fromJson(mapped).amount, 2500.0);
    });
  });
}
