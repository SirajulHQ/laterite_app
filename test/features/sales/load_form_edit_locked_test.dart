import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/core/data/supabase_mapper.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/quarry_time.dart';
import 'package:quarry_manager/features/labour/model/labour.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/loading/model/load_entry.dart';
import 'package:quarry_manager/features/sales/view/load_form_page.dart';

import '../../helpers/detail_host.dart';
import '../../helpers/load_seed.dart';

/// Local data source that remembers the row the form handed to updateLoad.
class _Recording extends LocalDataSource {
  _Recording(super.store);

  final updates = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> updateLoad(Map<String, dynamic> row) {
    updates.add(Map<String, dynamic>.from(row));
    return super.updateLoad(row);
  }
}

/// The edit form shows product, unit, rate, assigned crew and payment state as
/// read-only rows and never sends them; create and duplicate keep crew pickers.
void main() {
  Future<(QuarryRepository, _Recording, LoadEntry)> seeded() async {
    SharedPreferences.setMockInitialValues({});
    final ds = _Recording(await LocalStore.create());
    final repo = QuarryRepository(ds, canWrite: true);
    await repo.init();
    await seedMasters(repo);
    await repo.saveLabour(
      Labour(
        id: 'labour-1',
        name: 'Asha',
        wageRate: 100,
        wageEffectiveFrom: QuarryTime.today(),
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    await repo.saveLabour(
      Labour(
        id: 'labour-2',
        name: 'Bina',
        wageRate: 100,
        wageEffectiveFrom: QuarryTime.today(),
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    // 2 x 55.50 = 111 (whole-rupee total), part paid by UPI.
    final load = await repo.createLoad(
      customerId: 'c1',
      truckId: 't1',
      productId: 'p1',
      driverName: 'Ravi',
      driverPhone: '',
      quantity: 2,
      unit: 'tonnes',
      rate: 55.5,
      totalAmount: 111,
      paymentStatus: PaymentStatus.partial,
      paymentMethod: PaymentMethod.upi,
      paidAmount: 40,
      labourIds: const ['labour-2', 'labour-1'],
      loadedAt: DateTime(2026, 4, 1, 9),
    );
    return (repo, ds, load);
  }

  Future<void> bigView(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Finder locked(String label) => find.byKey(ValueKey('locked-$label'));

  Finder lockedText(String label, String value) =>
      find.descendant(of: locked(label), matching: find.text(value));

  Finder crewChip(String name) => find.widgetWithText(FilterChip, name);

  Future<void> drain(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  group('edit form', () {
    testWidgets(
      'shows product, unit, rate, assigned crew and payment as read-only rows',
      (tester) async {
        final (repo, _, load) = await seeded();
        await bigView(tester);
        await pumpOpened(tester, repo, LoadFormPage.edit(load));
        await tester.pumpAndSettle();

        expect(find.text('Edit Load'), findsOneWidget);

        expect(lockedText('Material / quality', 'Laterite'), findsOneWidget);
        expect(lockedText('Unit', 'Tonnes'), findsOneWidget);
        expect(lockedText('Rate', '₹55.50'), findsOneWidget);
        expect(lockedText('Payment status', 'Partial'), findsOneWidget);
        expect(lockedText('Amount paid', '₹40'), findsOneWidget);
        expect(lockedText('Method', 'UPI'), findsOneWidget);
        expect(lockedText('Assigned crew', 'Bina, Asha'), findsOneWidget);

        // The one-line hint, verbatim.
        expect(
          find.text(
            'To change payments, use Record payment. To fix the product or '
            'rate, delete this load and enter it again.',
          ),
          findsOneWidget,
        );
        expect(kLoadEditLockedHint, contains('Record payment'));
      },
    );

    testWidgets(
      'has no editable control for product, rate, unit, crew or payment',
      (tester) async {
        final (repo, _, load) = await seeded();
        await bigView(tester);
        await pumpOpened(tester, repo, LoadFormPage.edit(load));
        await tester.pumpAndSettle();

        // No payment status or method chips at all.
        expect(find.byType(ChoiceChip), findsNothing);
        // No rate or paid-amount input.
        expect(find.widgetWithText(TextFormField, 'Rate *'), findsNothing);
        expect(
          find.widgetWithText(TextFormField, 'Amount paid now'),
          findsNothing,
        );
        // The product picker (which carried the "*" label) is gone.
        expect(find.text('Material / quality *'), findsNothing);
        expect(find.text('Add product'), findsNothing);
        expect(find.text('Labour assigned'), findsNothing);
        expect(find.byType(FilterChip), findsNothing);

        // Each locked row is a plain InputDecorator with no tap handler.
        for (final label in [
          'Material / quality',
          'Assigned crew',
          'Unit',
          'Rate',
          'Payment status',
          'Amount paid',
          'Method',
        ]) {
          expect(locked(label), findsOneWidget, reason: label);
          expect(
            find.ancestor(of: locked(label), matching: find.byType(InkWell)),
            findsNothing,
            reason: '$label must not be tappable',
          );
        }
      },
    );

    testWidgets('keeps the editable fields editable', (tester) async {
      final (repo, _, load) = await seeded();
      await bigView(tester);
      await pumpOpened(tester, repo, LoadFormPage.edit(load));
      await tester.pumpAndSettle();

      expect(find.text('Customer *'), findsOneWidget);
      expect(find.text('Truck *'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Driver'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Phone'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Quantity *'), findsOneWidget);
      expect(
        find.widgetWithText(TextFormField, 'Total amount'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(TextFormField, 'Notes (optional)'),
        findsOneWidget,
      );
    });

    testWidgets('a credit load shows no method row', (tester) async {
      final (repo, _, _) = await seeded();
      final credit = await repo.createLoad(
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
        paymentMethod: PaymentMethod.credit,
        paidAmount: 0,
      );
      await bigView(tester);
      await pumpOpened(tester, repo, LoadFormPage.edit(credit));
      await tester.pumpAndSettle();

      expect(lockedText('Payment status', 'Credit'), findsOneWidget);
      expect(locked('Method'), findsNothing);
    });

    testWidgets('saving changes the quantity and total from the frozen rate, '
        'and hands over the load\'s own product, unit, rate and payment', (
      tester,
    ) async {
      final (repo, ds, load) = await seeded();
      await bigView(tester);
      await pumpOpened(tester, repo, LoadFormPage.edit(load));
      await tester.pumpAndSettle();

      // 4 x the frozen 55.50 = 222, worked out from the real rate, not from a
      // rounded copy of it.
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Quantity *'),
        '4',
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextFormField>(
              find.widgetWithText(TextFormField, 'Total amount'),
            )
            .controller!
            .text,
        '222',
      );
      // The paid amount did not follow the total.
      expect(lockedText('Amount paid', '₹40'), findsOneWidget);

      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();

      final sent = ds.updates.single;
      expect(sent['quantity'], 4);
      expect(sent['totalAmount'], 222);
      expect(sent['productId'], load.productId);
      expect(sent['unit'], 'tonnes');
      expect(sent['rate'], 55.5);
      expect(sent['paymentStatus'], 'partial');
      expect(sent['paymentMethod'], 'upi');
      expect(sent['paidAmount'], 40);

      // And what the Supabase source would put on the wire for that row.
      final body = SupabaseRowMapper.loadUpdateRow(sent);
      expect(body.keys.toSet(), {
        'customer_id',
        'truck_id',
        'driver_name',
        'driver_phone',
        'quantity',
        'total_amount',
        'notes',
        'loaded_at',
      });
      expect(body['quantity'], 4);
      expect(body['total_amount'], 222);
      for (final key in [
        'product_id',
        'unit',
        'rate',
        'labour_ids',
        'labour_names',
        'dispatcher_name',
        'payment_status',
        'paid_amount',
        'payment_method',
      ]) {
        expect(body.containsKey(key), isFalse, reason: key);
      }
      await drain(tester);
    });
  });

  group('create form reference layout', () {
    testWidgets('shows the reference pickers, rate input and payment types', (
      tester,
    ) async {
      final (repo, _, _) = await seeded();
      await bigView(tester);
      await pumpOpened(tester, repo, const LoadFormPage());
      await tester.pumpAndSettle();

      expect(find.text('New Load Entry'), findsOneWidget);
      expect(find.text('Product / Material'), findsOneWidget);
      expect(find.textContaining('Rate (₹ /'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.text('Labour assigned'), findsOneWidget);
      expect(crewChip('Asha'), findsOneWidget);
      expect(crewChip('Bina'), findsOneWidget);
      expect(tester.widget<FilterChip>(crewChip('Asha')).selected, isFalse);
      expect(tester.widget<FilterChip>(crewChip('Bina')).selected, isFalse);

      await tester.tap(crewChip('Asha'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilterChip>(crewChip('Asha')).selected, isTrue);

      expect(find.text('Cash'), findsOneWidget);
      expect(find.text('Credit'), findsOneWidget);
      expect(find.text(kLoadEditLockedHint), findsNothing);
      expect(find.byKey(const ValueKey('locked-Rate')), findsNothing);
    });

    testWidgets('picking a product still fills the unit and rate', (
      tester,
    ) async {
      final (repo, _, _) = await seeded();
      await bigView(tester);
      await pumpOpened(tester, repo, const LoadFormPage());
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(InkWell, 'Product / Material'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Laterite'));
      await tester.pumpAndSettle();

      expect(
        tester
            .widgetList<TextFormField>(find.byType(TextFormField))
            .any((field) => field.controller?.text == '100'),
        isTrue,
        reason: 'the product default rate filled the editable rate field',
      );
    });

    testWidgets('a duplicate is a create: everything is editable', (
      tester,
    ) async {
      final (repo, _, load) = await seeded();
      await bigView(tester);
      await pumpOpened(tester, repo, LoadFormPage.duplicate(load));
      await tester.pumpAndSettle();

      expect(find.text('New Load Entry'), findsOneWidget);
      expect(find.textContaining('Rate (₹ /'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.text('Labour assigned'), findsOneWidget);
      expect(tester.widget<FilterChip>(crewChip('Bina')).selected, isTrue);
      expect(tester.widget<FilterChip>(crewChip('Asha')).selected, isTrue);

      await tester.tap(crewChip('Asha'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilterChip>(crewChip('Asha')).selected, isFalse);
      expect(tester.widget<FilterChip>(crewChip('Bina')).selected, isTrue);

      expect(find.text('Cash'), findsOneWidget);
      expect(find.text('Credit'), findsOneWidget);
      expect(find.text(kLoadEditLockedHint), findsNothing);
    });
  });
}
