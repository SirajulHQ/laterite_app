import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/features/auth/utils/password_validator.dart';

void main() {
  group('passwordChangeError', () {
    test('a fully valid change returns null', () {
      final error = passwordChangeError(
        currentPassword: 'oldpass1',
        newPassword: 'newpass123',
        confirmPassword: 'newpass123',
      );
      expect(error, isNull);
    });

    test('an empty current password is flagged first', () {
      final error = passwordChangeError(
        currentPassword: '',
        newPassword: 'newpass123',
        confirmPassword: 'newpass123',
      );
      expect(error, 'Enter your current password.');
    });

    test('a new password shorter than 8 characters is rejected', () {
      final error = passwordChangeError(
        currentPassword: 'oldpass1',
        newPassword: 'short1',
        confirmPassword: 'short1',
      );
      expect(error, 'New password must be at least 8 characters.');
    });

    test('exactly 8 characters is accepted (boundary)', () {
      final error = passwordChangeError(
        currentPassword: 'oldpass1',
        newPassword: '12345678',
        confirmPassword: '12345678',
      );
      expect(error, isNull);
    });

    test('a new password identical to the current one is rejected', () {
      final error = passwordChangeError(
        currentPassword: 'samepass1',
        newPassword: 'samepass1',
        confirmPassword: 'samepass1',
      );
      expect(
        error,
        'New password must be different from your current password.',
      );
    });

    test('a confirmation that does not match the new password is rejected', () {
      final error = passwordChangeError(
        currentPassword: 'oldpass1',
        newPassword: 'newpass123',
        confirmPassword: 'newpass124',
      );
      expect(error, 'Passwords do not match.');
    });

    test(
      'length is checked before the differs-from-current check, for a '
      'short password that also happens to equal the current one',
      () {
        final error = passwordChangeError(
          currentPassword: 'short1',
          newPassword: 'short1',
          confirmPassword: 'short1',
        );
        expect(error, 'New password must be at least 8 characters.');
      },
    );

    test('mismatch is only reported once the earlier checks pass', () {
      final error = passwordChangeError(
        currentPassword: '',
        newPassword: 'newpass123',
        confirmPassword: 'doesnotmatch',
      );
      expect(error, 'Enter your current password.');
    });
  });
}
