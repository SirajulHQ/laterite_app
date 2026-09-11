import '../../../core/enums/enums.dart';

/// Money received against a customer balance or a specific load/sale.
class Payment {
  final String id;
  final String customerId;

  /// Optional – links to a specific [LoadEntry]. Empty string = general
  /// balance payment against the customer.
  final String loadId;

  final double amount;
  final PaymentMethod method;
  final String reference; // cheque no, UPI ref, bank ref, etc.
  final String notes;
  final DateTime paidAt;

  const Payment({
    required this.id,
    required this.customerId,
    this.loadId = '',
    required this.amount,
    required this.method,
    this.reference = '',
    this.notes = '',
    required this.paidAt,
  });

  Payment copyWith({
    String? customerId,
    String? loadId,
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
    amount: (json['amount'] as num).toDouble(),
    method: PaymentMethod.fromName(json['method'] as String?),
    reference: json['reference'] as String? ?? '',
    notes: json['notes'] as String? ?? '',
    paidAt:
        DateTime.tryParse(json['paidAt'] as String? ?? '') ?? DateTime.now(),
  );
}
