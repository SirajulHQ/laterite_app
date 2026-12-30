import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/customers/model/customer.dart';
import 'package:quarry_manager/features/customers/view/customer_form_page.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';

import '../../helpers/fake_data_source.dart';

/// The Add / Edit Customer form after opening balances were retired in 0049:
/// customer details, optional credit limit and notes, plus preservation of the
/// company and GST fields that this reference form does not show.
void main() {
  Finder field(String name) => find.byKey(ValueKey('customer-form-$name'));

  Future<QuarryRepository> pumpForm(
    WidgetTester tester, {
    Customer? customer,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = await buildTestRepository(canWrite: true);
    if (customer != null) await repo.saveCustomer(customer);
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
                    builder: (_) => CustomerFormPage(customer: customer),
                  ),
                ),
                child: const Text('open form'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open form'));
    await tester.pumpAndSettle();
    return repo;
  }

  Future<void> submit(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('customer-form-submit')));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the reference fields with no opening balance', (
    tester,
  ) async {
    await pumpForm(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Add Customer'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('Save Customer'), findsOneWidget);
    for (final label in [
      'Customer / Company name',
      'Phone number',
      'Site / Billing address',
      'Credit limit (₹)',
      'Notes (optional)',
      'e.g. Malappuram Roadways',
      '+91 98470 00000',
      'Town, Malappuram, Kerala',
      'GSTIN or payment terms...',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Opening balance (₹)'), findsNothing);
    expect(field('opening'), findsNothing);
    expect(
      tester.widget<TextFormField>(field('credit-limit')).controller!.text,
      '',
    );
    expect(find.text('Delete customer'), findsNothing);
  });

  testWidgets('saving a new customer stores every visible field and zero '
      'opening balance', (tester) async {
    final repo = await pumpForm(tester);

    await tester.enterText(field('name'), 'Malappuram Roadways');
    await tester.enterText(field('phone'), '9847000000');
    await tester.enterText(field('address'), 'Town, Malappuram, Kerala');
    await tester.enterText(field('credit-limit'), '50000');
    await tester.enterText(field('notes'), '30 days credit');
    await submit(tester);

    expect(find.text('open form'), findsOneWidget, reason: 'form closed');
    final saved = repo.customers.single;
    expect(saved.name, 'Malappuram Roadways');
    expect(saved.phone, '9847000000');
    expect(saved.address, 'Town, Malappuram, Kerala');
    expect(saved.openingBalance, 0);
    expect(saved.creditLimit, 50000);
    expect(saved.notes, '30 days credit');
  });

  testWidgets('the app bar Save action saves too', (tester) async {
    final repo = await pumpForm(tester);

    await tester.enterText(field('name'), 'Quick Save Co');
    await tester.tap(find.byKey(const ValueKey('customer-form-save-action')));
    await tester.pumpAndSettle();

    expect(repo.customers.single.name, 'Quick Save Co');
    expect(repo.customers.single.creditLimit, isNull, reason: 'no limit');
    expect(repo.customers.single.openingBalance, 0);
  });

  testWidgets('a name is required, and the credit field accepts no minus '
      'sign', (tester) async {
    final repo = await pumpForm(tester);

    await submit(tester);
    expect(find.text('Enter a name'), findsOneWidget);

    await tester.enterText(field('name'), 'Alpha');
    await tester.enterText(field('credit-limit'), '-5');
    await submit(tester);

    // The credit field filters out the minus sign, so "5" is what is left.
    expect(repo.customers.single.creditLimit, 5);
  });

  testWidgets('names and notes longer than the database allows are refused '
      'before saving', (tester) async {
    final repo = await pumpForm(tester);

    await tester.enterText(field('name'), 'N' * 121);
    await tester.enterText(field('notes'), '😀' * 1001);
    await submit(tester);

    expect(find.text('Keep the name under 120 characters'), findsOneWidget);
    expect(find.text('Keep notes under 1000 characters'), findsOneWidget);
    expect(repo.customers, isEmpty, reason: 'nothing was saved');

    await tester.enterText(field('name'), 'N' * 120);
    await tester.enterText(field('notes'), '😀' * 1000);
    await submit(tester);

    expect(repo.customers.single.name, hasLength(120));
    expect(repo.customers.single.notes.runes.length, 1000);
  });

  testWidgets('editing keeps company and GST, clears the limit, and '
      'normalizes any legacy opening balance to zero', (tester) async {
    final repo = await pumpForm(
      tester,
      customer: Customer(
        id: 'c1',
        name: 'Alpha Traders',
        company: 'Alpha Pvt Ltd',
        gstNumber: '32ABCDE1234F1Z5',
        openingBalance: 250.5,
        creditLimit: 80000,
        notes: 'Net 15',
        createdAt: DateTime(2026, 1, 1),
      ),
    );

    expect(find.text('Edit Customer'), findsOneWidget);
    expect(find.text('Save Changes'), findsOneWidget);
    expect(find.text('Delete customer'), findsOneWidget);
    expect(field('opening'), findsNothing);
    expect(
      tester.widget<TextFormField>(field('credit-limit')).controller!.text,
      '80000',
    );

    await tester.enterText(field('credit-limit'), '');
    await tester.enterText(field('notes'), 'Net 30');
    await submit(tester);

    final saved = repo.customerById('c1')!;
    expect(saved.creditLimit, isNull);
    expect(saved.notes, 'Net 30');
    expect(saved.company, 'Alpha Pvt Ltd', reason: 'not on the form, kept');
    expect(saved.gstNumber, '32ABCDE1234F1Z5', reason: 'not on the form, kept');
    expect(saved.openingBalance, 0);
  });
}
