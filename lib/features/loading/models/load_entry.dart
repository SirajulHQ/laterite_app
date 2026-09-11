import '../../../core/enums/enums.dart';

/// Central operational record: a single truck loading event at the quarry.
///
/// Design principles (from product plan):
/// * A truck is NOT a sale – one truck can make many trips.
/// * The actual [rate] used at the time of sale is stored here so future
///   price changes do NOT alter historical records.
/// * [paymentStatus] tracks whether payment was collected at the time of
///   loading; actual money received is tracked separately via [Payment].
class LoadEntry {
  final String id;
  final String customerId;
  final String truckId;
  final String productId;

  /// Driver name at time of this load (may differ from the truck's default
  /// driver).
  final String driverName;
  final String driverPhone;

  final double quantity;

  /// Unit recorded at the time of loading (denormalized from product so it
  /// is frozen on the transaction).
  final String unit;

  /// Actual rate applied for this load (historical rate — frozen).
  final double rate;

  /// quantity × rate (or manually entered load price).
  final double totalAmount;

  final PaymentStatus paymentStatus;
  final PaymentMethod paymentMethod;

  /// Amount paid at time of loading (≤ totalAmount).
  final double paidAmount;

  final String notes;
  final DateTime loadedAt;

  /// Auto-generated delivery challan / document number.
  final String challanNumber;

  const LoadEntry({
    required this.id,
    required this.customerId,
    required this.truckId,
    required this.productId,
    this.driverName = '',
    this.driverPhone = '',
    required this.quantity,
    required this.unit,
    required this.rate,
    required this.totalAmount,
    required this.paymentStatus,
    this.paymentMethod = PaymentMethod.cash,
    this.paidAmount = 0,
    this.notes = '',
    required this.loadedAt,
    this.challanNumber = '',
  });

  LoadEntry copyWith({
    String? customerId,
    String? truckId,
    String? productId,
    String? driverName,
    String? driverPhone,
    double? quantity,
    String? unit,
    double? rate,
    double? totalAmount,
    PaymentStatus? paymentStatus,
    PaymentMethod? paymentMethod,
    double? paidAmount,
    String? notes,
    DateTime? loadedAt,
    String? challanNumber,
  }) {
    return LoadEntry(
      id: id,
      customerId: customerId ?? this.customerId,
      truckId: truckId ?? this.truckId,
      productId: productId ?? this.productId,
      driverName: driverName ?? this.driverName,
      driverPhone: driverPhone ?? this.driverPhone,
      quantity: quantity ?? this.quantity,
      unit: unit ?? this.unit,
      rate: rate ?? this.rate,
      totalAmount: totalAmount ?? this.totalAmount,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      paidAmount: paidAmount ?? this.paidAmount,
      notes: notes ?? this.notes,
      loadedAt: loadedAt ?? this.loadedAt,
      challanNumber: challanNumber ?? this.challanNumber,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'customerId': customerId,
    'truckId': truckId,
    'productId': productId,
    'driverName': driverName,
    'driverPhone': driverPhone,
    'quantity': quantity,
    'unit': unit,
    'rate': rate,
    'totalAmount': totalAmount,
    'paymentStatus': paymentStatus.name,
    'paymentMethod': paymentMethod.name,
    'paidAmount': paidAmount,
    'notes': notes,
    'loadedAt': loadedAt.toIso8601String(),
    'challanNumber': challanNumber,
  };

  factory LoadEntry.fromJson(Map<String, dynamic> json) => LoadEntry(
    id: json['id'] as String,
    customerId: json['customerId'] as String,
    truckId: json['truckId'] as String,
    productId: json['productId'] as String,
    driverName: json['driverName'] as String? ?? '',
    driverPhone: json['driverPhone'] as String? ?? '',
    quantity: (json['quantity'] as num).toDouble(),
    unit: json['unit'] as String? ?? 'truckLoad',
    rate: (json['rate'] as num).toDouble(),
    totalAmount: (json['totalAmount'] as num).toDouble(),
    paymentStatus: PaymentStatus.fromName(json['paymentStatus'] as String?),
    paymentMethod: PaymentMethod.fromName(json['paymentMethod'] as String?),
    paidAmount: (json['paidAmount'] as num?)?.toDouble() ?? 0,
    notes: json['notes'] as String? ?? '',
    loadedAt:
        DateTime.tryParse(json['loadedAt'] as String? ?? '') ?? DateTime.now(),
    challanNumber: json['challanNumber'] as String? ?? '',
  );
}
