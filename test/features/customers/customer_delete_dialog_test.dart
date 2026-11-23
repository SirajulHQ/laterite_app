import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/customers/view/customer_detail_page.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// The delete-customer confirmation counts the customer's loads and payments
/// on the server (exact counts, no rows transferred), not by filtering the
/// repository's in-memory lists.
void main() {
  const noteStart = 'You can restore it from Recently deleted';

  Future<(QuarryRepository, FlakyReadDataSource)> seeded({
    int loads = 0,
    int payments = 0,
  }) async {
    final (repo, ds) = await buildFlakyRepository();
    await seedMasters(repo);
    await seedTruckLoads(repo, count: loads);
    await seedPayments(repo, count: payments);
    return (repo, ds);
  }

  /// Opens the customer screen (inside a host page, so it can pop after a
  /// delete) and taps Delete.
  Future<void> openDeleteDialog(
    WidgetTester tester,
    QuarryRepository repo,
  ) async {
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.superuser,
        child: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const CustomerDetailPage(customerId: 'c1'),
                  ),
                ),
                child: const Text('open customer'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open customer'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pump(); // dialog route pushed
    await tester.pump(const Duration(milliseconds: 300));
  }

  Finder deleteButton() => find.widgetWithText(TextButton, 'Delete');
  bool deleteEnabled(WidgetTester tester) =>
      tester.widget<TextButton>(deleteButton()).onPressed != null;

  group('the counts come from the server', () {
    testWidgets('names the loads and payments, and Delete is enabled', (
      tester,
    ) async {
      final (repo, ds) = await seeded(loads: 3, payments: 2);

      await openDeleteDialog(tester, repo);
      await tester.pumpAndSettle();

      expect(
        find.textContaining(
          'Delete "Alpha Traders"? Their 3 load(s) and 2 payment(s) will '
          'show no customer until restored.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining(noteStart), findsOneWidget);
      expect(find.text('Checking their loads and payments…'), findsNothing);
      expect(deleteEnabled(tester), isTrue);
      expect(ds.countCalls, 1);
    });

    testWidgets('a customer with no history gets the short sentence', (
      tester,
    ) async {
      final (repo, _) = await seeded();

      await openDeleteDialog(tester, repo);
      await tester.pumpAndSettle();

      expect(
        find.text('Delete "Alpha Traders"? $noteStart for 30 days.'),
        findsOneWidget,
      );
      expect(find.textContaining('load(s)'), findsNothing);
      expect(deleteEnabled(tester), isTrue);
    });

    testWidgets(
      'the numbers are the data source\'s, not the in-memory lists\'',
      (tester) async {
        final (repo, ds) = await seeded(loads: 1, payments: 1);
        // Two more loads written straight to the data source: the server has
        // them, the repository's memory does not.
        for (var i = 0; i < 2; i++) {
          await ds.createLoad({
            'id': 'sneaky-$i',
            'customerId': 'c1',
            'truckId': 't1',
            'productId': 'p1',
            'driverName': '',
            'driverPhone': '',
            'quantity': 1,
            'unit': 'truckLoad',
            'rate': 5,
            'totalAmount': 5,
            'paymentStatus': 'credit',
            'paymentMethod': 'cash',
            'paidAmount': 0,
            'notes': '',
            'loadedAt': DateTime(
              2026,
              5,
              1,
            ).add(Duration(hours: i)).toIso8601String(),
          });
        }
        expect(
          repo.loadsForCustomer('c1'),
          hasLength(1),
          reason: 'memory is stale',
        );

        await openDeleteDialog(tester, repo);
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Their 3 load(s) and 1 payment(s)'),
          findsOneWidget,
        );
      },
    );
  });

  group('while counting', () {
    testWidgets('shows a placeholder and Delete is disabled; Cancel is not', (
      tester,
    ) async {
      final (repo, ds) = await seeded(loads: 3, payments: 2);
      ds.countGate = Completer<void>();

      await openDeleteDialog(tester, repo);

      expect(find.text('Checking their loads and payments…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      expect(deleteEnabled(tester), isFalse);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Cancel'))
            .onPressed,
        isNotNull,
      );
      // No number, and nothing that reads as "none".
      expect(find.textContaining('load(s)'), findsNothing);
      expect(find.textContaining('Their 0'), findsNothing);

      ds.countGate!.complete();
      await tester.pumpAndSettle();

      expect(find.text('Checking their loads and payments…'), findsNothing);
      expect(
        find.textContaining('Their 3 load(s) and 2 payment(s)'),
        findsOneWidget,
      );
      expect(deleteEnabled(tester), isTrue);
    });

    testWidgets('tapping a disabled Delete does nothing', (tester) async {
      final (repo, ds) = await seeded(loads: 1);
      ds.countGate = Completer<void>();
      await openDeleteDialog(tester, repo);

      await tester.tap(deleteButton(), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Delete customer?'),
        findsOneWidget,
        reason: 'still open',
      );
      expect((await ds.readCustomers()), hasLength(1), reason: 'not deleted');

      ds.countGate!.complete();
      await tester.pumpAndSettle();
    });

    testWidgets(
      'cancelling while counting closes the dialog and keeps the customer',
      (tester) async {
        final (repo, ds) = await seeded(loads: 1);
        ds.countGate = Completer<void>();
        await openDeleteDialog(tester, repo);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('Delete customer?'), findsNothing);

        ds.countGate!.complete(); // a late answer to a closed dialog
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(await ds.readCustomers(), hasLength(1));
      },
    );
  });

  group('when the count fails', () {
    testWidgets('Delete stays allowed and the sentence drops the numbers', (
      tester,
    ) async {
      final (repo, ds) = await seeded(loads: 3, payments: 2);
      ds.failCountReads = true;

      await openDeleteDialog(tester, repo);
      await tester.pumpAndSettle();

      expect(
        find.textContaining(
          'Delete "Alpha Traders"? Their loads and payments will show no '
          'customer until restored.',
        ),
        findsOneWidget,
      );
      // No wrong number: no digits of any kind, and no "0".
      expect(find.textContaining('load(s)'), findsNothing);
      expect(find.textContaining('payment(s)'), findsNothing);
      expect(find.textContaining('Their 0'), findsNothing);
      expect(find.text('Checking their loads and payments…'), findsNothing);
      expect(deleteEnabled(tester), isTrue);
    });

    testWidgets('deleting from that dialog really deletes the customer', (
      tester,
    ) async {
      final (repo, ds) = await seeded(loads: 1);
      ds.failCountReads = true;
      await openDeleteDialog(tester, repo);
      await tester.pumpAndSettle();

      await tester.tap(deleteButton());
      await tester.pumpAndSettle();

      expect(await ds.readCustomers(), isEmpty, reason: 'deleted');
      expect(
        find.text('open customer'),
        findsOneWidget,
        reason: 'screen closed',
      );
    });

    testWidgets('a failure after a slow count still ends in the fallback', (
      tester,
    ) async {
      final (repo, ds) = await seeded(loads: 1);
      ds.countGate = Completer<void>();
      await openDeleteDialog(tester, repo);
      expect(deleteEnabled(tester), isFalse);

      // The network drops while the count is in flight: the gate opens, and
      // the read fails when it resumes.
      ds.failCountReads = true;
      ds.countGate!.complete();
      await tester.pumpAndSettle();

      expect(deleteEnabled(tester), isTrue);
      expect(
        find.textContaining('Their loads and payments will show no customer'),
        findsOneWidget,
      );
    });
  });

  group('deleting after a good count', () {
    testWidgets('confirming deletes the customer', (tester) async {
      final (repo, ds) = await seeded(loads: 2);
      await openDeleteDialog(tester, repo);
      await tester.pumpAndSettle();

      await tester.tap(deleteButton());
      await tester.pumpAndSettle();

      expect(await ds.readCustomers(), isEmpty);
    });

    testWidgets('cancelling keeps the customer', (tester) async {
      final (repo, ds) = await seeded(loads: 2);
      await openDeleteDialog(tester, repo);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(await ds.readCustomers(), hasLength(1));
    });
  });
}
