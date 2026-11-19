import '../../../core/enums/enums.dart';

/// Which kind of ledger row this is.
enum LedgerEntryType {
  load,
  payment;

  static LedgerEntryType fromName(String? name) =>
      name == 'payment' ? LedgerEntryType.payment : LedgerEntryType.load;
}

/// One row of a customer's server-side ledger (`customer_ledger()`, migration
/// 0024): either a load (a debit, billed to the customer) or a payment (a
/// credit, collected from them).
///
/// Everything the screen shows is on the row, so rendering needs no lookup
/// against the in-memory lists:
///  * a load carries its challan, product name, quantity, unit, rate and
///    payment status;
///  * a payment carries its method, reference and notes, and — when it was
///    recorded against a specific load — that load's id and challan.
///
/// [balanceAfter] is the customer's balance immediately after this entry,
/// computed by the server over the whole unfiltered ledger, so it is right
/// whichever pages are loaded and whichever filter is on.
class LedgerEntry {
  const LedgerEntry({
    required this.type,
    required this.entryId,
    required this.at,
    required this.amount,
    required this.balanceAfter,
    this.challanNumber = '',
    this.loadId = '',
    this.productName = '',
    this.quantity,
    this.unit,
    this.rate,
    this.paymentStatus,
    this.method,
    this.reference = '',
    this.notes = '',
  });

  final LedgerEntryType type;

  /// The load's or the payment's own id.
  final String entryId;

  /// `loaded_at` for a load, `paid_at` for a payment.
  final DateTime at;

  /// The load's total, or the payment's amount (always positive; [isDebit]
  /// says which way it moves the balance).
  final double amount;

  /// The customer's balance after this entry.
  final double balanceAfter;

  /// A load: its own challan. A payment: the challan of the load it was
  /// recorded against, or empty for a general balance payment.
  final String challanNumber;

  /// Payments only: the load this payment was recorded against, or empty.
  final String loadId;

  /// Loads only. Empty if the product has since been deleted.
  final String productName;
  final double? quantity;
  final String? unit;
  final double? rate;
  final PaymentStatus? paymentStatus;

  /// Payments only.
  final PaymentMethod? method;
  final String reference;
  final String notes;

  bool get isLoad => type == LedgerEntryType.load;
  bool get isPayment => type == LedgerEntryType.payment;

  /// A load is billed to the customer (raises what they owe); a payment is
  /// collected from them (lowers it).
  bool get isDebit => isLoad;

  /// Unique across both kinds, for de-duplication in the paged list: a load
  /// and a payment could never share an id in practice, but the key does not
  /// rely on that.
  String get key => '${type.name}:$entryId';

  factory LedgerEntry.fromJson(Map<String, dynamic> json) {
    final type = LedgerEntryType.fromName(json['entryType'] as String?);
    return LedgerEntry(
      type: type,
      entryId: json['entryId'] as String,
      at: DateTime.tryParse(json['entryAt'] as String? ?? '') ?? DateTime.now(),
      amount: (json['amount'] as num?)?.toDouble() ?? 0,
      balanceAfter: (json['balanceAfter'] as num?)?.toDouble() ?? 0,
      challanNumber: json['challanNumber'] as String? ?? '',
      loadId: json['loadId'] as String? ?? '',
      productName: json['productName'] as String? ?? '',
      quantity: (json['quantity'] as num?)?.toDouble(),
      unit: json['unit'] as String?,
      rate: (json['rate'] as num?)?.toDouble(),
      paymentStatus: type == LedgerEntryType.load
          ? PaymentStatus.fromName(json['paymentStatus'] as String?)
          : null,
      method: type == LedgerEntryType.payment
          ? PaymentMethod.fromName(json['method'] as String?)
          : null,
      reference: json['reference'] as String? ?? '',
      notes: json['notes'] as String? ?? '',
    );
  }
}
