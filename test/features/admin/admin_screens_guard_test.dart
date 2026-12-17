import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/apptheme/apptheme.dart';
import 'package:laterite_app/core/utils/dimensions.dart';
import 'package:laterite_app/features/admin/view/admin_shell_page.dart';
import 'package:laterite_app/features/admin/view/quarry_form_page.dart';
import 'package:laterite_app/features/auth/controller/auth_controller.dart';
import 'package:laterite_app/features/auth/controller/auth_scope.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';

/// Wraps [child] with [AuthScope] for [role] (admin screens have no quarry repository).
Widget _wrapWithAuth({required AppRole role, required Widget child}) {
  final session = AuthSession(
    userId: 'admin-1',
    name: 'Admin',
    phone: '9605455758',
    role: role,
  );
  return AuthScope(
    controller: AuthController.forTesting(session),
    child: MaterialApp(
      theme: AppTheme.light,
      builder: (context, widget) {
        Dimensions.init(context);
        return widget ?? const SizedBox.shrink();
      },
      home: child,
    ),
  );
}

/// Pushes [destination] right after the first frame, the same way real
/// navigation reaches these screens.
class _Host extends StatelessWidget {
  const _Host({required this.destination});

  final Widget destination;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Builder(
        builder: (context) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => destination));
          });
          return const Text('Home');
        },
      ),
    );
  }
}

void main() {
  group('AdminShellPage', () {
    testWidgets('a superuser session pops it with a toast', (tester) async {
      await tester.pumpWidget(
        _wrapWithAuth(
          role: AppRole.superuser,
          child: const _Host(destination: AdminShellPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Admin'), findsNothing);
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Admin access only'), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a read-only user session pops it with a toast', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapWithAuth(
          role: AppRole.user,
          child: const _Host(destination: AdminShellPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Admin'), findsNothing);
      expect(find.text('Admin access only'), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('an admin session keeps it open', (tester) async {
      await tester.pumpWidget(
        _wrapWithAuth(
          role: AppRole.admin,
          child: const _Host(destination: AdminShellPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Admin'), findsOneWidget);
      expect(find.text('Admin access only'), findsNothing);
    });
  });

  group('QuarryFormPage', () {
    testWidgets('a superuser session pops it with a toast', (tester) async {
      await tester.pumpWidget(
        _wrapWithAuth(
          role: AppRole.superuser,
          child: const _Host(destination: QuarryFormPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('New Quarry'), findsNothing);
      expect(find.text('Admin access only'), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a read-only user session pops it with a toast', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapWithAuth(
          role: AppRole.user,
          child: const _Host(destination: QuarryFormPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('New Quarry'), findsNothing);
      expect(find.text('Admin access only'), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('an admin session keeps it open', (tester) async {
      await tester.pumpWidget(
        _wrapWithAuth(
          role: AppRole.admin,
          child: const _Host(destination: QuarryFormPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('New Quarry'), findsOneWidget);
      expect(find.text('Admin access only'), findsNothing);
    });

    testWidgets('rejects a malformed GSTIN before submitting the form', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapWithAuth(
          role: AppRole.admin,
          child: const _Host(destination: QuarryFormPage()),
        ),
      );
      await tester.pumpAndSettle();

      final gstin = find.widgetWithText(TextFormField, 'GSTIN (optional)');
      await tester.enterText(gstin, '32ABCDE1234F0Z5');
      final submit = find.widgetWithText(ElevatedButton, 'Create Quarry');
      await tester.scrollUntilVisible(
        submit,
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(submit);
      await tester.pump();

      expect(find.text('Enter a valid 15-character GSTIN'), findsOneWidget);
      expect(find.text('New Quarry'), findsOneWidget);
    });
  });
}
