/// A buyer / customer profile.
///
/// [openingBalance] is what the customer already owed when first added. The
/// running outstanding balance is derived at runtime from loads + payments,
/// not stored here, so history stays consistent (see product plan §4).
class Customer {
  final String id;
  final String name;
  final String phone;
  final String address;
  final String company;
  final String gstNumber;
  final double openingBalance;
  final DateTime createdAt;

  const Customer({
    required this.id,
    required this.name,
    this.phone = '',
    this.address = '',
    this.company = '',
    this.gstNumber = '',
    this.openingBalance = 0,
    required this.createdAt,
  });

  Customer copyWith({
    String? name,
    String? phone,
    String? address,
    String? company,
    String? gstNumber,
    double? openingBalance,
  }) {
    return Customer(
      id: id,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      address: address ?? this.address,
      company: company ?? this.company,
      gstNumber: gstNumber ?? this.gstNumber,
      openingBalance: openingBalance ?? this.openingBalance,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'phone': phone,
    'address': address,
    'company': company,
    'gstNumber': gstNumber,
    'openingBalance': openingBalance,
    'createdAt': createdAt.toIso8601String(),
  };

  factory Customer.fromJson(Map<String, dynamic> json) => Customer(
    id: json['id'] as String,
    name: json['name'] as String,
    phone: json['phone'] as String? ?? '',
    address: json['address'] as String? ?? '',
    company: json['company'] as String? ?? '',
    gstNumber: json['gstNumber'] as String? ?? '',
    openingBalance: (json['openingBalance'] as num?)?.toDouble() ?? 0,
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
  );
}
