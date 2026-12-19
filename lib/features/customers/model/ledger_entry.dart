import '../../../core/enums/enums.dart';

/// Which kind of ledger row this is.
enum LedgerEntryType {
  load,
  payment;

  static LedgerEntryType fromName(String? name) =>
      name == 'payment' ? LedgerEntryType.payment : LedgerEntryType.load;
}

/// One row of a customer's server-side ledger (load or payment).
class LedgerEntry {
  const LedgerEntry({
    required this.type,
    required this.entryId,
    required this.at,
    required this.amount,
    required this.balanceAfter,
    this.challanNumber = '',
    this.loadId = '',
    this.truckNumber = '',
    this.receiptNumber = '',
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
  final String entryId;
  final DateTime at;
  final double amount;
  final double balanceAfter;
  final String challanNumber;
  final String loadId;

  /// Registration number of the truck the load went out on. Load rows only;
  /// empty for payments (and for a load whose truck has since been removed).
  final String truckNumber;

  /// The payment's receipt number (e.g. `LQ-2026-R0001`). Payment rows only;
  /// empty for loads.
  final String receiptNumber;

  final String productName;
  final double? quantity;
  final String? unit;
  final double? rate;
  final PaymentStatus? paymentStatus;
  final PaymentMethod? method;
  final String reference;
  final String notes;

  bool get isLoad => type == LedgerEntryType.load;
  bool get isPayment => type == LedgerEntryType.payment;

  bool get isDebit => isLoad;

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
      truckNumber: json['truckNumber'] as String? ?? '',
      receiptNumber: json['receiptNumber'] as String? ?? '',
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
