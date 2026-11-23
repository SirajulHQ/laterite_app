import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/features/customers/model/customer.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/loading/model/load_entry.dart';
import 'package:laterite_app/features/payments/model/payment.dart';
import 'package:laterite_app/features/products/model/product.dart';
import 'package:laterite_app/features/trucks/model/truck.dart';

/// Shared seeding for the screens that read per-truck and per-customer data.
///
/// Masters: product `p1`, customer `c1` (Alpha Traders), trucks `t1`
/// (KL-01-AA-1111) and `t2` (KL-02-BB-2222).
Future<void> seedMasters(QuarryRepository repo) async {
  await repo.saveProduct(
    Product(
      id: 'p1',
      name: 'Laterite',
      unit: MeasurementUnit.truckLoad,
      defaultRate: 100,
      createdAt: DateTime(2026, 1, 1),
    ),
  );
  await repo.saveCustomer(
    Customer(id: 'c1', name: 'Alpha Traders', createdAt: DateTime(2026, 1, 1)),
  );
  await repo.saveTruck(
    Truck(id: 't1', number: 'KL-01-AA-1111', createdAt: DateTime(2026, 1, 1)),
  );
  await repo.saveTruck(
    Truck(id: 't2', number: 'KL-02-BB-2222', createdAt: DateTime(2026, 1, 1)),
  );
}

/// Loads for [truckId], oldest first: load `i` is worth `1000 + i` and was
/// loaded `i` hours after the previous one, so a higher amount is always a
/// newer load and the amounts are unique and easy to read off the screen.
/// Returns the created loads in that same oldest-first order.
Future<List<LoadEntry>> seedTruckLoads(
  QuarryRepository repo, {
  String truckId = 't1',
  int count = 3,
  double base = 1000,
  String customerId = 'c1',
  DateTime? start,
}) async {
  final from = start ?? DateTime(2026, 4, 1);
  final loads = <LoadEntry>[];
  for (var i = 0; i < count; i++) {
    loads.add(
      await repo.createLoad(
        customerId: customerId,
        truckId: truckId,
        productId: 'p1',
        driverName: '',
        driverPhone: '',
        quantity: 1,
        unit: 'truckLoad',
        rate: base + i,
        totalAmount: base + i,
        paymentStatus: PaymentStatus.credit,
        paymentMethod: PaymentMethod.cash,
        paidAmount: 0,
        loadedAt: from.add(Duration(hours: i)),
      ),
    );
  }
  return loads;
}

/// [count] payments from [customerId], each of 10.
Future<void> seedPayments(
  QuarryRepository repo, {
  String customerId = 'c1',
  int count = 1,
}) async {
  for (var i = 0; i < count; i++) {
    await repo.recordPayment(
      Payment(
        id: 'seed-pay-$customerId-$i',
        customerId: customerId,
        amount: 10,
        method: PaymentMethod.upi,
        paidAt: DateTime(2026, 4, 1).add(Duration(hours: i)),
      ),
    );
  }
}
