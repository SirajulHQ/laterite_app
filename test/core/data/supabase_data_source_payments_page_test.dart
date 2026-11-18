import 'package:flutter_test/flutter_test.dart';
import 'package:laterite_app/core/data/supabase_mapper.dart';
import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/features/payments/model/payment.dart';

/// Parsing side of `SupabaseDataSource.readPaymentsPage`.
///
/// The paged read hands every row to [SupabaseRowMapper.paymentFromRow] and
/// then to [Payment.fromJson], so feeding the mapper a row in the exact shape
/// PostgREST returns for `public.payments` (snake_case, nullable text columns,
/// a `timestamptz` with a UTC offset, plus the tenant/audit columns the mapper
/// is expected to ignore) covers the whole conversion.
///
/// This is the payments twin of supabase_data_source_loads_page_test.dart,
/// which exists because the loads page once returned snake_case keys straight
/// to a model expecting camelCase and blew up with a cast error on the phone.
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
      expect(mapped['amount'], 7500.5);
      expect(mapped['method'], 'upi');
      expect(mapped['reference'], 'UPI-88213');
      expect(mapped['notes'], 'Advance against Tuesday load');

      // paid_at comes back as UTC and is handed on as local time, the shape
      // every Dart model in this app parses.
      expect(mapped['paidAt'], isA<String>());
      expect(
        DateTime.parse(mapped['paidAt'] as String).isUtc,
        false,
        reason: 'should be local time, not UTC',
      );

      final payment = Payment.fromJson(mapped);
      expect(payment.id, 'pay-123');
      expect(payment.customerId, 'cust-456');
      expect(payment.loadId, 'load-789');
      expect(payment.amount, 7500.5);
      expect(payment.method, PaymentMethod.upi);
      expect(payment.reference, 'UPI-88213');
      expect(payment.notes, 'Advance against Tuesday load');
      // Same instant, whatever the device timezone is.
      expect(payment.paidAt.toUtc(), DateTime.utc(2026, 11, 15, 9, 20));
    });

    test('a general balance payment keeps an empty loadId, not null', () {
      // load_id null is the "money against the customer balance, not a
      // specific load" case; Payment models that as an empty string.
      final fakeRow = <String, dynamic>{
        'id': 'pay-999',
        'customer_id': 'cust-999',
        'load_id': null,
        'amount': 1000,
        'method': 'cash',
        'reference': null,
        'notes': null,
        'paid_at': '2026-11-16T04:30:00.000Z',
      };

      final mapped = SupabaseRowMapper.paymentFromRow(fakeRow);
      expect(mapped['loadId'], '');
      expect(mapped['reference'], '');
      expect(mapped['notes'], '');

      final payment = Payment.fromJson(mapped);
      expect(payment.loadId, '');
      expect(payment.reference, '');
      expect(payment.notes, '');
      expect(payment.amount, 1000.0);
      expect(payment.method, PaymentMethod.cash);
    });

    test('every payment_method value round-trips', () {
      // The Postgres enum public.payment_method holds exactly these five
      // labels (migration 0001), so each has to parse back to its Dart twin.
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
      // numeric(14,2) can arrive as either 1000 or 1000.0 depending on the
      // value; Payment.amount is a double either way.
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
