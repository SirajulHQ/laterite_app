import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/trucks/view/truck_form_page.dart';

import '../../helpers/fake_data_source.dart';

/// A minimal host page that pushes [TruckFormPage] right after the first
/// frame — the same way every real entry point reaches it (a FAB or a list
/// tile's `Navigator.push`), so the guard under test runs exactly like it
/// would via a route, not as the first widget ever pumped.
class _Host extends StatelessWidget {
  const _Host();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Builder(
        builder: (context) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const TruckFormPage()));
          });
          return const Text('Home');
        },
      ),
    );
  }
}

void main() {
  testWidgets('a read-only session pops the form immediately with a toast', (
    tester,
  ) async {
    final repo = await buildTestRepository(canWrite: false);

    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.user,
        child: const _Host(),
      ),
    );
    // One frame to let the post-frame callback push the form, then let
    // the form's own guard (also scheduled via a post-frame callback) pop
    // it back off and show the toast.
    await tester.pumpAndSettle();

    expect(find.text('New Truck'), findsNothing);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Read-only access'), findsOneWidget);

    // The toast's own auto-close timer (3s, see ToastificationHelper) is a
    // bare `Timer`, not a ticker `pumpAndSettle` waits out — advance past
    // it explicitly so it fires and cancels itself before the test tears
    // down the widget tree, or the binding's "no pending timers" teardown
    // check fails even though the assertions above already passed.
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a superuser session keeps the form open', (tester) async {
    final repo = await buildTestRepository(canWrite: true);

    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.superuser,
        child: const _Host(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('New Truck'), findsOneWidget);
    expect(find.text('Read-only access'), findsNothing);
  });
}
