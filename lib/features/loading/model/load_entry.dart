import '../../../core/enums/enums.dart';

class LoadLabourAssignment {
  const LoadLabourAssignment({required this.id, required this.name});

  final String id;
  final String name;

  Map<String, dynamic> toJson() => {'id': id, 'name': name};

  factory LoadLabourAssignment.fromJson(Map<String, dynamic> json) =>
      LoadLabourAssignment(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
      );
}

/// A single truck loading event at the quarry.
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

  /// The product's name when this load was created (`loads.product_name`).
  /// Frozen like [unit] and [rate]: a renamed or soft-deleted product never
  /// changes what an old load shows. Always set by the server; empty only for
  /// a row built without it.
  final String productName;

  /// Frozen labour names paired with their assignment IDs.
  final List<LoadLabourAssignment> labourAssignments;

  /// Profile name of the user who created the load, frozen at creation.
  final String dispatcherName;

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
    this.productName = '',
    this.labourAssignments = const [],
    this.dispatcherName = '',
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
    List<LoadLabourAssignment>? labourAssignments,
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
      // Not a copyWith parameter: the name is frozen at creation.
      productName: productName,
      labourAssignments: labourAssignments ?? this.labourAssignments,
      dispatcherName: dispatcherName,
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
    'productName': productName,
    'labourAssignments': labourAssignments
        .map((item) => item.toJson())
        .toList(),
    'dispatcherName': dispatcherName,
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
    productName: json['productName'] as String? ?? '',
    labourAssignments: (json['labourAssignments'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map(
          (item) =>
              LoadLabourAssignment.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList(growable: false),
    dispatcherName: json['dispatcherName'] as String? ?? '',
  );
}
