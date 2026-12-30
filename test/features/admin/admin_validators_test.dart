import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/admin/utils/admin_validators.dart';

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

  group('validateOptionalGstin', () {
    const error = 'Enter a valid 15-character GSTIN';

    test('blank values are accepted', () {
      expect(validateOptionalGstin(null), isNull);
      expect(validateOptionalGstin(''), isNull);
      expect(validateOptionalGstin('   '), isNull);
    });

    test('valid lowercase and trimmed values are accepted', () {
      expect(validateOptionalGstin('22aaaaa0000a1z5'), isNull);
      expect(validateOptionalGstin('  22AAAAA0000A1Z5  '), isNull);
    });

    test('malformed GSTIN values are rejected', () {
      expect(validateOptionalGstin('22AAAAA0000A1Z'), error);
      expect(validateOptionalGstin('22AAAAA0000A1X5'), error);
    });

    test('zero is forbidden in the entity-code position', () {
      expect(validateOptionalGstin('22AAAAA0000A0Z5'), error);
    });
  });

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
