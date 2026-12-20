/// Whether a truck is working or in for service. Descriptive only: a truck in
/// service can still be chosen on a load.
///
/// The enum names are what the database stores (migration 0046 checks them).
enum TruckStatus {
  active('Active'),
  service('Service');

  const TruckStatus(this.label);

  final String label;

  /// The status stored as [name]; anything unknown or missing reads as
  /// [active], which is what every truck saved before 0046 is.
  static TruckStatus fromName(String? name) {
    for (final s in values) {
      if (s.name == name) return s;
    }
    return TruckStatus.active;
  }
}

/// A reusable truck / vehicle record.
class Truck {
  final String id;
  final String number; // registration plate
  final String ownerName;
  final String driverName;
  final String driverPhone;
  final String truckType;
  final double capacity; // optional rated capacity, in tons
  final TruckStatus status;
  final DateTime createdAt;

  const Truck({
    required this.id,
    required this.number,
    this.ownerName = '',
    this.driverName = '',
    this.driverPhone = '',
    this.truckType = '',
    this.capacity = 0,
    this.status = TruckStatus.active,
    required this.createdAt,
  });

  Truck copyWith({
    String? number,
    String? ownerName,
    String? driverName,
    String? driverPhone,
    String? truckType,
    double? capacity,
    TruckStatus? status,
  }) {
    return Truck(
      id: id,
      number: number ?? this.number,
      ownerName: ownerName ?? this.ownerName,
      driverName: driverName ?? this.driverName,
      driverPhone: driverPhone ?? this.driverPhone,
      truckType: truckType ?? this.truckType,
      capacity: capacity ?? this.capacity,
      status: status ?? this.status,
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
    'status': status.name,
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
    status: TruckStatus.fromName(json['status'] as String?),
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
  );
}
