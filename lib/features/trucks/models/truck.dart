/// A reusable truck / vehicle record.
///
/// Driver details live on the truck for convenience (most quarries assign a
/// regular driver to each truck). During loading the driver is pre-filled but
/// can be overridden on the individual load.
class Truck {
  final String id;
  final String number; // registration plate
  final String ownerName;
  final String driverName;
  final String driverPhone;
  final String truckType;
  final double capacity; // optional rated capacity
  final DateTime createdAt;

  const Truck({
    required this.id,
    required this.number,
    this.ownerName = '',
    this.driverName = '',
    this.driverPhone = '',
    this.truckType = '',
    this.capacity = 0,
    required this.createdAt,
  });

  Truck copyWith({
    String? number,
    String? ownerName,
    String? driverName,
    String? driverPhone,
    String? truckType,
    double? capacity,
  }) {
    return Truck(
      id: id,
      number: number ?? this.number,
      ownerName: ownerName ?? this.ownerName,
      driverName: driverName ?? this.driverName,
      driverPhone: driverPhone ?? this.driverPhone,
      truckType: truckType ?? this.truckType,
      capacity: capacity ?? this.capacity,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'number': number,
    'ownerName': ownerName,
    'driverName': driverName,
    'driverPhone': driverPhone,
    'truckType': truckType,
    'capacity': capacity,
    'createdAt': createdAt.toIso8601String(),
  };

  factory Truck.fromJson(Map<String, dynamic> json) => Truck(
    id: json['id'] as String,
    number: json['number'] as String,
    ownerName: json['ownerName'] as String? ?? '',
    driverName: json['driverName'] as String? ?? '',
    driverPhone: json['driverPhone'] as String? ?? '',
    truckType: json['truckType'] as String? ?? '',
    capacity: (json['capacity'] as num?)?.toDouble() ?? 0,
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
  );
}
