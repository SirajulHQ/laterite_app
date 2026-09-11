// Domain enums for the quarry management app.
//
// The product plan is explicit that measurement must NOT be hard-coded, so
// MeasurementUnit is a configurable list attached to each product rather than
// being baked into the transaction logic.

/// How a product's quantity is measured / sold.
enum MeasurementUnit {
  pieces('Pieces', 'pcs'),
  truckLoad('Truck Load', 'load'),
  cubicFeet('Cubic Feet', 'cu ft'),
  cubicMetre('Cubic Metre', 'cu m'),
  tonnes('Tonnes', 't');

  const MeasurementUnit(this.label, this.shortLabel);

  final String label;
  final String shortLabel;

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
