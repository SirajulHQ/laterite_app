import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/admin/utils/admin_validators.dart';
import 'package:quarry_manager/features/auth/utils/password_validator.dart';

void main() {
  // ── validateNewPassword (shared strength rule) ───────────────────────────
  group('validateNewPassword', () {
    test('a fully valid password is accepted', () {
      expect(validateNewPassword('Secret@1'), isNull);
      expect(validateNewPassword('Pass1word!'), isNull);
      expect(validateNewPassword('a1!aaaaa'), isNull);
    });

    test('empty is rejected', () {
      expect(validateNewPassword(''), isNotNull);
      expect(validateNewPassword(null), isNotNull);
    });

    test('shorter than 8 characters is rejected', () {
      expect(validateNewPassword('Ab1!'), isNotNull);
      expect(validateNewPassword('Ab1!zzz'), isNotNull);
    });

    test('exactly 8 characters with all rules met is accepted', () {
      // 8 chars: letter + digit + symbol + 5 more letters
      expect(validateNewPassword('Secret@1'), isNull);
    });

    test('a password with a space is rejected', () {
      expect(validateNewPassword('Secret @1'), isNotNull);
      expect(validateNewPassword(' Secret@1'), isNotNull);
    });

    test('no letter is rejected', () {
      expect(validateNewPassword('12345678!'), isNotNull);
    });

    test('no digit is rejected', () {
      expect(validateNewPassword('Secret@@@'), isNotNull);
    });

    test('no symbol is rejected', () {
      // All letters and digits but no symbol.
      expect(validateNewPassword('Secret123'), isNotNull);
    });

    test('all numeric is rejected (no letter, no symbol)', () {
      expect(validateNewPassword('12345678'), isNotNull);
    });
  });

  // ── passwordChangeError (cross-field wrapper) ────────────────────────────
  group('passwordChangeError', () {
    test('a fully valid change returns null', () {
      final error = passwordChangeError(
        currentPassword: 'OldPass1!',
        newPassword: 'NewPass1!',
        confirmPassword: 'NewPass1!',
      );
      expect(error, isNull);
    });

    test('an empty current password is flagged first', () {
      final error = passwordChangeError(
        currentPassword: '',
        newPassword: 'NewPass1!',
        confirmPassword: 'NewPass1!',
      );
      expect(error, 'Enter your current password.');
    });

    test(
      'a new password that fails strength is flagged before the differs-from-current check',
      () {
        // 'Secret123' has no symbol — rejected before the same-as-current check.
        final error = passwordChangeError(
          currentPassword: 'Secret123',
          newPassword: 'Secret123',
          confirmPassword: 'Secret123',
        );
        expect(error, isNotNull);
        expect(
          error,
          isNot('New password must be different from your current password.'),
        );
      },
    );

    test('a new password identical to the current one is rejected', () {
      final error = passwordChangeError(
        currentPassword: 'OldPass1!',
        newPassword: 'OldPass1!',
        confirmPassword: 'OldPass1!',
      );
      expect(
        error,
        'New password must be different from your current password.',
      );
    });

    test('a confirmation that does not match the new password is rejected', () {
      final error = passwordChangeError(
        currentPassword: 'OldPass1!',
        newPassword: 'NewPass1!',
        confirmPassword: 'NewPass2!',
      );
      expect(error, 'Passwords do not match.');
    });

    test('mismatch is only reported once the earlier checks pass', () {
      final error = passwordChangeError(
        currentPassword: '',
        newPassword: 'NewPass1!',
        confirmPassword: 'different',
      );
      expect(error, 'Enter your current password.');
    });
  });

  // ── admin_validators.dart re-exports kMinPasswordLength ─────────────────
  test('kMinPasswordLength is 8', () {
    expect(kMinPasswordLength, 8);
  });
}
