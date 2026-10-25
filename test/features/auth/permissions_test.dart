import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/features/auth/controller/auth_controller.dart';
import 'package:laterite_app/features/auth/controller/auth_scope.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/auth/model/permissions.dart';

AuthSession _session(AppRole role) => AuthSession(
  userId: 'u1',
  name: 'Test',
  phone: '9000000000',
  role: role,
  quarryId: 'q1',
  quarryName: 'Quarry',
);

void main() {
  group('Permissions.fromSession', () {
    test('superuser can write and is neither admin nor read-only', () {
      final p = Permissions.fromSession(_session(AppRole.superuser));
      expect(p.canWrite, isTrue);
      expect(p.isAdmin, isFalse);
      expect(p.isReadOnly, isFalse);
    });

    test('user (read-only role) cannot write and is read-only', () {
      final p = Permissions.fromSession(_session(AppRole.user));
      expect(p.canWrite, isFalse);
      expect(p.isAdmin, isFalse);
      expect(p.isReadOnly, isTrue);
    });

    test('admin cannot write and is not read-only', () {
      final p = Permissions.fromSession(_session(AppRole.admin));
      expect(p.canWrite, isFalse);
      expect(p.isAdmin, isTrue);
      expect(p.isReadOnly, isFalse);
    });

    test('a null session (signed out) resolves to the no-write state', () {
      final p = Permissions.fromSession(null);
      expect(p.canWrite, isFalse);
      expect(p.isAdmin, isFalse);
      expect(p.isReadOnly, isFalse);
    });
  });

  group('Permissions.of', () {
    testWidgets('reads the session from the nearest AuthScope', (
      tester,
    ) async {
      late BuildContext captured;
      await tester.pumpWidget(
        AuthScope(
          controller: AuthController.forTesting(_session(AppRole.user)),
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                captured = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      expect(Permissions.of(captured).canWrite, isFalse);
      expect(Permissions.of(captured).isReadOnly, isTrue);
    });

    testWidgets('a superuser session resolves to canWrite', (tester) async {
      late BuildContext captured;
      await tester.pumpWidget(
        AuthScope(
          controller: AuthController.forTesting(_session(AppRole.superuser)),
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                captured = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      expect(Permissions.of(captured).canWrite, isTrue);
    });
  });

  test('PermissionDenied.toString is the user-facing sentence', () {
    expect(const PermissionDenied().toString(), 'You have read-only access.');
  });
}
