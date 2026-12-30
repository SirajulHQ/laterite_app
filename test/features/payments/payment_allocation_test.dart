import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/formatters.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/loading/model/load_entry.dart';
import 'package:quarry_manager/features/payments/model/payment.dart';
import 'package:quarry_manager/features/payments/view/payment_form_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/load_seed.dart';

/// Explicit payment allocation: every payment names one unpaid challan and
/// updates that load. On-account / advance payments were removed in 0049.
void main() {
  Future<QuarryRepository> seeded() async {
    final repo = await buildTestRepository(canWrite: true);
    await seedMasters(repo);
    return repo;
  }

  Future<LoadEntry> addLoad(
    QuarryRepository repo,
    String id,
    double amount,
    DateTime at,
  ) => repo.createLoad(
    customerId: 'c1',
    truckId: 't1',
    productId: 'p1',
    driverName: '',
    driverPhone: '',
    quantity: 1,
    unit: 'truckLoad',
    rate: amount,
    totalAmount: amount,
    paymentStatus: PaymentStatus.credit,
    paymentMethod: PaymentMethod.cash,
    paidAmount: 0,
    loadedAt: at,
  );

  Future<void> pumpForm(
    WidgetTester tester,
    QuarryRepository repo, {
    String? customerId = 'c1',
    String loadId = '',
    double? suggestedAmount,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.superuser,
        child: PaymentFormPage(
          customerId: customerId,
          loadId: loadId,
          suggestedAmount: suggestedAmount,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder amountField() => find.byKey(const ValueKey('payment-form-amount'));
  Finder targetField() => find.byKey(const ValueKey('payment-form-target'));

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('payment-form-submit')));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'one unpaid challan is selected and a partial payment updates it',
    (tester) async {
      final repo = await seeded();
      final load = await addLoad(
        repo,
        'one-load',
        1000,
        DateTime.utc(2026, 4, 1, 6, 30),
      );
      await pumpForm(tester, repo);

      expect(
        find.text('#${load.challanNumber} · Due ${Fmt.moneyExact(1000)}'),
        findsOneWidget,
      );
      expect(
        tester.widget<TextFormField>(amountField()).controller!.text,
        '1000',
      );

      await tester.enterText(amountField(), '400');
      await save(tester);

      final updated = (await repo.fetchLoad(load.id))!;
      expect(updated.paymentStatus, PaymentStatus.partial);
      expect(updated.paidAmount, 400);
      final payments = await repo.fetchLoadPaymentsPage(
        loadId: load.id,
        offset: 0,
        limit: 20,
      );
      expect(payments.single.amount, 400);
      expect(payments.single.loadId, load.id);
    },
  );

  testWidgets('paying the exact remaining amount changes Partial to Paid', (
    tester,
  ) async {
    final repo = await seeded();
    final load = await addLoad(
      repo,
      'settle-load',
      1000,
      DateTime.utc(2026, 4, 1, 6, 30),
    );
    await repo.recordPayment(_payment(repo, load.id, 400));

    await pumpForm(
      tester,
      repo,
      customerId: 'c1',
      loadId: load.id,
      suggestedAmount: 600,
    );
    expect(find.textContaining('Due ₹600'), findsOneWidget);
    await save(tester);

    final updated = (await repo.fetchLoad(load.id))!;
    expect(updated.paymentStatus, PaymentStatus.paid);
    expect(updated.paidAmount, 1000);
  });

  testWidgets('multiple challans require an explicit target; only that load '
      'changes', (tester) async {
    final repo = await seeded();
    final older = await addLoad(
      repo,
      'older-load',
      500,
      DateTime.utc(2026, 4, 1, 6, 30),
    );
    final newer = await addLoad(
      repo,
      'newer-load',
      700,
      DateTime.utc(2026, 4, 2, 6, 30),
    );
    await pumpForm(tester, repo);

    expect(find.text('Choose an unpaid challan'), findsWidgets);
    await tester.enterText(amountField(), '200');
    await save(tester);
    expect(find.text('Choose an unpaid challan'), findsWidgets);

    await tester.tap(targetField());
    await tester.pumpAndSettle();
    expect(find.text('On account / Advance'), findsNothing);
    expect(find.textContaining('#${older.challanNumber}'), findsOneWidget);
    expect(find.textContaining('#${newer.challanNumber}'), findsOneWidget);
    await tester.tap(find.textContaining('#${newer.challanNumber}'));
    await tester.pumpAndSettle();

    expect(tester.widget<TextFormField>(amountField()).controller!.text, '700');
    await tester.enterText(amountField(), '200');
    await save(tester);

    expect(
      (await repo.fetchLoad(newer.id))!.paymentStatus,
      PaymentStatus.partial,
    );
    expect(
      (await repo.fetchLoad(older.id))!.paymentStatus,
      PaymentStatus.credit,
    );
  });

  testWidgets('a load allocation cannot exceed that challan\'s remaining due', (
    tester,
  ) async {
    final repo = await seeded();
    await addLoad(repo, 'limited-load', 500, DateTime.utc(2026, 4, 1, 6, 30));
    await pumpForm(tester, repo);

    await tester.enterText(amountField(), '501');
    await save(tester);

    expect(find.text('Exceeds challan due ₹500'), findsOneWidget);
    expect(await repo.fetchPaymentsPage(offset: 0, limit: 20), isEmpty);
  });

  testWidgets('a customer with no unpaid challans cannot receive a payment', (
    tester,
  ) async {
    final repo = await seeded();
    await pumpForm(tester, repo);

    expect(find.text('Choose an unpaid challan'), findsWidgets);
    expect(find.text('No unpaid challans for this customer'), findsOneWidget);
    await tester.enterText(amountField(), '100');
    await save(tester);

    expect(find.text('Choose an unpaid challan'), findsWidgets);
    expect(await repo.fetchPaymentsPage(offset: 0, limit: 20), isEmpty);
  });
}

Payment _payment(QuarryRepository repo, String loadId, double amount) {
  return Payment(
    id: repo.newId(),
    customerId: 'c1',
    loadId: loadId,
    amount: amount,
    method: PaymentMethod.cash,
    paidAt: DateTime.utc(2026, 4, 1, 7),
  );
}
