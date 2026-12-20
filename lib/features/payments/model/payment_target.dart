import '../../loading/model/load_entry.dart';

/// The unpaid load/challan a received payment settles.
///
/// Since migration 0049 every payment must target exactly one load. There is
/// no on-account or advance target.
class PaymentTarget {
  const PaymentTarget.forLoad(this.load);

  final LoadEntry load;

  String get loadId => load.id;
  double get remaining =>
      (load.totalAmount - load.paidAmount).clamp(0, double.infinity).toDouble();
}
