import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/core/utils/formatters.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/customers/model/customer.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/payments/model/payment.dart';
import 'package:laterite_app/features/payments/view/payment_form_page.dart';
import 'package:laterite_app/features/payments/view/payments_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

/// The outstanding balance on the payment form and in the customer picker now
/// comes from the server (`v_customer_balances`), not from adding up the
/// repository's in-memory loads and payments.
///
/// The way these tests tell the two apart: the balance is held back, made to
/// fail, or changed behind the repository's back, and the screen has to follow
/// the data source, not memory.
void main() {
  const loadingLine = 'Outstanding: —';
  String loaded(double amount) => 'Outstanding: ${Fmt.money(amount)}';
  const failedLine = "Couldn't load balance. Tap to retry";

  Future<(QuarryRepository, FlakyReadDataSource)> seeded() async {
    final (repo, ds) = await buildFlakyRepository();
    await repo.saveCustomer(
      Customer(
        id: 'c1',
        name: 'Alpha Traders',
        openingBalance: 500,
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    await repo.saveCustomer(
      Customer(
        id: 'c2',
        name: 'Beta Movers',
        openingBalance: 1200,
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    return (repo, ds);
  }

  /// A home screen with a button that pushes the payment form, so the form can
  /// pop itself when it saves, as it does in the app.
  Widget openFormHome(String customerId) => Builder(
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

  group('payment form balance', () {
    testWidgets('shows a dash while loading, then the server balance', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      ds.balanceGate = Completer<void>();
      await pumpApp(tester, repo, openFormHome('c1'));

      await openForm(tester);
      expect(find.text(loadingLine), findsOneWidget);
      expect(find.text(failedLine), findsNothing);
      expect(find.textContaining('Outstanding: ₹'), findsNothing);

      ds.balanceGate!.complete();
      await tester.pumpAndSettle();

      expect(find.text(loaded(500)), findsOneWidget);
      expect(find.text(loadingLine), findsNothing);
      expect(ds.balanceCalls, 1);
    });

    testWidgets('the number is the data source\'s, not the in-memory lists\'', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      // A load written straight to the data source: the server knows about
      // it, the repository's memory does not (no reload happened).
      await ds.createLoad({
        'id': 'sneaky',
        'customerId': 'c1',
        'truckId': 't1',
        'productId': 'p1',
        'driverName': '',
        'driverPhone': '',
        'quantity': 1,
        'unit': 'truckLoad',
        'rate': 250,
        'totalAmount': 250,
        'paymentStatus': 'credit',
        'paymentMethod': 'cash',
        'paidAmount': 0,
        'notes': '',
        'loadedAt': DateTime(2026, 3, 1).toIso8601String(),
      });
      expect(
        repo.outstandingBalance('c1'),
        500,
        reason: 'memory is stale, which is the point of this test',
      );
      await pumpApp(tester, repo, openFormHome('c1'));

      await openForm(tester);
      await tester.pumpAndSettle();

      expect(find.text(loaded(750)), findsOneWidget);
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

    testWidgets('a customer the server has no balance for is never shown as 0', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      // The form is opened for an id the server does not know. There is no
      // such customer in memory either, so no balance card is drawn; the point
      // is that nothing claims a balance of zero.
      await pumpApp(tester, repo, openFormHome('nobody'));
      await openForm(tester);
      await tester.pumpAndSettle();

      expect(find.textContaining('Outstanding: ₹'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('saving works while the balance is still loading', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      ds.balanceGate = Completer<void>();
      await pumpApp(tester, repo, openFormHome('c1'));
      await openForm(tester);
      expect(find.text(loadingLine), findsOneWidget);

      await tester.enterText(find.byType(TextFormField).first, '200');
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

      await tester.enterText(find.byType(TextFormField).first, '75');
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

      await tester.tap(find.text('Save Payment'));
      await tester.pumpAndSettle();

      expect(find.text('Enter an amount'), findsOneWidget);
      expect(await ds.readPayments(), isEmpty);
    });
  });

  group('payments customer picker', () {
    Future<void> openPicker(WidgetTester tester) async {
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> dismissPicker(WidgetTester tester) async {
      await tester.tapAt(const Offset(10, 10)); // the barrier above the sheet
      await tester.pumpAndSettle();
    }

    testWidgets('opens at once with names; balances fill in per row by id', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      ds.balanceGate = Completer<void>();
      await pumpApp(tester, repo, const PaymentsPage());

      await openPicker(tester);

      // Names are there immediately, balances are dashes.
      expect(find.text('Payment from which customer?'), findsOneWidget);
      expect(find.text('Alpha Traders'), findsOneWidget);
      expect(find.text('Beta Movers'), findsOneWidget);
      expect(find.text(loadingLine), findsNWidgets(2));

      ds.balanceGate!.complete();
      await tester.pumpAndSettle();

      expect(find.text(loadingLine), findsNothing);
      // Each balance is on ITS customer's row.
      final alpha = find.ancestor(
        of: find.text('Alpha Traders'),
        matching: find.byType(ListTile),
      );
      final beta = find.ancestor(
        of: find.text('Beta Movers'),
        matching: find.byType(ListTile),
      );
      expect(
        find.descendant(of: alpha, matching: find.text(loaded(500))),
        findsOneWidget,
      );
      expect(
        find.descendant(of: beta, matching: find.text(loaded(1200))),
        findsOneWidget,
      );
      expect(ds.balancesCalls, 1);
    });

    testWidgets(
      'a failed read leaves dashes, and picking a customer still works',
      (tester) async {
        final (repo, ds) = await seeded();
        ds.failSummaryReads = true;
        await pumpApp(tester, repo, const PaymentsPage());

        await openPicker(tester);
        await tester.pumpAndSettle();

        expect(find.text(loadingLine), findsNWidgets(2));
        expect(find.textContaining('Outstanding: ₹'), findsNothing);

        await tester.tap(find.text('Beta Movers'));
        await tester.pumpAndSettle();

        // The payment form for that customer is open.
        expect(find.text('Record Payment'), findsOneWidget);
        expect(find.text('Save Payment'), findsOneWidget);
      },
    );

    testWidgets('a customer can be picked while balances are still loading', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      ds.balanceGate = Completer<void>();
      await pumpApp(tester, repo, const PaymentsPage());

      await openPicker(tester);
      await tester.tap(find.text('Alpha Traders'));
      await tester.pumpAndSettle();

      expect(find.text('Record Payment'), findsOneWidget);
      ds.balanceGate!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('reopening after a payment shows the new balance (no cache)', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpApp(tester, repo, const PaymentsPage());

      await openPicker(tester);
      await tester.pumpAndSettle();
      expect(find.text(loaded(500)), findsOneWidget);
      await dismissPicker(tester);

      await repo.recordPayment(
        Payment(
          id: 'pay-1',
          customerId: 'c1',
          amount: 200,
          method: PaymentMethod.cash,
          paidAt: DateTime(2026, 2, 1),
        ),
      );
      await tester.pumpAndSettle();

      await openPicker(tester);
      await tester.pumpAndSettle();

      expect(find.text(loaded(300)), findsOneWidget);
      expect(find.text(loaded(500)), findsNothing);
      expect(find.text(loaded(1200)), findsOneWidget);
      expect(ds.balancesCalls, 2, reason: 'one read per opening');
    });
  });
}
