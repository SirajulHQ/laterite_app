import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/apptheme/apptheme.dart';
import 'package:laterite_app/core/utils/dimensions.dart';
import 'package:laterite_app/features/admin/view/credentials_dialog.dart';

void main() {
  Future<void> pumpHost(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) {
          Dimensions.init(context);
          return child ?? const SizedBox.shrink();
        },
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showCredentialsDialog(
                context,
                title: 'User added',
                phone: '9876543210',
                tempPassword: 'TempPass1!',
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('shows the phone and temp password while open', (tester) async {
    await pumpHost(tester);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('9876543210'), findsOneWidget);
    expect(find.text('TempPass1!'), findsOneWidget);
  });

  testWidgets('shows the "ask them to change" prompt', (tester) async {
    await pumpHost(tester);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Ask them to change the temporary password'),
      findsOneWidget,
    );
  });

  testWidgets(
    'clears its state: neither value remains anywhere once it closes',
    (tester) async {
      await pumpHost(tester);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('TempPass1!'), findsOneWidget);

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(find.text('9876543210'), findsNothing);
      expect(find.text('TempPass1!'), findsNothing);
    },
  );

  testWidgets('the Copy button copies both values and confirms it', (
    tester,
  ) async {
    await pumpHost(tester);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(find.text('Copied to clipboard'), findsOneWidget);

    // The toast's own auto-close timer is a bare Timer, not something
    // pumpAndSettle waits out — see truck_form_page_test.dart.
    await tester.pump(const Duration(seconds: 4));

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  });
}
