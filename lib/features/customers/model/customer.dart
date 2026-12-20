/// A buyer / customer profile.
class Customer {
  final String id;
  final String name;
  final String phone;
  final String address;
  final String company;
  final String gstNumber;

  /// Compatibility field for rows/exports created before migration 0049.
  /// Opening balances are retired; new and saved customers always use 0.
  @Deprecated('Customer debt now comes only from loads')
  final double openingBalance;

  /// The most this customer may owe, in rupees. Null means no limit.
  final double? creditLimit;

  /// Free-text notes, such as payment terms.
  final String notes;

  final DateTime createdAt;

  const Customer({
    required this.id,
    required this.name,
    this.phone = '',
    this.address = '',
    this.company = '',
    this.gstNumber = '',
    this.openingBalance = 0,
    this.creditLimit,
    this.notes = '',
    required this.createdAt,
  });

  /// Pass [clearCreditLimit] to remove the limit; a null [creditLimit] alone
  /// keeps the current one.
  Customer copyWith({
    String? name,
    String? phone,
    String? address,
    String? company,
    String? gstNumber,
    double? openingBalance,
    double? creditLimit,
    bool clearCreditLimit = false,
    String? notes,
  }) {
    return Customer(
      id: id,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      address: address ?? this.address,
      company: company ?? this.company,
      gstNumber: gstNumber ?? this.gstNumber,
      openingBalance: openingBalance ?? this.openingBalance,
      creditLimit: clearCreditLimit ? null : (creditLimit ?? this.creditLimit),
      notes: notes ?? this.notes,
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
    'creditLimit': creditLimit,
    'notes': notes,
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
    creditLimit: (json['creditLimit'] as num?)?.toDouble(),
    notes: json['notes'] as String? ?? '',
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
  );
}
