begin;

create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(57);

-- Catalog and security surface.
select enum_has_labels(
  'public', 'labour_wage_type', array['daily', 'per_load'],
  'labour_wage_type has the exact wire labels'
);
select enum_has_labels(
  'public', 'labour_attendance_status', array['present', 'absent', 'off'],
  'attendance status has the exact wire labels'
);
select is(
  (select count(*)::int from information_schema.tables
   where table_schema = 'public'
     and table_name in ('labour_attendance', 'labour_overtime_entries', 'labour_advances')),
  3,
  'all three payroll event tables exist'
);
select ok(
  has_function_privilege(
    'authenticated',
    'public.save_labour_worker(uuid,text,text,text,public.labour_wage_type,numeric,numeric,date)',
    'EXECUTE'
  ),
  'authenticated may execute save_labour_worker'
);
select ok(
  has_function_privilege(
    'authenticated', 'public.labour_payroll_summary(date)', 'EXECUTE'
  ),
  'authenticated may execute the payroll summary'
);
select is(
  (select count(*)::int
   from information_schema.routine_privileges
   where routine_schema = 'public' and grantee = 'anon'
     and routine_name in (
       'save_labour_worker', 'labour_payroll_summary',
       'set_labour_attendance', 'pay_labour_wages'
     )),
  0,
  'anon has no payroll RPC execution grant'
);
select is(
  (select count(*)::int from pg_trigger
   where tgrelid = 'public.loads'::regclass
     and tgname = 'loads_lock_payroll_workers'
     and not tgisinternal and tgenabled = 'O'),
  1,
  'the load payroll worker-lock trigger is enabled'
);

-- Tenant and actor fixtures.
insert into public.quarries (id, name) values
  ('a0000000-0000-0000-0000-000000000001', 'Payroll quarry A'),
  ('b0000000-0000-0000-0000-000000000001', 'Payroll quarry B');

