import 'package:flutter_test/flutter_test.dart';
import 'package:quarry_manager/core/data/supabase_mapper.dart';
import 'package:quarry_manager/features/labour/model/labour.dart';
import 'package:quarry_manager/features/labour/model/labour_filters.dart';
import 'package:quarry_manager/features/labour/model/payroll_summary.dart';
import 'package:quarry_manager/features/labour/model/wage_type.dart';

void main() {
  test('wage type uses the exact per_load wire value', () {
    expect(WageType.perLoad.wireName, 'per_load');
    expect(WageType.fromWire('per_load'), WageType.perLoad);
    expect(WageType.fromWire('unknown'), WageType.daily);
  });

  test('Labour parses canonical, legacy, numeric-string and role defaults', () {
    final worker = Labour.fromJson({
      'id': 'l1',
      'name': 'A',
      'role': '',
      'wage_type': 'per_load',
      'wage_rate': '125.50',
      'wage_effective_from': '2026-10-24',
      'salary': '900',
      'ot_hours': '1.5',
      'ot_rate': '40',
      'created_at': '2026-10-24T00:00:00Z',
    });

    expect(worker.role, 'Other');
    expect(worker.wageType, WageType.perLoad);
    expect(worker.wageRate, 125.5);
    expect(worker.wageEffectiveFrom, DateTime(2026, 10, 24));
    expect(worker.salary, 900);
    expect(worker.otHours, 1.5);
    expect(worker.legacyOtOpeningHours, 1.5);
  });

  test('invalid and non-finite numeric input falls back safely', () {
    final worker = Labour.fromJson({
      'id': 'l1',
      'name': 'A',
      'wageRate': 'NaN',
      'salary': 'not-a-number',
      'createdAt': 'bad-date',
    });
    expect(worker.wageRate, 0);
    expect(worker.salary, 0);
    expect(worker.createdAt, DateTime.fromMillisecondsSinceEpoch(0));
  });

  test('SalaryPayment keeps old constructor and parses canonical fields', () {
    final old = SalaryPayment(
      id: 'p0',
      amount: 10,
      paidAt: DateTime(2026, 1, 1),
    );
    expect(old.labourId, isEmpty);
    expect(old.settlesThrough, isNull);

    final parsed = SalaryPayment.fromJson({
      'id': 'p1',
      'labour_id': 'l1',
      'amount': '12.25',
      'paid_at': '2026-10-24T12:00:00Z',
      'settles_through': '2026-10-24',
      'created_at': '2026-10-24T12:01:00Z',
    });
    expect(parsed.labourId, 'l1');
    expect(parsed.amount, 12.25);
    expect(parsed.settlesThrough, DateTime(2026, 10, 24));
    expect(parsed.createdAt, isNotNull);
  });

  test('payroll summary exposes ingredient and header totals', () {
    PayrollSummary row(String id, double pending) => PayrollSummary.fromJson({
      'labour_id': id,
      'labour_name': id,
      'labour_role': 'Loader',
      'wage_type': 'daily',
      'wage_rate': '100',
      'period_start': '2026-10-01',
      'period_end': '2026-10-24',
      'earned_units': '2',
      'base_earned': '200',
      'overtime_pay': '50',
      'advances_total': '20',
      'partial_payments_total': '10',
      'pending': pending.toString(),
    });

    final first = row('l1', 220);
    expect(first.grossEarned, 250);
    expect(PayrollSummary.sumPending([first, row('l2', 30)]), 250);
  });

  test('role fallback and search-by-role follow approved list behavior', () {
    final worker = Labour(
      id: 'l1',
      name: 'A',
      role: 'Excavator Operator',
      createdAt: DateTime(2026, 1, 1),
    );
    expect(LabourFilters.search(workers: [worker], query: 'operator'), [
      worker,
    ]);
    expect(
      Labour.fromJson({
        'id': 'l2',
        'name': 'B',
        'createdAt': '2026-01-01',
      }).role,
      'Other',
    );
  });

  test('mapper emits exact save_labour_worker RPC argument names', () {
    expect(
      SupabaseRowMapper.saveLabourWorkerRpcArgs({
        'id': 'l1',
        'name': 'A',
        'phone': '9',
        'role': 'Loader',
        'wageType': 'per_load',
        'wageRate': 250,
        'otRate': 50,
        'wageEffectiveFrom': '2026-10-24',
      }),
      {
        'p_id': 'l1',
        'p_name': 'A',
        'p_phone': '9',
        'p_role': 'Loader',
        'p_wage_type': 'per_load',
        'p_wage_rate': 250,
        'p_ot_rate': 50,
        'p_wage_effective_from': '2026-10-24',
      },
    );
  });

  test('mapper maps canonical labour and payroll result columns', () {
    final labour = SupabaseRowMapper.labourFromRow({
      'id': 'l1',
      'name': 'A',
      'phone': null,
      'role': 'Driver',
      'wage_type': 'per_load',
      'wage_rate': '250.00',
      'wage_effective_from': '2026-10-24',
      'salary': 0,
      'ot_hours': 0,
      'ot_rate': 50,
      'legacy_ot_opening_hours': 2,
      'legacy_ot_opening_rate': 40,
      'created_at': '2026-10-24T00:00:00Z',
    });
    expect(labour['wageType'], 'per_load');
    expect(labour['legacyOtOpeningHours'], 2);

    final payment = SupabaseRowMapper.salaryPaymentFromRow({
      'id': 'p1',
      'labour_id': 'l1',
      'amount': 100,
      'paid_at': '2026-10-24T00:00:00Z',
      'settles_through': '2026-10-24',
      'created_at': '2026-10-24T00:00:01Z',
      'note': null,
    });
    expect(payment['labourId'], 'l1');
    expect(payment['settlesThrough'], '2026-10-24');
  });
}
