import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/utils/list_filter.dart';

void main() {
  group('matchesQuery', () {
    test('matches a substring of any field', () {
      expect(matchesQuery('alp', ['Alpha Traders', '9847012345']), isTrue);
      expect(matchesQuery('4701', ['Alpha Traders', '9847012345']), isTrue);
      expect(matchesQuery('rad', ['Alpha Traders']), isTrue);
    });

    test('is case-insensitive on both sides', () {
      expect(matchesQuery('ALPHA', ['alpha traders']), isTrue);
      expect(matchesQuery('alpha', ['ALPHA TRADERS']), isTrue);
      expect(matchesQuery('AlPhA', ['aLpHa']), isTrue);
    });

    test('trims the query', () {
      expect(matchesQuery('  alpha  ', ['Alpha Traders']), isTrue);
      expect(matchesQuery('\talpha\n', ['Alpha Traders']), isTrue);
    });

    test('keeps spaces inside the query', () {
      expect(matchesQuery('alpha tr', ['Alpha Traders']), isTrue);
      expect(matchesQuery('alpha  tr', ['Alpha Traders']), isFalse);
    });

    test('an empty or blank query matches everything', () {
      expect(matchesQuery('', ['Alpha Traders']), isTrue);
      expect(matchesQuery('   ', ['Alpha Traders']), isTrue);
      expect(matchesQuery('', const []), isTrue);
      expect(matchesQuery('  ', [null, '']), isTrue);
    });

    test('a query that is in no field does not match', () {
      expect(matchesQuery('zzz', ['Alpha Traders', '9847012345']), isFalse);
      expect(matchesQuery('zzz', const []), isFalse);
    });

    test('skips null fields and empty fields', () {
      expect(matchesQuery('alpha', [null, '', 'Alpha']), isTrue);
      expect(matchesQuery('alpha', [null, '']), isFalse);
    });

    test('does not match across two fields', () {
      expect(
        matchesQuery('traders 98', ['Alpha Traders', '9847012345']),
        isFalse,
      );
    });
  });

  group('normalizeDigits', () {
    test('keeps a plain number as it is', () {
      expect(normalizeDigits('9847012345'), '9847012345');
    });

    test('ignores spaces and dashes', () {
      expect(normalizeDigits('98470 12345'), '9847012345');
      expect(normalizeDigits('98470-12345'), '9847012345');
      expect(normalizeDigits(' 98470 - 12345 '), '9847012345');
    });

    test('drops a leading +91', () {
      expect(normalizeDigits('+919847012345'), '9847012345');
      expect(normalizeDigits('+91 98470 12345'), '9847012345');
      expect(normalizeDigits('+91-98470-12345'), '9847012345');
      expect(normalizeDigits('  +91 9847012345'), '9847012345');
    });

    test('drops a +91 written with a space after the plus sign', () {
      expect(normalizeDigits('+ 91 98470 12345'), '9847012345');
    });

    test('keeps a 91 that is not a leading +91', () {
      expect(normalizeDigits('9198470'), '9198470');
      expect(normalizeDigits('91'), '91');
      expect(normalizeDigits('98470 91 345'), '9847091345');
    });

    test('drops any other non-digit character', () {
      expect(normalizeDigits('(98470) 12345'), '9847012345');
      expect(normalizeDigits('98470.12345'), '9847012345');
    });

    test('the same number written three ways is equal', () {
      final a = normalizeDigits('+91 98470 12345');
      final b = normalizeDigits('98470-12345');
      final c = normalizeDigits('9847012345');
      expect(a, b);
      expect(b, c);
    });

    test('separators only, and +91 alone, give an empty string', () {
      expect(normalizeDigits(''), '');
      expect(normalizeDigits('  '), '');
      expect(normalizeDigits('-'), '');
      expect(normalizeDigits('+91'), '');
      expect(normalizeDigits('+91 '), '');
    });
  });

  group('normalizeAlnum', () {
    test('ignores dashes and spaces', () {
      expect(normalizeAlnum('KL-07-AB-1234'), 'kl07ab1234');
      expect(normalizeAlnum('KL 07 AB 1234'), 'kl07ab1234');
      expect(normalizeAlnum('KL-07 AB-1234'), 'kl07ab1234');
    });

    test('is lower case', () {
      expect(normalizeAlnum('KL07AB1234'), 'kl07ab1234');
      expect(normalizeAlnum('kl07ab1234'), 'kl07ab1234');
    });

    test('plates written differently are equal', () {
      expect(normalizeAlnum('KL-07-AB-1234'), normalizeAlnum('kl07ab1234'));
      expect(normalizeAlnum('KL-07-AB-1234'), normalizeAlnum('KL07 AB 1234'));
    });

    test('drops dots, slashes and other punctuation too', () {
      expect(normalizeAlnum('KL/07.AB-12_34'), 'kl07ab1234');
    });

    test('keeps letters of other scripts and digits', () {
      expect(normalizeAlnum('കെഎൽ 07'), 'കെഎൽ07');
    });

    test('a partial query is a substring of the normalised plate', () {
      final plate = normalizeAlnum('KL-07-AB-1234');
      expect(plate.contains(normalizeAlnum('07 ab')), isTrue);
      expect(plate.contains(normalizeAlnum('KL-07')), isTrue);
      expect(plate.contains(normalizeAlnum('1235')), isFalse);
    });

    test('empty and punctuation-only input give an empty string', () {
      expect(normalizeAlnum(''), '');
      expect(normalizeAlnum(' - '), '');
    });
  });
}
