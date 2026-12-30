import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/features/loading/model/load_entry.dart';

void main() {
  test('toJson round-trips ordered labour assignments and dispatcher name', () {
    final original = LoadEntry(
      id: 'load-1',
      customerId: 'customer-1',
      truckId: 'truck-1',
      productId: 'product-1',
      driverName: 'Ravi',
      driverPhone: '9876543210',
      quantity: 2.5,
      unit: 'tonnes',
      rate: 900,
      totalAmount: 2250,
      paymentStatus: PaymentStatus.partial,
      paymentMethod: PaymentMethod.upi,
      paidAmount: 500,
      notes: 'Morning load',
      loadedAt: DateTime(2026, 4, 2, 9, 30),
      challanNumber: 'LQ-2026-0001',
      productName: 'Laterite',
      labourAssignments: const [
        LoadLabourAssignment(id: 'labour-2', name: 'Bina'),
        LoadLabourAssignment(id: 'labour-1', name: 'Asha'),
      ],
      dispatcherName: 'Supervisor Dev',
    );

    final json = original.toJson();
    expect(json['labourAssignments'], [
      {'id': 'labour-2', 'name': 'Bina'},
      {'id': 'labour-1', 'name': 'Asha'},
    ]);
    expect(json['dispatcherName'], 'Supervisor Dev');

    final restored = LoadEntry.fromJson(json);
    expect(restored.toJson(), json);
  });
}