insert into auth.users (id, instance_id, aud, role, email, created_at, updated_at)
values
  ('a0000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'pay-a-super@test.invalid', now(), now()),
  ('a0000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'pay-a-read@test.invalid', now(), now()),
  ('b0000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'pay-b-super@test.invalid', now(), now());

insert into public.profiles (id, quarry_id, name, phone, role) values
  ('a0000000-0000-0000-0000-0000000000a1', 'a0000000-0000-0000-0000-000000000001',
   'Payroll A Super', '9000000001', 'superuser'),
  ('a0000000-0000-0000-0000-0000000000a2', 'a0000000-0000-0000-0000-000000000001',
   'Payroll A Read', '9000000002', 'user'),
  ('b0000000-0000-0000-0000-0000000000b1', 'b0000000-0000-0000-0000-000000000001',
   'Payroll B Super', '9000000003', 'superuser');

insert into public.labour (
  id, quarry_id, name, role, wage_type, wage_rate, wage_effective_from,
  ot_rate, legacy_ot_opening_hours, legacy_ot_opening_rate
) values
  ('a0000000-0000-0000-0000-0000000000d1', 'a0000000-0000-0000-0000-000000000001',
   'Daily Worker', 'Loader', 'daily', 100,
   timezone(private.app_timezone(), now())::date - 2, 40, 0, 0),
  ('a0000000-0000-0000-0000-0000000000d2', 'a0000000-0000-0000-0000-000000000001',
   'Load Worker', 'Driver', 'per_load', 250,
   timezone(private.app_timezone(), now())::date - 2, 50, 0, 0),
  ('a0000000-0000-0000-0000-0000000000d3', 'a0000000-0000-0000-0000-000000000001',
   'Unreviewed Worker', 'Other', 'daily', 0, null, 0, 0, 0),
  ('b0000000-0000-0000-0000-0000000000d1', 'b0000000-0000-0000-0000-000000000001',
   'Other Quarry Worker', 'Other', 'daily', 100,
   timezone(private.app_timezone(), now())::date, 0, 0, 0);

insert into public.products (id, quarry_id, name, unit, default_rate) values
  ('a0000000-0000-0000-0000-0000000000e1', 'a0000000-0000-0000-0000-000000000001',
   'Payroll Product', 'truckLoad', 100);
insert into public.customers (id, quarry_id, name, opening_balance) values
  ('a0000000-0000-0000-0000-0000000000c1', 'a0000000-0000-0000-0000-000000000001',
   'Payroll Customer', 0);
insert into public.trucks (id, quarry_id, number) values
  ('a0000000-0000-0000-0000-0000000000f1', 'a0000000-0000-0000-0000-000000000001',
   'KL-PAY-1');

insert into public.loads (
  id, quarry_id, customer_id, truck_id, product_id, quantity, unit, rate,
  total_amount, loaded_at, challan_number, product_name,
  labour_ids, labour_names
) values
  ('a1000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000001',
   'a0000000-0000-0000-0000-0000000000c1', 'a0000000-0000-0000-0000-0000000000f1',
   'a0000000-0000-0000-0000-0000000000e1', 1, 'truckLoad', 100, 100,
   now() - interval '1 day', 'PAY-1', 'Payroll Product',
   array['a0000000-0000-0000-0000-0000000000d2'::uuid], array['Load Worker']),
  ('a1000000-0000-0000-0000-000000000002', 'a0000000-0000-0000-0000-000000000001',
   'a0000000-0000-0000-0000-0000000000c1', 'a0000000-0000-0000-0000-0000000000f1',
   'a0000000-0000-0000-0000-0000000000e1', 1, 'truckLoad', 100, 100,
   now(), 'PAY-2', 'Payroll Product',
   array['a0000000-0000-0000-0000-0000000000d2'::uuid], array['Load Worker']);

create function public.zz_payroll_login(p uuid) returns void
language sql as $$
  select set_config('request.jwt.claims',
                    json_build_object('sub', p, 'role', 'authenticated')::text, true),
         set_config('request.jwt.claim.sub', p::text, true)
$$;

select public.zz_payroll_login('a0000000-0000-0000-0000-0000000000a1');
set local role authenticated;

select is(
  (select count(*)::int from public.labour_payroll_summary(
    timezone(private.app_timezone(), now())::date
  )),
  3,
  'summary returns every live worker in the active quarry'
);
select is(
  (select pending::text from public.labour_payroll_summary(
    timezone(private.app_timezone(), now())::date
  ) where labour_id = 'a0000000-0000-0000-0000-0000000000d3'),
  '0.00',
  'an unreviewed worker has zero pending'
);
select ok(
  (select needs_wage_review from public.labour_payroll_summary(
    timezone(private.app_timezone(), now())::date
  ) where labour_id = 'a0000000-0000-0000-0000-0000000000d3'),
  'the summary marks an unreviewed worker'
);

select lives_ok(
  $$select public.set_labour_attendance(
      'a0000000-0000-0000-0000-0000000000d1',
      timezone(private.app_timezone(), now())::date - 2,
      'off'
    )$$,
  'attendance can be set inside the open period'
);
select is(
  (public.set_labour_attendance(
    'a0000000-0000-0000-0000-0000000000d1',
    timezone(private.app_timezone(), now())::date - 2,
    null
  ) is null),
  true,
  'clearing attendance returns SQL null'
);
select is(
  (select count(*)::int from public.labour_attendance
   where labour_id = 'a0000000-0000-0000-0000-0000000000d1'
     and attendance_date = timezone(private.app_timezone(), now())::date - 2
     and deleted_at is null),
  0,
  'clearing attendance removes the live date row'
);
select lives_ok(
  $$select public.set_labour_attendance(
      'a0000000-0000-0000-0000-0000000000d1',
      timezone(private.app_timezone(), now())::date - 1,
      'present'
    )$$,
  'yesterday can be marked present'
);
select lives_ok(
  $$select public.set_labour_attendance(
      'a0000000-0000-0000-0000-0000000000d1',
      timezone(private.app_timezone(), now())::date,
      'present'
    )$$,
  'today can be marked present'
);
select is(
  (select base_earned::text from public.labour_payroll_summary(
    timezone(private.app_timezone(), now())::date
  ) where labour_id = 'a0000000-0000-0000-0000-0000000000d1'),
  '200.00',
  'daily wages count present days only'
);
select is(
  (select earned_units::text from public.labour_payroll_summary(
    timezone(private.app_timezone(), now())::date
  ) where labour_id = 'a0000000-0000-0000-0000-0000000000d1'),
  '2.000',
  'daily earned units equal the two present dates'
);
select throws_ok(
  $$select public.set_labour_attendance(
      'b0000000-0000-0000-0000-0000000000d1',
      timezone(private.app_timezone(), now())::date,
      'present'
    )$$,
  'P0002', null,
  'a worker in another quarry cannot be changed'
);

reset role;
select public.zz_payroll_login('a0000000-0000-0000-0000-0000000000a2');
set local role authenticated;
select lives_ok(
  $$select * from public.labour_payroll_summary(
      timezone(private.app_timezone(), now())::date
    )$$,
  'a read-only quarry member may read payroll summary'
);
select throws_ok(
  $$select public.set_labour_attendance(
      'a0000000-0000-0000-0000-0000000000d1',
      timezone(private.app_timezone(), now())::date,
      'off'
    )$$,
  '42501', null,
  'a read-only member cannot write attendance'
);

reset role;
select public.zz_payroll_login('a0000000-0000-0000-0000-0000000000a1');
set local role authenticated;
select is(
  (select earned_units::text from public.labour_payroll_summary(
    timezone(private.app_timezone(), now())::date
  ) where labour_id = 'a0000000-0000-0000-0000-0000000000d2'),
  '2.000',
  'per-load wages count assigned live loads'
);
select is(
  (select base_earned::text from public.labour_payroll_summary(
    timezone(private.app_timezone(), now())::date
  ) where labour_id = 'a0000000-0000-0000-0000-0000000000d2'),
  '500.00',
  'per-load base wages use the snapshotted wage rate'
);
select is(
  (public.log_labour_overtime(
    'a0000000-0000-0000-0000-0000000000d1',
    timezone(private.app_timezone(), now())::date,
    2, 50, 'late loading',
    'a2000000-0000-0000-0000-000000000001'
  )).hours::text,
  '2.00',
  'overtime logs a valid half-hour-step row'
);
select is(
  (select overtime_pay::text from public.labour_payroll_summary(
    timezone(private.app_timezone(), now())::date
  ) where labour_id = 'a0000000-0000-0000-0000-0000000000d1'),
  '100.00',
  'overtime pay uses the logged rate snapshot'
);
select throws_ok(
  $$select public.log_labour_overtime(
      'a0000000-0000-0000-0000-0000000000d1',
      timezone(private.app_timezone(), now())::date,
      0.25, 50, '', null
    )$$,
  '22023', null,
  'overtime below the half-hour step is rejected'
);
select is(
  (public.log_labour_overtime(
    'a0000000-0000-0000-0000-0000000000d1',
    timezone(private.app_timezone(), now())::date,
    2.5, 50, 'updated', null
  )).id,
  'a2000000-0000-0000-0000-000000000001'::uuid,
  'logging the same date updates its one live overtime row'
);
select is(
  (public.record_labour_advance(
    'a0000000-0000-0000-0000-0000000000d1',
    timezone(private.app_timezone(), now())::date,
    50, 'cash', 'tea',
    'a3000000-0000-0000-0000-000000000001'
  )).amount::text,
  '50.00',
  'an advance within pending wages is recorded'
);
select is(
  (select pending::text from public.labour_payroll_summary(
    timezone(private.app_timezone(), now())::date
  ) where labour_id = 'a0000000-0000-0000-0000-0000000000d1'),
  '275.00',
  'pending includes daily base plus updated OT minus the advance'
);
select throws_ok(
  $$select public.record_labour_advance(
      'a0000000-0000-0000-0000-0000000000d1',
      timezone(private.app_timezone(), now())::date,
      276, 'cash', '', null
    )$$,
  '22023', null,
  'an advance above pending wages is blocked'
);
select is(
  (public.pay_labour_wages(
    'a0000000-0000-0000-0000-0000000000d1', 100, now(), 'partial',
    'a4000000-0000-0000-0000-000000000001'
  )).settles_through is null,
  true,
  'a payment below pending remains partial'
);
select is(
  (select pending::text from public.labour_payroll_summary(
    timezone(private.app_timezone(), now())::date
  ) where labour_id = 'a0000000-0000-0000-0000-0000000000d1'),
  '175.00',
  'partial payments reduce pending without closing the period'
);
select is(
  (public.pay_labour_wages(
    'a0000000-0000-0000-0000-0000000000d1', 175, now(), 'full',
    'a4000000-0000-0000-0000-000000000002'
  )).settles_through,
  timezone(private.app_timezone(), now())::date,
  'an exact payment settles through its IST payment date'
);
select is(
  (select pending::text from public.labour_payroll_summary(
    timezone(private.app_timezone(), now())::date
  ) where labour_id = 'a0000000-0000-0000-0000-0000000000d1'),
  '0.00',
  'a full settlement closes all current pending wages'
);
select lives_ok(
  $$select public.soft_delete_salary_payment(
      'a4000000-0000-0000-0000-000000000002'
    )$$,
  'the full settlement can be soft-deleted'
);
select is(
  (select pending::text from public.labour_payroll_summary(
    timezone(private.app_timezone(), now())::date
  ) where labour_id = 'a0000000-0000-0000-0000-0000000000d1'),
  '175.00',
  'deleting the full settlement reopens the wage period'
);
select lives_ok(
  $$select public.soft_delete_salary_payment(
      'a4000000-0000-0000-0000-000000000001'
    )$$,
  'the partial payment can be soft-deleted'
);
select is(
  (select pending::text from public.labour_payroll_summary(
    timezone(private.app_timezone(), now())::date
  ) where labour_id = 'a0000000-0000-0000-0000-0000000000d1'),
  '275.00',
  'deleting the partial payment restores the full open balance'
);
select lives_ok(
  $$select public.soft_delete_labour_overtime(
      'a2000000-0000-0000-0000-000000000001'
    )$$,
  'overtime supports soft delete'
);
select lives_ok(
  $$select public.restore_labour_overtime(
      'a2000000-0000-0000-0000-000000000001'
    )$$,
  'overtime supports restore'
);
select lives_ok(
  $$select public.soft_delete_labour_advance(
      'a3000000-0000-0000-0000-000000000001'
    )$$,
  'advances support soft delete'
);
select lives_ok(
  $$select public.restore_labour_advance(
      'a3000000-0000-0000-0000-000000000001'
    )$$,
  'advances support restore while pending remains sufficient'
);
select is(
  (select attendance_count::int from public.labour_history_counts(
    'a0000000-0000-0000-0000-0000000000d1'
  )),
  2,
  'history counts include the two live attendance rows'
);
select is(
  (select overtime_count::int from public.labour_history_counts(
    'a0000000-0000-0000-0000-0000000000d1'
  )),
  1,
  'history counts include the restored overtime row'
);
select is(
  (public.save_labour_worker(
    'a0000000-0000-0000-0000-0000000000d4', 'New Worker', '', 'Helper',
    'daily', 90, 20, timezone(private.app_timezone(), now())::date
  )).wage_rate::text,
  '90.00',
  'save_labour_worker creates a reviewed worker effective today'
);
select is(
  (public.save_labour_worker(
    'a0000000-0000-0000-0000-0000000000d3', 'Unreviewed Worker', '', 'Helper',
    'daily', 80, 10, timezone(private.app_timezone(), now())::date
  )).wage_effective_from,
  timezone(private.app_timezone(), now())::date,
  'the first review of a migrated worker starts today'
);
select throws_ok(
  $$select public.save_labour_worker(
      'a0000000-0000-0000-0000-0000000000d5', 'Past Worker', '', 'Helper',
      'daily', 80, 10, timezone(private.app_timezone(), now())::date - 1
    )$$,
  '22023', null,
  'a new worker cannot invent historical wages'
);
select ok(
  (select pending = greatest(
     base_earned + overtime_pay - advances_total - partial_payments_total, 0
   )
   from public.labour_payroll_summary(
     timezone(private.app_timezone(), now())::date
   ) where labour_id = 'a0000000-0000-0000-0000-0000000000d1'),
  'summary pending equals the displayed ingredient total'
);

insert into public.expenses (
  id, quarry_id, category, title, amount, labour_id, spent_at
) values (
  'a5000000-0000-0000-0000-000000000001',
  'a0000000-0000-0000-0000-000000000001',
  'salary', 'Mirror payment', 10,
  'a0000000-0000-0000-0000-0000000000d1', now()
);
select is(
  (select amount::text from public.salary_payments
   where id = 'a5000000-0000-0000-0000-000000000001'),
  '10.00',
  'a salary expense creates its payroll mirror'
);
select lives_ok(
  $$select public.soft_delete_expense(
      'a5000000-0000-0000-0000-000000000001'
    )$$,
  'deleting a salary expense deletes its mirror'
);
select lives_ok(
  $$select public.restore_expense(
      'a5000000-0000-0000-0000-000000000001'
    )$$,
  'restoring a salary expense restores its mirror'
);

select public.set_labour_attendance(
  'a0000000-0000-0000-0000-0000000000d4',
  timezone(private.app_timezone(), now())::date,
  'present'
);
select public.soft_delete_labour('a0000000-0000-0000-0000-0000000000d4');
reset role;
select ok(
  (select deleted_at is not null from public.labour_attendance
   where labour_id = 'a0000000-0000-0000-0000-0000000000d4'),
  'parent labour delete cascades to live payroll children'
);
select public.zz_payroll_login('a0000000-0000-0000-0000-0000000000a1');
set local role authenticated;
select public.restore_labour('a0000000-0000-0000-0000-0000000000d4');
select ok(
  (select deleted_at is null from public.labour_attendance
   where labour_id = 'a0000000-0000-0000-0000-0000000000d4'),
  'parent labour restore revives only its cascaded child rows'
);

-- Enough tiny advances to prove the server-side hard cap, not just caller paging.
reset role;
insert into public.labour_advances (
  quarry_id, labour_id, advance_date, amount, method, note
)
select 'a0000000-0000-0000-0000-000000000001',
       'a0000000-0000-0000-0000-0000000000d1',
       timezone(private.app_timezone(), now())::date,
       0.01, 'cash', 'cap'
from generate_series(1, 205);
select public.zz_payroll_login('a0000000-0000-0000-0000-0000000000a1');
set local role authenticated;
select is(
  (select count(*)::int from public.labour_wage_ledger(
    'a0000000-0000-0000-0000-0000000000d1',
    timezone(private.app_timezone(), now())::date, 500, 0
  )),
  200,
  'the wage ledger hard-caps one page at 200 rows'
);
select is(
  (public.pay_labour_wages(
    'a0000000-0000-0000-0000-0000000000d2', 500, now(), 'load settlement',
    'a4000000-0000-0000-0000-000000000003'
  )).settles_through,
  timezone(private.app_timezone(), now())::date,
  'per-load wages can be settled exactly in full'
);
select throws_ok(
  $$select public.soft_delete_load(
      'a1000000-0000-0000-0000-000000000001'
    )$$,
  '22023', null,
  'the worker lock blocks deleting a load from a closed payroll period'
);

reset role;
select public.zz_payroll_login('a0000000-0000-0000-0000-0000000000a2');
set local role authenticated;
select throws_ok(
  $$insert into public.labour_attendance (
      quarry_id, labour_id, attendance_date, status
    ) values (
      'a0000000-0000-0000-0000-000000000001',
      'a0000000-0000-0000-0000-0000000000d1',
      timezone(private.app_timezone(), now())::date,
      'present'
    )$$,
  '42501', null,
  'direct payroll event table inserts are denied'
);
select throws_ok(
  $$select * from public.labour_attendance_month(
      'b0000000-0000-0000-0000-0000000000d1',
      timezone(private.app_timezone(), now())::date
    )$$,
  'P0002', null,
  'bounded payroll reads reject a cross-quarry worker'
);

select * from finish();
rollback;
