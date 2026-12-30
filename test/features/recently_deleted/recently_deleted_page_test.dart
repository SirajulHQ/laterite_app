import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/recently_deleted/view/recently_deleted_page.dart';

import '../../helpers/fake_data_source.dart';

class _Host extends StatelessWidget {
  const _Host();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Builder(
        builder: (context) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const RecentlyDeletedPage()),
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

    expect(find.text('Recently Deleted'), findsNothing);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Read-only access'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets(
    'an admin session (no quarry, no canWrite either) also gets popped',
    (tester) async {
      final repo = await buildTestRepository(canWrite: false);

      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.admin,
          child: const _Host(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Recently Deleted'), findsNothing);
      expect(find.text('Read-only access'), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
    },
  );

  testWidgets(
    'a superuser session sees the page, with the empty state for no deletions',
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

      expect(find.text('Recently Deleted'), findsOneWidget);
      expect(find.text('Read-only access'), findsNothing);
      expect(
        find.text('Nothing has been deleted in the last 30 days.'),
        findsOneWidget,
      );
    },
  );
}
