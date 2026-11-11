import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/features/admin/utils/admin_validators.dart';

void main() {
  group('validateRequiredAdminPhone', () {
    test('a valid 10-digit number starting 6-9 is accepted', () {
      expect(validateRequiredAdminPhone('9876543210'), isNull);
    });

    test('a number with spaces/dashes/+91 is still accepted', () {
      expect(validateRequiredAdminPhone('+91 98765 43210'), isNull);
      expect(validateRequiredAdminPhone('098765 43210'), isNull);
    });

    test('empty is rejected', () {
      expect(validateRequiredAdminPhone(''), isNotNull);
      expect(validateRequiredAdminPhone(null), isNotNull);
    });

    test('a number starting 0-5 is rejected', () {
      expect(validateRequiredAdminPhone('5876543210'), isNotNull);
    });

    test('too few or too many digits are rejected', () {
      expect(validateRequiredAdminPhone('98765'), isNotNull);
      expect(validateRequiredAdminPhone('987654321099'), isNotNull);
    });
  });

  group('validateOptionalAdminPhone', () {
    test('blank is accepted (it is optional)', () {
      expect(validateOptionalAdminPhone(''), isNull);
      expect(validateOptionalAdminPhone(null), isNull);
    });

    test('a valid number is accepted', () {
      expect(validateOptionalAdminPhone('9876543210'), isNull);
    });

    test('an invalid, non-blank number is still rejected', () {
      expect(validateOptionalAdminPhone('12345'), isNotNull);
    });
  });

  // validateTempPassword was removed and replaced by validateNewPassword.
  // Tests for validateNewPassword live in password_validator_test.dart.
  group('validateNewPassword (admin-set passwords)', () {
    test('a compliant password is accepted', () {
      expect(validateNewPassword('Secret@1'), isNull);
    });

    test('shorter than 8 characters is rejected', () {
      expect(validateNewPassword('Ab1!'), isNotNull);
    });

    test('no symbol is rejected', () {
      expect(validateNewPassword('Secret123'), isNotNull);
    });

    test('a space is rejected', () {
      expect(validateNewPassword('Secret 1!'), isNotNull);
    });

    test('empty / null is rejected', () {
      expect(validateNewPassword(''), isNotNull);
      expect(validateNewPassword(null), isNotNull);
    });

    test('a long compliant password is accepted', () {
      expect(validateNewPassword('a-very-long-temporary-password-1!'), isNull);
    });
  });
}
