import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/features/activity_log/view/activity_log_page.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';

import '../../helpers/fake_data_source.dart';

/// Pushes [ActivityLogPage] right after the first frame, the same way the
/// real "Activity Log" tile in `MorePage` does via `Navigator.push`.
class _Host extends StatelessWidget {
  const _Host();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Builder(
        builder: (context) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ActivityLogPage()),
            );
          });
          return const Text('Home');
        },
      ),
    );
  }
}

void main() {
  testWidgets('a read-only session pops the page immediately with a toast', (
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
    await tester.pumpAndSettle();

    expect(find.text('Activity Log'), findsNothing);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Read-only access'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('an admin session also gets popped', (tester) async {
    final repo = await buildTestRepository(canWrite: false);

    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: AppRole.admin,
        child: const _Host(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Activity Log'), findsNothing);
    expect(find.text('Read-only access'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets(
    'a superuser session sees the page, with the empty state for no entries',
    (tester) async {
      final repo = await buildTestRepository(canWrite: true);

      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.superuser,
          child: const _Host(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Activity Log'), findsOneWidget);
      expect(find.text('Read-only access'), findsNothing);
      // LocalDataSource.readAuditLog() always returns an empty list (no
      // audit trail kept locally) — the empty state is what a superuser
      // session actually sees under the test harness.
      expect(find.text('Nothing recorded yet.'), findsOneWidget);
    },
  );
}
