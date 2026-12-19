/// How a product's quantity is measured / sold.
enum MeasurementUnit {
  pieces('Pieces', 'pcs', 'piece', 'pieces'),
  truckLoad('Truck Load', 'load', 'load', 'loads'),
  cubicFeet('Cubic Feet', 'cu ft', 'cu ft', 'cu ft'),
  cubicMetre('Cubic Metre', 'cu m', 'cu m', 'cu m'),
  tonnes('Tonnes', 't', 'tonne', 'tonnes');

  const MeasurementUnit(
    this.label,
    this.shortLabel,
    this.singular,
    this.plural,
  );

  final String label;
  final String shortLabel;

  /// Lower-case word for one unit, as in "₹900 / tonne".
  final String singular;

  /// Lower-case word for a quantity other than one, as in "420 tonnes".
  final String plural;

  /// [singular] for exactly one unit, otherwise [plural].
  String noun(num quantity) => quantity == 1 ? singular : plural;

  static MeasurementUnit fromName(String? name) {
    return MeasurementUnit.values.firstWhere(
      (u) => u.name == name,
      orElse: () => MeasurementUnit.truckLoad,
    );
  }
}

/// Payment status of a load / sale.
enum PaymentStatus {
  paid('Paid'),
  partial('Partial'),
  credit('Credit');

  const PaymentStatus(this.label);

  final String label;

  static PaymentStatus fromName(String? name) {
    return PaymentStatus.values.firstWhere(
      (s) => s.name == name,
      orElse: () => PaymentStatus.credit,
    );
  }
}

/// Method used to receive money.
enum PaymentMethod {
  cash('Cash'),
  upi('UPI'),
  bank('Bank Transfer'),
  cheque('Cheque'),
  credit('Credit');

  const PaymentMethod(this.label);

  final String label;

  static PaymentMethod fromName(String? name) {
    return PaymentMethod.values.firstWhere(
      (m) => m.name == name,
      orElse: () => PaymentMethod.cash,
    );
  }
}
