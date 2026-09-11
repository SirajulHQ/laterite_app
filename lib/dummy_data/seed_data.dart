import '../core/enums/enums.dart';
import '../features/customers/models/customer.dart';
import '../features/products/models/product.dart';
import '../features/trucks/models/truck.dart';

/// A single sample load definition, resolved against seeded entities by index.
class SeedLoad {
  const SeedLoad({
    required this.customerIndex,
    required this.truckIndex,
    required this.productIndex,
    required this.quantity,
    required this.paymentStatus,
    required this.paymentMethod,
    required this.paidFull,
  });

  final int customerIndex;
  final int truckIndex;
  final int productIndex;
  final double quantity;
  final PaymentStatus paymentStatus;
  final PaymentMethod paymentMethod;

  /// When true, [paidAmount] equals the total; otherwise 0.
  final bool paidFull;
}

/// First-run demo data for the quarry app. Kept out of the repository so the
/// seed content is easy to find and edit.
class SeedData {
  const SeedData._();

  static List<Product> products(String Function() id, DateTime now) => [
    Product(
      id: id(),
      name: '1st Quality Laterite Stone',
      unit: MeasurementUnit.pieces,
      defaultRate: 22,
      createdAt: now,
    ),
    Product(
      id: id(),
      name: '2nd Quality Laterite Stone',
      unit: MeasurementUnit.pieces,
      defaultRate: 16,
      createdAt: now,
    ),
    Product(
      id: id(),
      name: 'Laterite Rubble',
      unit: MeasurementUnit.truckLoad,
      defaultRate: 4500,
      createdAt: now,
    ),
  ];

  static List<Customer> customers(String Function() id, DateTime now) => [
    Customer(
      id: id(),
      name: 'Raghavan Builders',
      phone: '9847012345',
      address: 'Kannur',
      company: 'Raghavan Constructions',
      createdAt: now,
    ),
    Customer(
      id: id(),
      name: 'Suresh Kumar',
      phone: '9846098765',
      address: 'Thalassery',
      openingBalance: 12000,
      createdAt: now,
    ),
  ];

  static List<Truck> trucks(String Function() id, DateTime now) => [
    Truck(
      id: id(),
      number: 'KL-13-AB-4521',
      ownerName: 'Own Fleet',
      driverName: 'Ramesh',
      driverPhone: '9847511111',
      truckType: 'Tipper',
      capacity: 10,
      createdAt: now,
    ),
    Truck(
      id: id(),
      number: 'KL-58-C-7788',
      driverName: 'Anil',
      driverPhone: '9847522222',
      truckType: 'Tipper',
      capacity: 12,
      createdAt: now,
    ),
  ];

  /// Sample loads for today so the dashboard is not empty on first launch.
  static const List<SeedLoad> loads = [
    SeedLoad(
      customerIndex: 0,
      truckIndex: 0,
      productIndex: 0,
      quantity: 300,
      paymentStatus: PaymentStatus.paid,
      paymentMethod: PaymentMethod.cash,
      paidFull: true,
    ),
    SeedLoad(
      customerIndex: 1,
      truckIndex: 1,
      productIndex: 2,
      quantity: 1,
      paymentStatus: PaymentStatus.credit,
      paymentMethod: PaymentMethod.credit,
      paidFull: false,
    ),
  ];
}
