import '../../../core/enums/enums.dart';

/// A sellable quarry product / quality.
///
/// Measurement unit and default rate are configurable per product so the
/// system matches the quarry's real operation (see product plan §6).
class Product {
  final String id;
  final String name;
  final MeasurementUnit unit;
  final double defaultRate;
  final bool active;
  final DateTime createdAt;

  const Product({
    required this.id,
    required this.name,
    required this.unit,
    required this.defaultRate,
    this.active = true,
    required this.createdAt,
  });

  Product copyWith({
    String? name,
    MeasurementUnit? unit,
    double? defaultRate,
    bool? active,
  }) {
    return Product(
      id: id,
      name: name ?? this.name,
      unit: unit ?? this.unit,
      defaultRate: defaultRate ?? this.defaultRate,
      active: active ?? this.active,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'unit': unit.name,
    'defaultRate': defaultRate,
    'active': active,
    'createdAt': createdAt.toIso8601String(),
  };

  factory Product.fromJson(Map<String, dynamic> json) => Product(
    id: json['id'] as String,
    name: json['name'] as String,
    unit: MeasurementUnit.fromName(json['unit'] as String?),
    defaultRate: (json['defaultRate'] as num).toDouble(),
    active: json['active'] as bool? ?? true,
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
  );
}
