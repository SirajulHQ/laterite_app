import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/expenses/model/expense.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/core/enums/enums.dart';

import 'fake_data_source.dart';

/// Pumps a home screen with an "open" button that pushes [page], the way a
/// list pushes a detail screen, so the page can pop itself (after a delete)
/// and "Back" has somewhere to go. Taps the button and waits for the route
/// transition, but NOT for everything to settle (the challan preview never
/// does).
Future<void> pumpOpened(
  WidgetTester tester,
  QuarryRepository repo,
  Widget page, {
  AppRole role = AppRole.superuser,
}) async {
  await tester.pumpWidget(
    wrapWithScopes(
      repository: repo,
      role: role,
      child: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => page),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// A load row as the data source stores it (camelCase), for writing a load
/// straight to the data source without telling the repository: the server has
/// it, the repository's memory does not.
Map<String, dynamic> dataSourceLoad(
  String id, {
  String customerId = 'c1',
  String truckId = 't1',
  double total = 750,
  String notes = '',
  DateTime? at,
}) => {
  'id': id,
  'customerId': customerId,
  'truckId': truckId,
  'productId': 'p1',
  'driverName': '',
  'driverPhone': '',
  'quantity': 1,
  'unit': 'truckLoad',
  'rate': total,
  'totalAmount': total,
  'paymentStatus': PaymentStatus.credit.name,
  'paymentMethod': PaymentMethod.credit.name,
  'paidAmount': 0,
  'notes': notes,
  'loadedAt': (at ?? DateTime(2026, 4, 1, 9)).toIso8601String(),
};

/// An expense row as the data source stores it.
Map<String, dynamic> dataSourceExpense(
  String id, {
  String title = 'Diesel - 40L',
  double amount = 750,
}) => Expense(
  id: id,
  category: ExpenseCategory.fuel,
  title: title,
  amount: amount,
  spentAt: DateTime(2026, 4, 1),
  createdAt: DateTime(2026, 4, 1),
).toJson();
