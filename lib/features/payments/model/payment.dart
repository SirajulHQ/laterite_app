import '../../../core/enums/enums.dart';

/// Money received against one specific load / challan.
class Payment {
  final String id;
  final String customerId;

  /// The load this payment settles. New writes require a non-empty id since
  /// migration 0049. Empty is accepted only when parsing legacy test/history
  /// data that predates the invariant.
  final String loadId;

  /// Immutable receipt number assigned by the server (for example
  /// `LQ-2026-R0001`). Empty only for legacy/local fixture data that predates
  /// receipt numbering.
  final String receiptNumber;

  /// Challan number of the linked load, read from the server for display.
  /// Empty only for legacy rows or data-source fixtures. Not part of [toJson]: it belongs to the load, so it is never stored on the payment.
  final String loadChallanNumber;

  final double amount;
  final PaymentMethod method;
  final String reference; // cheque no, UPI ref, bank ref, etc.
  final String notes;
  final DateTime paidAt;

  const Payment({
    required this.id,
    required this.customerId,
    this.loadId = '',
    this.receiptNumber = '',
    this.loadChallanNumber = '',
    required this.amount,
    required this.method,
    this.reference = '',
    this.notes = '',
    required this.paidAt,
  });

  Payment copyWith({
    String? customerId,
    String? loadId,
    String? receiptNumber,
    String? loadChallanNumber,
    double? amount,
    PaymentMethod? method,
    String? reference,
    String? notes,
    DateTime? paidAt,
  }) {
    return Payment(
      id: id,
      customerId: customerId ?? this.customerId,
      loadId: loadId ?? this.loadId,
      receiptNumber: receiptNumber ?? this.receiptNumber,
      loadChallanNumber: loadChallanNumber ?? this.loadChallanNumber,
      amount: amount ?? this.amount,
      method: method ?? this.method,
      reference: reference ?? this.reference,
      notes: notes ?? this.notes,
      paidAt: paidAt ?? this.paidAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'customerId': customerId,
    'loadId': loadId,
    'receiptNumber': receiptNumber,
    'amount': amount,
    'method': method.name,
    'reference': reference,
    'notes': notes,
    'paidAt': paidAt.toIso8601String(),
  };

  factory Payment.fromJson(Map<String, dynamic> json) => Payment(
    id: json['id'] as String,
    customerId: json['customerId'] as String,
    loadId: json['loadId'] as String? ?? '',
    receiptNumber: json['receiptNumber'] as String? ?? '',
    loadChallanNumber: json['loadChallanNumber'] as String? ?? '',
    amount: (json['amount'] as num).toDouble(),
    method: PaymentMethod.fromName(json['method'] as String?),
    reference: json['reference'] as String? ?? '',
    notes: json['notes'] as String? ?? '',
    paidAt:
        DateTime.tryParse(json['paidAt'] as String? ?? '') ?? DateTime.now(),
  );
}

/// Short method names for tight spaces: the payment row's chip and the
/// payment-mode buttons ("Bank" rather than "Bank Transfer").
extension PaymentMethodShortLabel on PaymentMethod {
  String get shortLabel => switch (this) {
    PaymentMethod.bank => 'Bank',
    _ => label,
  };
}

/// Methods that represent money actually received. Credit is a load state, not
/// a payment mode, so forms and filters must not offer it.
const receivedPaymentMethods = [
  PaymentMethod.cash,
  PaymentMethod.upi,
  PaymentMethod.bank,
  PaymentMethod.cheque,
];
