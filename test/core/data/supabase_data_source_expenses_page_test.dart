import 'package:flutter_test/flutter_test.dart';
import 'package:quarry_manager/core/data/supabase_mapper.dart';
import 'package:quarry_manager/features/expenses/model/expense.dart';

/// Row-mapping tests for [SupabaseRowMapper.expenseFromRow].
void main() {
  /// A full PostgREST row with every column of public.expenses (0003 + 0018).
  Map<String, dynamic> postgrestRow({
    String id = 'exp-1',
    String category = 'fuel',
    Object? title = 'Diesel - 40L',
    Object amount = 3800.0,
    Object hours = 0,
    Object hourlyRate = 0,
    Object? notes = 'Bill no 118',
    Object? billImagePath = '',
    String spentAt = '2026-11-15T09:20:00.000Z',
    Object? labourId,
    Object otHours = 0,
    Object? quantity,
    Object? rate,
  }) => <String, dynamic>{
    'id': id,
    // Columns the client has no business reading.
    'quarry_id': 'quarry-1',
    'created_at': '2026-11-15T09:21:00.000Z',
    'deleted_at': null,
    'deleted_by': null,
    // The real payload.
    'category': category,
    'title': title,
    'amount': amount,
    'hours': hours,
    'hourly_rate': hourlyRate,
    'notes': notes,
    'bill_image_path': billImagePath,
    'spent_at': spentAt,
    'labour_id': labourId,
    'ot_hours': otHours,
    'quantity': quantity,
    'rate': rate,
  };

  group('SupabaseRowMapper.expenseFromRow', () {
    test('maps a real snake_case PostgREST row for Expense.fromJson', () {
      final mapped = SupabaseRowMapper.expenseFromRow(postgrestRow());

      expect(mapped['id'], 'exp-1');
      expect(mapped['category'], 'fuel');
      expect(mapped['title'], 'Diesel - 40L');
      expect(mapped['amount'], 3800.0);
      expect(mapped['notes'], 'Bill no 118');
      expect(mapped['hourlyRate'], 0);
      expect(mapped['otHours'], 0);

      expect(
        DateTime.parse(mapped['spentAt'] as String).isUtc,
        false,
        reason: 'should be local time, not UTC',
      );

      final e = Expense.fromJson(mapped);
      expect(e.id, 'exp-1');
      expect(e.category, ExpenseCategory.fuel);
      expect(e.title, 'Diesel - 40L');
      expect(e.amount, 3800.0);
      expect(e.notes, 'Bill no 118');
      expect(e.labourId, '');
      expect(e.quantity, isNull);
      expect(e.rate, isNull);
      // Same instant, whatever the device timezone is.
      expect(e.spentAt.toUtc(), DateTime.utc(2026, 11, 15, 9, 20));
      expect(e.createdAt.toUtc(), DateTime.utc(2026, 11, 15, 9, 21));
    });

    test(
      'a Padhaar row keeps quantity and rate, and amount = quantity x rate',
      () {
        final mapped = SupabaseRowMapper.expenseFromRow(
          postgrestRow(
            id: 'exp-padhaar',
            category: 'padhaar',
            title: '',
            amount: 1000.0,
            quantity: 4,
            rate: 250.0,
          ),
        );

        expect(mapped['quantity'], 4);
        expect(mapped['rate'], 250.0);

        final e = Expense.fromJson(mapped);
        expect(e.category, ExpenseCategory.padhaar);
        expect(e.isPadhaar, isTrue);
        expect(e.quantity, 4.0);
        expect(e.rate, 250.0);
        expect(e.amount, 1000.0);
        expect(e.amount, e.quantity! * e.rate!);
        expect(
          Expense.computeAmount(
            category: ExpenseCategory.padhaar,
            amount: 0,
            hours: 0,
            hourlyRate: 0,
            quantity: e.quantity,
            rate: e.rate,
          ),
          e.amount,
        );
      },
    );

    test('a Padhaar amount equals quantity x rate for fractional values', () {
      final e = Expense.fromJson(
        SupabaseRowMapper.expenseFromRow(
          postgrestRow(
            category: 'padhaar',
            amount: 301.25,
            quantity: 2.5,
            rate: 120.5,
          ),
        ),
      );
      expect(e.amount, e.quantity! * e.rate!);
    });

    test('a salary row keeps labour_id and ot_hours', () {
      final e = Expense.fromJson(
        SupabaseRowMapper.expenseFromRow(
          postgrestRow(
            id: 'exp-salary',
            category: 'salary',
            title: 'Ramesh',
            amount: 1500.0,
            hourlyRate: 100.0,
            labourId: 'labour-9',
            otHours: 2.5,
          ),
        ),
      );
      expect(e.category, ExpenseCategory.salary);
      expect(e.isSalary, isTrue);
      expect(e.labourId, 'labour-9');
      expect(e.otHours, 2.5);
      expect(e.hourlyRate, 100.0);
      expect(e.title, 'Ramesh');
    });

    test('an hourly row keeps hours and hourly_rate', () {
      final e = Expense.fromJson(
        SupabaseRowMapper.expenseFromRow(
          postgrestRow(
            category: 'tipper',
            title: '',
            amount: 2400.0,
            hours: 6,
            hourlyRate: 400,
          ),
        ),
      );
      expect(e.category, ExpenseCategory.tipper);
      expect(e.hours, 6.0);
      expect(e.hourlyRate, 400.0);
      expect(e.amount, e.hours * e.hourlyRate);
    });

    test('null and empty optional columns become empty strings / null', () {
      final e = Expense.fromJson(
        SupabaseRowMapper.expenseFromRow(
          postgrestRow(
            title: null,
            notes: null,
            billImagePath: null,
            labourId: null,
            quantity: null,
            rate: null,
          ),
        ),
      );
      expect(e.title, '');
      expect(e.notes, '');
      expect(e.billImagePath, '');
      expect(e.hasBillImage, isFalse);
      expect(e.labourId, '');
      expect(e.quantity, isNull);
      expect(e.rate, isNull);
    });

    test('every expense_category value round-trips, Padhaar included', () {
      for (final category in ExpenseCategory.values) {
        final e = Expense.fromJson(
          SupabaseRowMapper.expenseFromRow(
            postgrestRow(id: 'exp-${category.name}', category: category.name),
          ),
        );
        expect(e.category, category);
      }
    });

    test('an amount sent as an int still parses as a double', () {
      final e = Expense.fromJson(
        SupabaseRowMapper.expenseFromRow(postgrestRow(amount: 2500)),
      );
      expect(e.amount, 2500.0);
    });

    test('a 23:50 spent_at keeps its own local day after mapping', () {
      final lateEvening = DateTime(2026, 3, 5, 23, 50);
      final e = Expense.fromJson(
        SupabaseRowMapper.expenseFromRow(
          postgrestRow(spentAt: lateEvening.toUtc().toIso8601String()),
        ),
      );
      expect(e.spentAt, lateEvening);
      expect(e.spentAt.day, 5);
    });
  });
}
