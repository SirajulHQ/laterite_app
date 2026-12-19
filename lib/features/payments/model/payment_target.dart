import '../../loading/model/load_entry.dart';

/// Where a received payment is allocated.
///
/// [load] set means the money belongs to that challan and will update only its
/// payment status. Null means an explicit on-account/advance payment; it lowers
/// the customer balance but does not mark any load paid.
class PaymentTarget {
  const PaymentTarget._(this.load);

  const PaymentTarget.forLoad(LoadEntry load) : this._(load);
  const PaymentTarget.onAccount() : this._(null);

  final LoadEntry? load;

  bool get isOnAccount => load == null;
  String get loadId => load?.id ?? '';
  double get remaining => load == null
      ? 0
      : (load!.totalAmount - load!.paidAmount)
            .clamp(0, double.infinity)
            .toDouble();
}
