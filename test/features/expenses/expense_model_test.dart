import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/expenses/model/expense.dart';

void main() {
  final now = DateTime(2026, 11, 11);

  Expense makeExpense({
    ExpenseCategory category = ExpenseCategory.fuel,
    double amount = 0,
    double hours = 0,
    double hourlyRate = 0,
    double? quantity,
    double? rate,
  }) => Expense(
    id: 'e1',
    category: category,
    spentAt: now,
    createdAt: now,
    amount: amount,
    hours: hours,
    hourlyRate: hourlyRate,
    quantity: quantity,
    rate: rate,
  );

  // ── ExpenseCategory.padhaar ───────────────────────────────────────────────

  group('ExpenseCategory.padhaar', () {
    test('fromName returns padhaar for the string "padhaar"', () {
      expect(ExpenseCategory.fromName('padhaar'), ExpenseCategory.padhaar);
    });

    test('fromName for unknown string still returns others', () {
      expect(ExpenseCategory.fromName('unknown'), ExpenseCategory.others);
      expect(ExpenseCategory.fromName(null), ExpenseCategory.others);
    });

    test('padhaar is not hourlyRated', () {
      expect(ExpenseCategory.padhaar.hourlyRated, isFalse);
    });

    test('padhaar is quantityRated', () {
      expect(ExpenseCategory.padhaar.quantityRated, isTrue);
    });

    test('no other category is quantityRated', () {
      for (final c in ExpenseCategory.values) {
        if (c == ExpenseCategory.padhaar) continue;
        expect(
          c.quantityRated,
          isFalse,
          reason: '${c.name} should not be quantityRated',
        );
      }
    });

    test('padhaar has a non-empty label', () {
      expect(ExpenseCategory.padhaar.label, isNotEmpty);
      expect(ExpenseCategory.padhaar.label, 'Padhaar');
    });
  });

  // ── computeAmount for Padhaar ─────────────────────────────────────────────

  group('Expense.computeAmount — padhaar', () {
    test('quantity × rate gives the total', () {
      expect(
        Expense.computeAmount(
          category: ExpenseCategory.padhaar,
          amount: 0,
          hours: 0,
          hourlyRate: 0,
          quantity: 5,
          rate: 200,
        ),
        1000,
      );
    });

    test('fractional quantity and rate round-trips correctly', () {
      expect(
        Expense.computeAmount(
          category: ExpenseCategory.padhaar,
          amount: 0,
          hours: 0,
          hourlyRate: 0,
          quantity: 2.5,
          rate: 100,
        ),
        250,
      );
    });

    test('null quantity gives 0', () {
      expect(
        Expense.computeAmount(
          category: ExpenseCategory.padhaar,
          amount: 999,
          hours: 0,
          hourlyRate: 0,
          quantity: null,
          rate: 100,
        ),
        0,
      );
    });

    test('null rate gives 0', () {
      expect(
        Expense.computeAmount(
          category: ExpenseCategory.padhaar,
          amount: 999,
          hours: 0,
          hourlyRate: 0,
          quantity: 5,
          rate: null,
        ),
        0,
      );
    });

    test('padhaar does not use the amount field', () {
      // If an amount were mistakenly passed it must be ignored.
      expect(
        Expense.computeAmount(
          category: ExpenseCategory.padhaar,
          amount: 9999,
          hours: 0,
          hourlyRate: 0,
          quantity: 3,
          rate: 100,
        ),
        300,
      );
    });
  });

  // ── computeAmount — existing categories unaffected ───────────────────────

  group('Expense.computeAmount — existing categories', () {
    test('hourly category uses hours × rate, ignores quantity/rate', () {
      expect(
        Expense.computeAmount(
          category: ExpenseCategory.tipper,
          amount: 0,
          hours: 4,
          hourlyRate: 500,
          quantity: 99,
          rate: 999,
        ),
        2000,
      );
    });

    test('plain category uses amount, ignores everything else', () {
      expect(
        Expense.computeAmount(
          category: ExpenseCategory.fuel,
          amount: 1500,
          hours: 10,
          hourlyRate: 100,
          quantity: 5,
          rate: 200,
        ),
        1500,
      );
    });
  });

  // ── toJson / fromJson round-trip ──────────────────────────────────────────

  group('Expense toJson / fromJson', () {
    test('padhaar expense with quantity and rate round-trips correctly', () {
      final original = makeExpense(
        category: ExpenseCategory.padhaar,
        quantity: 10,
        rate: 150,
      );
      final decoded = Expense.fromJson(original.toJson());

      expect(decoded.category, ExpenseCategory.padhaar);
      expect(decoded.quantity, 10);
      expect(decoded.rate, 150);
      expect(decoded.amount, original.amount);
    });

    test(
      'a non-padhaar expense with null quantity/rate round-trips correctly',
      () {
        final original = makeExpense(
          category: ExpenseCategory.fuel,
          amount: 500,
        );
        final decoded = Expense.fromJson(original.toJson());

        expect(decoded.quantity, isNull);
        expect(decoded.rate, isNull);
        expect(decoded.amount, 500);
      },
    );

    test('fromJson with absent quantity/rate keys gives null', () {
      final json = {
        'id': 'e2',
        'category': 'padhaar',
        'title': '',
        'amount': 300.0,
        'hours': 0.0,
        'hourlyRate': 0.0,
        'notes': '',
        'billImagePath': '',
        'spentAt': now.toIso8601String(),
        'createdAt': now.toIso8601String(),
        'labourId': '',
        'otHours': 0.0,
        // quantity and rate deliberately absent (simulates old data)
      };
      final decoded = Expense.fromJson(json);
      expect(decoded.quantity, isNull);
      expect(decoded.rate, isNull);
    });
  });

  // ── copyWith sentinel behaviour ───────────────────────────────────────────

  group('Expense.copyWith', () {
    test('omitting quantity/rate keeps the existing values', () {
      final original = makeExpense(
        category: ExpenseCategory.padhaar,
        quantity: 5,
        rate: 200,
      );
      final copy = original.copyWith(amount: 1000);
      expect(copy.quantity, 5);
      expect(copy.rate, 200);
    });

    test('passing quantity: null explicitly clears the field', () {
      final original = makeExpense(
        category: ExpenseCategory.padhaar,
        quantity: 5,
        rate: 200,
      );
      final copy = original.copyWith(quantity: null, rate: null);
      expect(copy.quantity, isNull);
      expect(copy.rate, isNull);
    });

    test('switching category preserves other fields', () {
      final original = makeExpense(
        category: ExpenseCategory.padhaar,
        quantity: 5,
      );
      final copy = original.copyWith(category: ExpenseCategory.fuel);
      expect(copy.category, ExpenseCategory.fuel);
      // quantity stays on the model (the form clears it at save time)
      expect(copy.quantity, 5);
    });
  });

  // ── isPadhaar / hasBillImage helpers ─────────────────────────────────────

  group('Expense helpers', () {
    test('isPadhaar is true only for padhaar category', () {
      expect(makeExpense(category: ExpenseCategory.padhaar).isPadhaar, isTrue);
      expect(makeExpense(category: ExpenseCategory.fuel).isPadhaar, isFalse);
    });

    test('hasBillImage reflects whether billImagePath is non-empty', () {
      final withPhoto = Expense(
        id: 'e3',
        category: ExpenseCategory.fuel,
        billImagePath: '/data/photo.jpg',
        spentAt: now,
        createdAt: now,
      );
      expect(withPhoto.hasBillImage, isTrue);
      expect(makeExpense().hasBillImage, isFalse);
    });
  });
}
