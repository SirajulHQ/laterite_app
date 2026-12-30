import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/utils/decimal_math.dart';
import 'package:quarry_manager/features/expenses/model/expense.dart';

void main() {
  group('DecimalMath.roundHalfUp', () {
    test('rounds exact halves up', () {
      expect(DecimalMath.roundHalfUp(26.375, 2), 26.38);
      expect(DecimalMath.roundHalfUp(0.125, 2), 0.13);
      expect(DecimalMath.roundHalfUp(1.5, 0), 2);
      expect(DecimalMath.roundHalfUp(2.5, 0), 3, reason: 'not banker\'s');
    });

    test('rounds a half that a double stores just below', () {
      // 2.675 is 2.67499999999999982... as a double; typed as 2.675 it is a
      // half and rounds up.
      expect(DecimalMath.roundHalfUp(2.675, 2), 2.68);
      expect(DecimalMath.roundHalfUp(1.005, 2), 1.01);
    });

    test('leaves values that already fit, and rounds down below the half', () {
      expect(DecimalMath.roundHalfUp(12.34, 2), 12.34);
      expect(DecimalMath.roundHalfUp(12.344, 2), 12.34);
      expect(DecimalMath.roundHalfUp(5, 4), 5);
      expect(DecimalMath.roundHalfUp(0, 2), 0);
    });

    test('is symmetric for negatives (half away from zero)', () {
      expect(DecimalMath.roundHalfUp(-26.375, 2), -26.38);
      expect(DecimalMath.roundHalfUp(-2.344, 2), -2.34);
    });

    test('handles exponent-form doubles and non-finite values', () {
      expect(DecimalMath.roundHalfUp(1e-7, 2), 0);
      expect(DecimalMath.roundHalfUp(1e21, 2), closeTo(1e21, 1e7));
      expect(DecimalMath.roundHalfUp(double.nan, 2).isNaN, isTrue);
      expect(DecimalMath.roundHalfUp(double.infinity, 2), double.infinity);
    });
  });

  group('DecimalMath.toPlainString', () {
    test('no grouping, no trailing zeros', () {
      expect(DecimalMath.toPlainString(5, maxPlaces: 4), '5');
      expect(DecimalMath.toPlainString(2.5, maxPlaces: 4), '2.5');
      expect(DecimalMath.toPlainString(1234.5678, maxPlaces: 4), '1234.5678');
      expect(DecimalMath.toPlainString(10.55, maxPlaces: 2), '10.55');
      expect(DecimalMath.toPlainString(0.05, maxPlaces: 2), '0.05');
      expect(DecimalMath.toPlainString(0, maxPlaces: 2), '0');
    });

    test('rounds half up at the limit', () {
      expect(DecimalMath.toPlainString(2.675, maxPlaces: 2), '2.68');
      expect(DecimalMath.toPlainString(1.00005, maxPlaces: 4), '1.0001');
    });

    test('parses back to the same number', () {
      for (final v in [5.0, 2.5, 1234.5678, 0.009, 10.55, 100000.0]) {
        expect(
          double.parse(DecimalMath.toPlainString(v, maxPlaces: 4)),
          DecimalMath.roundHalfUp(v, 4),
        );
      }
    });
  });

  group('Padhaar amount (quantity x rate, half-up to 2 decimals)', () {
    double amount(double? q, double? r) => Expense.padhaarAmount(q, r);

    test('26.375 rounds up to 26.38', () {
      // 2.5 x 10.55 is exactly 26.375, a half-paisa.
      expect(amount(2.5, 10.55), 26.38);
    });

    test('a product that double math leaves at 0.13499999999999998 rounds '
        'to 0.14', () {
      // Guard: the raw double product really is below the half.
      expect(0.009 * 15 < 0.135, isTrue, reason: 'raw double math is off');
      expect(amount(0.009, 15), 0.14);
    });

    test('more doubles that land just below a half-paisa', () {
      expect(0.011 * 25 < 0.275, isTrue);
      expect(amount(0.011, 25), 0.28);
      expect(0.011 * 5 < 0.055, isTrue);
      expect(amount(0.011, 5), 0.06);
      expect(0.015 * 11 < 0.165, isTrue);
      expect(amount(0.015, 11), 0.17);
    });

    test('whole and simple values are unchanged', () {
      expect(amount(5, 200), 1000);
      expect(amount(2.5, 100), 250);
      expect(amount(3, 100), 300);
      expect(amount(12.5, 40), 500);
    });

    test('quantity is rounded to 4 decimals before multiplying', () {
      // 1.00005 -> 1.0001 (half up), x 100 = 100.01.
      expect(amount(1.00005, 100), 100.01);
      // 1.00004 -> 1.0000 -> 100.
      expect(amount(1.00004, 100), 100);
    });

    test('rate is rounded to 2 decimals before multiplying', () {
      // 10.555 -> 10.56 (half up), x 3 = 31.68.
      expect(amount(3, 10.555), 31.68);
    });

    test('null, missing or non-finite factors give 0', () {
      expect(amount(null, 10), 0);
      expect(amount(10, null), 0);
      expect(amount(double.nan, 10), 0);
      expect(amount(10, double.infinity), 0);
    });

    test('computeAmount routes padhaar through it and ignores amount', () {
      expect(
        Expense.computeAmount(
          category: ExpenseCategory.padhaar,
          amount: 9999,
          hours: 0,
          hourlyRate: 0,
          quantity: 0.009,
          rate: 15,
        ),
        0.14,
      );
    });

    test('hourly and plain categories are untouched', () {
      expect(
        Expense.computeAmount(
          category: ExpenseCategory.tipper,
          amount: 0,
          hours: 2.5,
          hourlyRate: 400,
        ),
        1000,
      );
      expect(
        Expense.computeAmount(
          category: ExpenseCategory.fuel,
          amount: 1500.5,
          hours: 0,
          hourlyRate: 0,
        ),
        1500.5,
      );
    });
  });
}
