import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/features/customers/model/customer.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/loading/model/load_entry.dart';
import 'package:quarry_manager/features/payments/model/payment.dart';
import 'package:quarry_manager/features/products/model/product.dart';
import 'package:quarry_manager/features/trucks/model/truck.dart';

/// Seeds product `p1`, customer `c1`, and trucks `t1` and `t2`.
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

/// Creates [count] sequential loads for [truckId], returned oldest first.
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

/// [count] load-linked payments from [customerId], each of 10.
Future<void> seedPayments(
  QuarryRepository repo, {
  String customerId = 'c1',
  int count = 1,
}) async {
  if (count == 0) return;
  var loads = await repo.fetchLoadsPage(
    offset: 0,
    limit: 1,
    customerId: customerId,
  );
  if (loads.isEmpty) {
    await seedTruckLoads(
      repo,
      customerId: customerId,
      count: 1,
      base: 1000 + count * 10,
    );
    loads = await repo.fetchLoadsPage(
      offset: 0,
      limit: 1,
      customerId: customerId,
    );
  }
  final loadId = loads.first.id;
  for (var i = 0; i < count; i++) {
    await repo.recordPayment(
      Payment(
        id: 'seed-pay-$customerId-$i',
        customerId: customerId,
        loadId: loadId,
        amount: 10,
        method: PaymentMethod.upi,
        paidAt: DateTime(2026, 4, 1).add(Duration(hours: i)),
      ),
    );
  }
}
