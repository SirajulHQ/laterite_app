import 'package:quarry_manager/core/utils/quarry_time.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/formatters.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/customers/model/customer.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/payments/view/payment_form_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

/// The Record Payment form: the due banner comes from the data source, the
/// customer is chosen on the form, and saving never waits on the banner.
void main() {
  const loadingLine = 'Current Due: —';
  String loaded(double amount) => 'Current Due: ${Fmt.money(amount)}';
  const failedLine = "Couldn't load balance. Tap to retry";

  Future<(QuarryRepository, FlakyReadDataSource)> seeded() async {
    final (repo, ds) = await buildFlakyRepository();
    await repo.saveCustomer(
      Customer(
        id: 'c1',
        name: 'Alpha Traders',
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    await repo.saveCustomer(
      Customer(id: 'c2', name: 'Beta Movers', createdAt: DateTime(2026, 1, 1)),
    );
    for (final (customerId, total) in [('c1', 500.0), ('c2', 1200.0)]) {
      await repo.createLoad(
        customerId: customerId,
        truckId: 't1',
        productId: 'p1',
        driverName: '',
        driverPhone: '',
        quantity: 1,
        unit: 'truckLoad',
        rate: total,
        totalAmount: total,
        paymentStatus: PaymentStatus.credit,
        paymentMethod: PaymentMethod.cash,
        paidAmount: 0,
        loadedAt: DateTime(2026, 1, 1),
      );
    }
    return (repo, ds);
  }

  /// A home screen with a button that pushes the payment form, so the form can
  /// pop itself when it saves, as it does in the app.
  Widget openFormHome([String? customerId]) => Builder(
    builder: (context) => Scaffold(
      body: Center(
        child: ElevatedButton(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => PaymentFormPage(customerId: customerId),
            ),
          ),
          child: const Text('open form'),
        ),
      ),
    ),
  );

  Future<void> pumpApp(
    WidgetTester tester,
    QuarryRepository repo,
    Widget home,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithScopes(repository: repo, role: AppRole.superuser, child: home),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openForm(WidgetTester tester) async {
    await tester.tap(find.text('open form'));
    await tester.pump(); // route pushed
    await tester.pump(const Duration(milliseconds: 400)); // transition done
  }

  Future<void> chooseCustomer(WidgetTester tester, String name) async {
    await tester.tap(find.byKey(const ValueKey('payment-form-customer')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(name).last);
    await tester.pumpAndSettle();
  }

  Finder amountField() => find.byKey(const ValueKey('payment-form-amount'));

  group('due banner', () {
    testWidgets('shows a dash while loading, then the server balance', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      ds.balanceGate = Completer<void>();
      await pumpApp(tester, repo, openFormHome('c1'));

      await openForm(tester);
      expect(find.text(loadingLine), findsOneWidget);
      expect(find.text(failedLine), findsNothing);
      expect(find.textContaining('Current Due: ₹'), findsNothing);

      ds.balanceGate!.complete();
      await tester.pumpAndSettle();

      expect(find.text(loaded(500)), findsOneWidget);
      expect(find.text(loadingLine), findsNothing);
      expect(ds.balanceCalls, 1);
    });

    testWidgets('the number and the unpaid challans are the data source\'s', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      for (final (id, status, paid) in [
        ('owing', 'credit', 0),
        ('part', 'partial', 100),
        ('done', 'paid', 250),
      ]) {
        await ds.createLoad({
          'id': id,
          'customerId': 'c1',
          'truckId': 't1',
          'productId': 'p1',
          'driverName': '',
          'driverPhone': '',
          'quantity': 1,
          'unit': 'truckLoad',
          'rate': 250,
          'totalAmount': 250,
          'paymentStatus': status,
          'paymentMethod': 'cash',
          'paidAmount': paid,
          'notes': '',
          'loadedAt': DateTime(2026, 3, 1).toIso8601String(),
        });
      }
      await pumpApp(tester, repo, openFormHome('c1'));

      await openForm(tester);
      await tester.pumpAndSettle();

      // Existing 500 due + 3 × 250 billed − (100 + 250) collected.
      expect(find.text(loaded(900)), findsOneWidget);
      expect(find.text('3 unpaid challans'), findsOneWidget);
    });

    testWidgets('a settled customer reads green, with no unpaid challans', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await repo.saveCustomer(
        Customer(id: 'c3', name: 'Clear Co', createdAt: DateTime(2026, 1, 1)),
      );
      await pumpApp(tester, repo, openFormHome('c3'));
      await openForm(tester);
      await tester.pumpAndSettle();

      expect(find.text(loaded(0)), findsOneWidget);
      expect(find.text('No unpaid challans'), findsOneWidget);
    });

    testWidgets('a failed read says so, and a tap retries it', (tester) async {
      final (repo, ds) = await seeded();
      ds.failSummaryReads = true;
      await pumpApp(tester, repo, openFormHome('c1'));

      await openForm(tester);
      await tester.pumpAndSettle();
      expect(find.text(failedLine), findsOneWidget);
      expect(find.text(loadingLine), findsNothing);
      expect(ds.balanceCalls, 1);

      ds.failSummaryReads = false;
      await tester.tap(find.text(failedLine));
      await tester.pumpAndSettle();

      expect(find.text(loaded(500)), findsOneWidget);
      expect(find.text(failedLine), findsNothing);
      expect(ds.balanceCalls, 2, reason: 'the retry really read again');
    });

    testWidgets('a retry shows the dash again while it is in flight', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      ds.failSummaryReads = true;
      await pumpApp(tester, repo, openFormHome('c1'));
      await openForm(tester);
      await tester.pumpAndSettle();
      expect(find.text(failedLine), findsOneWidget);

      ds.failSummaryReads = false;
      ds.balanceGate = Completer<void>();
      await tester.tap(find.text(failedLine));
      await tester.pump();
      expect(find.text(loadingLine), findsOneWidget);
      expect(find.text(failedLine), findsNothing);

      ds.balanceGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text(loaded(500)), findsOneWidget);
    });

    testWidgets(
      'a customer the server has no balance for is never shown as 0',
      (tester) async {
        final (repo, _) = await seeded();
        await pumpApp(tester, repo, openFormHome('nobody'));
        await openForm(tester);
        await tester.pumpAndSettle();

        expect(find.textContaining('Current Due: ₹'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('saving', () {
    testWidgets('saving works while the balance is still loading', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      ds.balanceGate = Completer<void>();
      await pumpApp(tester, repo, openFormHome('c1'));
      await openForm(tester);
      expect(find.text(loadingLine), findsOneWidget);

      await tester.enterText(amountField(), '200');
      await tester.tap(find.text('Save Payment'));
      await tester.pumpAndSettle();

      final saved = await ds.readPayments();
      expect(saved, hasLength(1), reason: 'the payment was recorded');
      expect(saved.single['amount'], 200);
      expect(saved.single['customerId'], 'c1');
      expect(find.text('Save Payment'), findsNothing, reason: 'form closed');

      ds.balanceGate!.complete(); // late reply after the page is gone
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('saving works while the balance has failed to load', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      ds.failSummaryReads = true;
      await pumpApp(tester, repo, openFormHome('c1'));
      await openForm(tester);
      await tester.pumpAndSettle();
      expect(find.text(failedLine), findsOneWidget);

      await tester.enterText(amountField(), '75');
      await tester.tap(find.text('Save Payment'));
      await tester.pumpAndSettle();

      final saved = await ds.readPayments();
      expect(saved, hasLength(1));
      expect(saved.single['amount'], 75);
    });

    testWidgets('the form still requires an amount above zero', (tester) async {
      final (repo, ds) = await seeded();
      await pumpApp(tester, repo, openFormHome('c1'));
      await openForm(tester);
      await tester.pumpAndSettle();

      await tester.enterText(amountField(), '');
      await tester.tap(find.text('Save Payment'));
      await tester.pumpAndSettle();

      expect(find.text('Enter an amount'), findsOneWidget);
      expect(await ds.readPayments(), isEmpty);
    });

    testWidgets('a suggested amount keeps paise and saves exactly', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpApp(
        tester,
        repo,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const PaymentFormPage(
                      customerId: 'c1',
                      suggestedAmount: 100.5,
                    ),
                  ),
                ),
                child: const Text('open form'),
              ),
            ),
          ),
        ),
      );
      await openForm(tester);
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextFormField>(amountField()).controller!.text,
        '100.5',
      );
      await tester.tap(find.text('Save Payment'));
      await tester.pumpAndSettle();

      expect((await ds.readPayments()).single['amount'], 100.5);
    });

    testWidgets('more than two decimal places is refused', (tester) async {
      final (repo, ds) = await seeded();
      await pumpApp(tester, repo, openFormHome('c1'));
      await openForm(tester);
      await tester.pumpAndSettle();

      await tester.enterText(amountField(), '100.555');
      await tester.tap(find.text('Save Payment'));
      await tester.pumpAndSettle();

      expect(find.text('Use up to 2 decimal places'), findsOneWidget);
      expect(await ds.readPayments(), isEmpty);
    });

    testWidgets('mode, reference and notes are saved; the app bar Save works', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpApp(tester, repo, openFormHome('c1'));
      await openForm(tester);
      await tester.pumpAndSettle();

      expect(find.text('Cash'), findsOneWidget);
      expect(find.text('UPI'), findsOneWidget);
      expect(find.text('Bank'), findsOneWidget);
      expect(find.text('Cheque'), findsOneWidget);
      expect(find.text(Fmt.date(QuarryTime.today())), findsOneWidget);

      await tester.enterText(amountField(), '150');
      await tester.tap(find.byKey(const ValueKey('payment-mode-bank')));
      await tester.enterText(
        find.byKey(const ValueKey('payment-form-reference')),
        'UPI-648291',
      );
      await tester.enterText(
        find.byKey(const ValueKey('payment-form-notes')),
        'Part payment',
      );
      await tester.tap(find.byKey(const ValueKey('payment-form-save-action')));
      await tester.pumpAndSettle();

      final saved = (await ds.readPayments()).single;
      expect(saved['amount'], 150);
      expect(saved['method'], 'bank');
      expect(saved['reference'], 'UPI-648291');
      expect(saved['notes'], 'Part payment');
    });
  });

  group('customer dropdown', () {
    testWidgets('opened without a customer, one must be chosen', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpApp(tester, repo, openFormHome());
      await openForm(tester);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('payment-form-due-banner')),
        findsNothing,
      );
      await tester.enterText(amountField(), '100');
      await tester.tap(find.text('Save Payment'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a customer'), findsWidgets);
      expect(await ds.readPayments(), isEmpty);

      await chooseCustomer(tester, 'Beta Movers');
      expect(find.text(loaded(1200)), findsOneWidget);
      await tester.tap(find.text('Save Payment'));
      await tester.pumpAndSettle();

      expect((await ds.readPayments()).single['customerId'], 'c2');
    });

    testWidgets('switching customer reloads the banner for the new one', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpApp(tester, repo, openFormHome('c1'));
      await openForm(tester);
      await tester.pumpAndSettle();
      expect(find.text(loaded(500)), findsOneWidget);

      await chooseCustomer(tester, 'Beta Movers');

      expect(find.text(loaded(1200)), findsOneWidget);
      expect(find.text(loaded(500)), findsNothing);
      expect(ds.balanceCalls, 2);
    });

    testWidgets('a late answer for the previous customer is dropped', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      ds.balanceGate = Completer<void>();
      await pumpApp(tester, repo, openFormHome('c1'));
      await openForm(tester);

      // Both reads wait on the same gate; the newer one must win.
      await chooseCustomer(tester, 'Beta Movers');
      ds.balanceGate!.complete();
      await tester.pumpAndSettle();

      expect(find.text(loaded(1200)), findsOneWidget);
      expect(find.text(loaded(500)), findsNothing);
    });

    testWidgets('a payment against a load keeps that load\'s customer', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpApp(
        tester,
        repo,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const PaymentFormPage(
                      customerId: 'c1',
                      loadId: 'load-1',
                    ),
                  ),
                ),
                child: const Text('open form'),
              ),
            ),
          ),
        ),
      );
      await openForm(tester);
      await tester.pumpAndSettle();

      final dropdown = tester.widget<DropdownButton<String>>(
        find.byType(DropdownButton<String>),
      );
      expect(dropdown.onChanged, isNull, reason: 'locked to the load');
    });
  });

  testWidgets(
    'the form offers no "Credit" mode: credit is not money received',
    (tester) async {
      final (repo, _) = await seeded();
      await pumpApp(tester, repo, openFormHome('c1'));
      await openForm(tester);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('payment-mode-credit')), findsNothing);
      expect(find.byKey(const ValueKey('payment-mode-upi')), findsOneWidget);
    },
  );
}
