import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/formatters.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/payments/model/payment.dart';
import 'package:quarry_manager/features/payments/view/payment_form_page.dart';
import 'package:quarry_manager/features/payments/view/payments_page.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// The redesigned Payments list: day groups with totals, the method chip, the
/// linked challan and reference on each row, the period-labelled total card,
/// search inside the filter sheet, and the FAB opening the form directly.
void main() {
  final day1 = DateTime(2026, 4, 16, 10);
  final day2 = DateTime(2026, 4, 15, 9);

  Future<QuarryRepository> seeded() async {
    final repo = await buildTestRepository(canWrite: true);
    await seedMasters(repo);
    final load = (await seedTruckLoads(repo, count: 1, base: 100000)).single;
    Future<void> pay(
      String id,
      double amount,
      PaymentMethod method,
      DateTime at, {
      String reference = '',
      String notes = '',
    }) => repo.recordPayment(
      Payment(
        id: id,
        customerId: 'c1',
        loadId: load.id,
        amount: amount,
        method: method,
        reference: reference,
        notes: notes,
        paidAt: at,
      ),
    );
    await pay('p1', 30400, PaymentMethod.bank, day1, reference: 'UPI');
    await pay(
      'p2',
      10000,
      PaymentMethod.cash,
      day1.subtract(const Duration(hours: 1)),
      notes: 'Part payment',
    );
    await pay('p3', 25000, PaymentMethod.cheque, day2, reference: 'SBI #4829');
    return repo;
  }

  Future<void> pumpPage(WidgetTester tester, QuarryRepository repo) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.superuser,
        child: const PaymentsPage(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('rows are grouped by day with each day\'s total', (tester) async {
    final repo = await seeded();
    await pumpPage(tester, repo);

    expect(tester.takeException(), isNull);
    expect(find.text('Payments'), findsOneWidget);
    expect(find.text('Total Received (All time)'), findsOneWidget);
    expect(find.text(Fmt.money(65400)), findsOneWidget);
    expect(find.text('3 entries'), findsOneWidget);

    expect(find.text(Fmt.date(day1)), findsOneWidget);
    expect(find.text('+ ${Fmt.money(40400)}'), findsOneWidget);
    expect(find.text(Fmt.date(day2)), findsOneWidget);
    expect(find.text('+ ${Fmt.money(25000)}'), findsWidgets);
    expect(
      tester.getTopLeft(find.text(Fmt.date(day1))).dy,
      lessThan(tester.getTopLeft(find.text(Fmt.date(day2))).dy),
      reason: 'newest day first',
    );
  });

  testWidgets('a row shows the method, the linked challan and the reference', (
    tester,
  ) async {
    final repo = await seeded();
    final load = (await repo.fetchLoadsPage(offset: 0, limit: 5)).single;
    await pumpPage(tester, repo);

    expect(find.text('Bank'), findsOneWidget);
    expect(find.text('#${load.challanNumber} · UPI'), findsOneWidget);
    expect(find.text('+ ${Fmt.money(30400)}'), findsOneWidget);
    // A note follows the linked challan. A reference wins over a note.
    expect(find.text('Cash'), findsOneWidget);
    expect(find.textContaining('Part payment'), findsOneWidget);
    expect(find.text('Cheque'), findsOneWidget);
    expect(find.textContaining('SBI #4829'), findsOneWidget);
  });

  testWidgets('a day total stays hidden until its page boundary is complete', (
    tester,
  ) async {
    final repo = await buildTestRepository(canWrite: true);
    await seedMasters(repo);
    final load = (await seedTruckLoads(repo, count: 1, base: 100)).single;
    final day = DateTime.utc(2026, 4, 16, 6, 30); // noon IST
    for (var i = 0; i < 21; i++) {
      await repo.recordPayment(
        Payment(
          id: 'boundary-$i',
          customerId: 'c1',
          loadId: load.id,
          amount: 1,
          method: PaymentMethod.cash,
          paidAt: day.add(Duration(minutes: i)),
        ),
      );
    }
    await pumpPage(tester, repo);

    expect(find.text(Fmt.quarryDate(day)), findsOneWidget);
    expect(
      find.text('+ ${Fmt.money(21)}'),
      findsNothing,
      reason: 'the 21st payment is still on the next page',
    );

    await tester.scrollUntilVisible(
      find.text('— end of list —'),
      600,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('— end of list —'), findsOneWidget);
    // Return to the day header after the final row has joined the controller.
    await tester.drag(find.byType(ListView).first, const Offset(0, 5000));
    await tester.pumpAndSettle();
    expect(find.text('+ ${Fmt.money(21)}'), findsOneWidget);
  });

  testWidgets('search lives in the filter sheet and narrows the list', (
    tester,
  ) async {
    final repo = await seeded();
    await pumpPage(tester, repo);

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payments-filter-search')),
      'Part payment',
    );
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(find.text('1 entry'), findsOneWidget);
    expect(
      find.text('“Part payment”'),
      findsOneWidget,
      reason: 'a removable chip',
    );
    expect(find.text('Bank'), findsNothing);

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(InputChip, '“Part payment”'),
        matching: find.byTooltip('Delete'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('3 entries'), findsOneWidget);
  });

  testWidgets(
    'changing filters hides the old total until the new one arrives',
    (tester) async {
      final (repo, ds) = await buildFlakyRepository();
      await seedMasters(repo);
      final load = (await seedTruckLoads(repo, count: 1, base: 500)).single;
      for (final (id, method) in [
        ('cash-one', PaymentMethod.cash),
        ('bank-one', PaymentMethod.bank),
      ]) {
        await repo.recordPayment(
          Payment(
            id: id,
            customerId: 'c1',
            loadId: load.id,
            amount: 100,
            method: method,
            paidAt: DateTime.utc(2026, 4, 16, 6, 30),
          ),
        );
      }
      await pumpPage(tester, repo);
      expect(find.text(Fmt.money(200)), findsOneWidget);
      expect(find.text('2 entries'), findsOneWidget);

      ds.paymentsSummaryLatency = (call) =>
          call == 2 ? const Duration(seconds: 2) : Duration.zero;
      await tester.tap(find.byIcon(Icons.tune_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, 'Cash'));
      await tester.tap(find.text('Apply'));
      await tester.pump();

      expect(
        find.text(Fmt.money(200)),
        findsNothing,
        reason: 'old total hidden',
      );
      expect(find.text('2 entries'), findsNothing, reason: 'old count hidden');
      expect(find.text('—'), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text(Fmt.money(100)), findsWidgets);
      expect(find.text('1 entry'), findsOneWidget);
    },
  );

  testWidgets('the filter sheet scrolls above a keyboard on a short screen', (
    tester,
  ) async {
    final repo = await seeded();
    await pumpPage(tester, repo);
    tester.view.physicalSize = const Size(390, 520);
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('payments-filter-search')));
    await tester.showKeyboard(
      find.byKey(const ValueKey('payments-filter-search')),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(find.text('Apply'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the filter sheet offers received-money methods only', (
    tester,
  ) async {
    final repo = await seeded();
    await pumpPage(tester, repo);

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();

    for (final label in ['Cash', 'UPI', 'Bank', 'Cheque']) {
      expect(find.widgetWithText(FilterChip, label), findsOneWidget);
    }
    expect(find.widgetWithText(FilterChip, 'Credit'), findsNothing);
  });

  testWidgets('whitespace search applies no filter or badge', (tester) async {
    final repo = await seeded();
    await pumpPage(tester, repo);

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payments-filter-search')),
      '   ',
    );
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(find.byType(InputChip), findsNothing);
    expect(find.text('3 entries'), findsOneWidget);
  });

  testWidgets('the add button opens the form with no customer chosen', (
    tester,
  ) async {
    final repo = await seeded();
    await pumpPage(tester, repo);

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();

    expect(find.byType(PaymentFormPage), findsOneWidget);
    expect(find.text('Choose a customer'), findsOneWidget);
    expect(find.text('Current Due: —'), findsNothing, reason: 'no banner yet');
  });
}
