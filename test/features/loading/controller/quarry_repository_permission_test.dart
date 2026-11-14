import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/features/auth/model/permissions.dart';
import 'package:laterite_app/features/customers/model/customer.dart';
import 'package:laterite_app/features/expenses/model/expense.dart';
import 'package:laterite_app/features/labour/model/labour.dart';
import 'package:laterite_app/features/loading/model/load_entry.dart';
import 'package:laterite_app/features/payments/model/payment.dart';
import 'package:laterite_app/features/products/model/product.dart';
import 'package:laterite_app/features/trucks/model/truck.dart';

import '../../../helpers/fake_data_source.dart';

void main() {
  final now = DateTime(2025, 1, 1);

  Product product() => Product(
    id: 'p1',
    name: 'Stone',
    unit: MeasurementUnit.truckLoad,
    defaultRate: 100,
    createdAt: now,
  );
  Customer customer() => Customer(id: 'c1', name: 'Cust', createdAt: now);
  Truck truck() => Truck(id: 't1', number: 'KL-01', createdAt: now);
  LoadEntry load() => LoadEntry(
    id: 'l1',
    customerId: 'c1',
    truckId: 't1',
    productId: 'p1',
    quantity: 1,
    unit: 'truckLoad',
    rate: 100,
    totalAmount: 100,
    paymentStatus: PaymentStatus.credit,
    loadedAt: now,
  );
  Payment payment() => Payment(
    id: 'pay1',
    customerId: 'c1',
    amount: 100,
    method: PaymentMethod.cash,
    paidAt: now,
  );
  Expense expense() => Expense(
    id: 'e1',
    category: ExpenseCategory.padhaar,
    spentAt: now,
    createdAt: now,
    quantity: 5,
    rate: 200,
  );
  Labour labour() => Labour(id: 'lab1', name: 'Worker', createdAt: now);
  SalaryPayment salaryPayment() =>
      SalaryPayment(id: 'sp1', amount: 100, paidAt: now);

  group('a read-only repository (canWrite: false)', () {
    test('every mutation throws PermissionDenied', () async {
      final repo = await buildTestRepository(canWrite: false);

      final attempts = <String, Future<void> Function()>{
        'saveProduct': () => repo.saveProduct(product()),
        'deleteProduct': () => repo.deleteProduct('p1'),
        'saveCustomer': () => repo.saveCustomer(customer()),
        'deleteCustomer': () => repo.deleteCustomer('c1'),
        'saveTruck': () => repo.saveTruck(truck()),
        'deleteTruck': () => repo.deleteTruck('t1'),
        'createLoad': () => repo.createLoad(
          customerId: 'c1',
          truckId: 't1',
          productId: 'p1',
          driverName: '',
          driverPhone: '',
          quantity: 1,
          unit: 'truckLoad',
          rate: 100,
          totalAmount: 100,
          paymentStatus: PaymentStatus.credit,
          paymentMethod: PaymentMethod.cash,
          paidAmount: 0,
        ),
        'updateLoad': () => repo.updateLoad(load()),
        'deleteLoad': () => repo.deleteLoad('l1'),
        'recordPayment': () => repo.recordPayment(payment()),
        'deletePayment': () => repo.deletePayment('pay1'),
        'saveExpense': () => repo.saveExpense(expense()),
        'deleteExpense': () => repo.deleteExpense('e1'),
        'saveLabour': () => repo.saveLabour(labour()),
        'deleteLabour': () => repo.deleteLabour('lab1'),
        'recordLabourPayment': () =>
            repo.recordLabourPayment('lab1', salaryPayment()),
        'deleteLabourPayment': () => repo.deleteLabourPayment('lab1', 'sp1'),
      };

      for (final entry in attempts.entries) {
        await expectLater(
          entry.value(),
          throwsA(isA<PermissionDenied>()),
          reason: '${entry.key} should be blocked for a read-only session',
        );
      }
    });
  });

  group('a write-enabled repository (canWrite: true)', () {
    test('saveCustomer and deleteCustomer succeed', () async {
      final repo = await buildTestRepository(canWrite: true);

      await repo.saveCustomer(customer());
      expect(repo.customerById('c1'), isNotNull);

      await repo.deleteCustomer('c1');
      expect(repo.customerById('c1'), isNull);
    });

    test('saveProduct succeeds', () async {
      final repo = await buildTestRepository(canWrite: true);
      await repo.saveProduct(product());
      expect(repo.productById('p1'), isNotNull);
    });
  });

  test('canWrite defaults to false (fail closed) when not specified', () async {
    // buildTestRepository's own `canWrite` parameter defaults to false too,
    // but it is passed through explicitly to QuarryRepository's constructor
    // either way — this exercises that a repository built with no explicit
    // value at all (mirroring a caller that forgets to pass one) still
    // blocks writes rather than silently allowing them.
    final repo = await buildTestRepository();
    expect(repo.canWrite, isFalse);
    await expectLater(
      repo.saveCustomer(customer()),
      throwsA(isA<PermissionDenied>()),
    );
  });
}
