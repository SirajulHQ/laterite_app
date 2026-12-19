import '../../../core/enums/enums.dart';

/// What kind of material a product is. Descriptive only: it groups products
/// on the form and in search, and nothing is priced or reported by it.
///
/// The enum names are what the database stores (migration 0044 checks them).
enum ProductCategory {
  lateriteStone('Laterite Stone'),
  crushedAggregate('Crushed Aggregate'),
  sandDust('Sand / Dust'),
  ballast('Metal / Ballast'),
  boulders('Boulders'),
  other('Other');

  const ProductCategory(this.label);

  final String label;

  /// The category stored as [name], or null when it is unset or unknown (for
  /// example a value written by a newer app build).
  static ProductCategory? tryParse(String? name) {
    for (final c in values) {
      if (c.name == name) return c;
    }
    return null;
  }
}

/// A sellable quarry product / quality.
class Product {
  final String id;
  final String name;
  final MeasurementUnit unit;
  final double defaultRate;
  final bool active;

  /// Null when no category has been chosen (every product saved before 0044).
  final ProductCategory? category;
  final DateTime createdAt;

  const Product({
    required this.id,
    required this.name,
    required this.unit,
    required this.defaultRate,
    this.active = true,
    this.category,
    required this.createdAt,
  });

  /// [clearCategory] sets [category] back to null, which a null [category]
  /// argument cannot express.
  Product copyWith({
    String? name,
    MeasurementUnit? unit,
    double? defaultRate,
    bool? active,
    ProductCategory? category,
    bool clearCategory = false,
  }) {
    return Product(
      id: id,
      name: name ?? this.name,
      unit: unit ?? this.unit,
      defaultRate: defaultRate ?? this.defaultRate,
      active: active ?? this.active,
      category: clearCategory ? null : (category ?? this.category),
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'unit': unit.name,
    'defaultRate': defaultRate,
    'active': active,
    'category': category?.name,
    'createdAt': createdAt.toIso8601String(),
  };

  factory Product.fromJson(Map<String, dynamic> json) => Product(
    id: json['id'] as String,
    name: json['name'] as String,
    unit: MeasurementUnit.fromName(json['unit'] as String?),
    defaultRate: (json['defaultRate'] as num).toDouble(),
    active: json['active'] as bool? ?? true,
    category: ProductCategory.tryParse(json['category'] as String?),
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
  );
}
