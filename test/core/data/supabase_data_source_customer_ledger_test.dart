import 'package:flutter_test/flutter_test.dart';
import 'package:laterite_app/core/data/quarry_data_source.dart';
import 'package:laterite_app/core/data/supabase_mapper.dart';
import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/features/customers/model/ledger_entry.dart';

/// Parsing side of `SupabaseDataSource.readCustomerLedgerPage`.
///
/// The paged read hands every row of `customer_ledger()` to
/// [SupabaseRowMapper.ledgerEntryFromRow] and then to [LedgerEntry.fromJson],
/// so feeding the mapper rows in the exact shape PostgREST returns (the
/// function's `returns table` columns, snake_case, `timestamptz` with a UTC
/// offset, nulls for the columns that do not apply to the row's type) covers
/// the whole conversion. The ledger twin of the loads/payments/expenses page
/// tests.
void main() {
  /// A load row as `customer_ledger()` returns it.
  Map<String, dynamic> loadRow({
    String id = 'load-1',
    String at = '2026-04-01T06:00:00+00:00',
    Object amount = 12500.5,
    Object balanceAfter = 12750.5,
    Object? challan = 'LQ-2026-0007',
    Object? product = 'Laterite 6 inch',
    Object quantity = 12.5,
    Object unit = 'cubicFeet',
    Object rate = 1000,
    Object status = 'partial',
    Object? notes = 'Site B',
  }) => <String, dynamic>{
    'entry_type': 'load',
    'entry_id': id,
    'entry_at': at,
    'amount': amount,
    'balance_after': balanceAfter,
    'challan_number': challan,
    'load_id': null,
    'product_name': product,
    'quantity': quantity,
    'unit': unit,
    'rate': rate,
    'payment_status': status,
    'method': null,
    'reference': null,
    'notes': notes,
  };

  /// A payment row as `customer_ledger()` returns it.
  Map<String, dynamic> paymentRow({
    String id = 'pay-1',
    String at = '2026-04-01T12:30:00+00:00',
    Object amount = 4000,
    Object balanceAfter = 8750.5,
    Object? challan,
    Object? loadId,
    Object method = 'upi',
    Object? reference = 'UPI-88213',
    Object? notes = 'Advance',
  }) => <String, dynamic>{
    'entry_type': 'payment',
    'entry_id': id,
    'entry_at': at,
    'amount': amount,
    'balance_after': balanceAfter,
    'challan_number': challan,
    'load_id': loadId,
    'product_name': null,
    'quantity': null,
    'unit': null,
    'rate': null,
    'payment_status': null,
    'method': method,
    'reference': reference,
    'notes': notes,
  };

  LedgerEntry parse(Map<String, dynamic> row) =>
      LedgerEntry.fromJson(SupabaseRowMapper.ledgerEntryFromRow(row));

  group('SupabaseRowMapper.ledgerEntryFromRow', () {
    test('maps a real snake_case load row for LedgerEntry.fromJson', () {
      final mapped = SupabaseRowMapper.ledgerEntryFromRow(loadRow());

      expect(mapped['entryType'], 'load');
      expect(mapped['entryId'], 'load-1');
      expect(mapped['amount'], 12500.5);
      expect(mapped['balanceAfter'], 12750.5);
      expect(mapped['challanNumber'], 'LQ-2026-0007');
      expect(mapped['productName'], 'Laterite 6 inch');
      expect(mapped['paymentStatus'], 'partial');
      // entry_at comes back as UTC and is handed on as local time, the shape
      // every Dart model in this app parses.
      expect(
        DateTime.parse(mapped['entryAt'] as String).isUtc,
        false,
        reason: 'should be local time, not UTC',
      );

      final e = parse(loadRow());
      expect(e.type, LedgerEntryType.load);
      expect(e.isLoad, isTrue);
      expect(e.isDebit, isTrue);
      expect(e.entryId, 'load-1');
      expect(e.amount, 12500.5);
      expect(e.balanceAfter, 12750.5);
      expect(e.challanNumber, 'LQ-2026-0007');
      expect(e.productName, 'Laterite 6 inch');
      expect(e.quantity, 12.5);
      expect(e.unit, 'cubicFeet');
      expect(e.rate, 1000.0);
      expect(e.paymentStatus, PaymentStatus.partial);
      expect(e.method, isNull);
      expect(e.loadId, '');
      // Same instant, whatever the device timezone is.
      expect(e.at.toUtc(), DateTime.utc(2026, 4, 1, 6));
    });

    test('maps a real snake_case payment row, with no load behind it', () {
      final e = parse(paymentRow());

      expect(e.type, LedgerEntryType.payment);
      expect(e.isPayment, isTrue);
      expect(e.isDebit, isFalse);
      expect(e.amount, 4000.0);
      expect(e.balanceAfter, 8750.5);
      expect(e.method, PaymentMethod.upi);
      expect(e.reference, 'UPI-88213');
      expect(e.notes, 'Advance');
      // A general balance payment: no load, no challan.
      expect(e.loadId, '');
      expect(e.challanNumber, '');
      // Load-only fields stay empty.
      expect(e.productName, '');
      expect(e.quantity, isNull);
      expect(e.rate, isNull);
      expect(e.paymentStatus, isNull);
      expect(e.at.toUtc(), DateTime.utc(2026, 4, 1, 12, 30));
    });

    test('a payment against a load carries that load and its challan', () {
      final e = parse(paymentRow(loadId: 'load-9', challan: 'LQ-2026-0009'));
      expect(e.loadId, 'load-9');
      expect(e.challanNumber, 'LQ-2026-0009');
    });

    test('null and missing optional columns become empty values', () {
      final e = parse(loadRow(challan: null, product: null, notes: null));
      expect(e.challanNumber, '');
      expect(e.productName, '', reason: 'a deleted product reads as empty');
      expect(e.notes, '');
    });

    test('every payment_method value round-trips on a payment row', () {
      for (final method in PaymentMethod.values) {
        expect(parse(paymentRow(method: method.name)).method, method);
      }
    });

    test('every payment_status value round-trips on a load row', () {
      for (final status in PaymentStatus.values) {
        expect(parse(loadRow(status: status.name)).paymentStatus, status);
      }
    });

    test('numbers sent as ints still parse as doubles', () {
      final e = parse(loadRow(amount: 1000, balanceAfter: 1250, rate: 80));
      expect(e.amount, 1000.0);
      expect(e.balanceAfter, 1250.0);
      expect(e.rate, 80.0);
    });

    test('a negative balance (customer in credit) is preserved', () {
      expect(parse(paymentRow(balanceAfter: -300.25)).balanceAfter, -300.25);
    });

    test('a 23:50 entry keeps its own local day after mapping', () {
      final lateEvening = DateTime(2026, 3, 5, 23, 50);
      final e = parse(loadRow(at: lateEvening.toUtc().toIso8601String()));
      expect(e.at, lateEvening);
      expect(e.at.day, 5);
    });

    test('a load and a payment never share a de-duplication key', () {
      // Same id on purpose: the key includes the type.
      final load = parse(loadRow(id: 'same'));
      final payment = parse(paymentRow(id: 'same'));
      expect(load.key, isNot(payment.key));
      expect(load.key, 'load:same');
      expect(payment.key, 'payment:same');
    });
  });

  group('kLedgerTypeRank', () {
    test('lists a payment above a load at the same instant', () {
      // Lower rank is listed first in the newest-first ledger. A payment
      // recorded at loading time shares the load's instant and must read as
      // "billed, then paid" — so the payment is above the load.
      expect(kLedgerTypeRank['payment']!, lessThan(kLedgerTypeRank['load']!));
    });

    test('covers exactly the two entry types', () {
      expect(kLedgerTypeRank.keys.toSet(), {'payment', 'load'});
    });
  });
}
