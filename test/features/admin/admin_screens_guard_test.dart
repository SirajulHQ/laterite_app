import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/apptheme/apptheme.dart';
import 'package:quarry_manager/core/utils/dimensions.dart';
import 'package:quarry_manager/features/admin/view/admin_shell_page.dart';
import 'package:quarry_manager/features/admin/view/quarry_form_page.dart';
import 'package:quarry_manager/features/auth/controller/auth_controller.dart';
import 'package:quarry_manager/features/auth/controller/auth_scope.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';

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

      expect(find.text('Add Quarry'), findsNothing);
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

      expect(find.text('Add Quarry'), findsNothing);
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

      expect(find.text('Add Quarry'), findsOneWidget);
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

      final gstin = find.byKey(const ValueKey('quarry-form-gstin'));
      await tester.ensureVisible(gstin);
      await tester.enterText(gstin, '32ABCDE1234F0Z5');
      // The fixed bottom bar is always on screen.
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save Quarry'));
      await tester.pump();

      expect(find.text('Enter a valid 15-character GSTIN'), findsOneWidget);
      expect(find.text('Add Quarry'), findsOneWidget);
    });
  });
}
