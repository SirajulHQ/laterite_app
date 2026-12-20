-- ============================================================================
-- Daily report over a date range: migration 0033
-- ----------------------------------------------------------------------------
-- Run with:  supabase test db
--
-- Part 1 reads the catalog. Parts 2 to 6 call daily_report_range(),
-- product_report_range() and the limit they share, as the `authenticated` role
-- carrying the JWT claims of a real profile (a superuser and a read-only user
-- of quarry A, a superuser of quarry B, and an admin). Everything is rolled back
-- at the end. The same behaviour over HTTP, through PostgREST, is in
-- scripts/test-security.mjs (testDailyReportRange).
--
-- THE DATA. Quarry A has a window of three IST days, 1 to 3 March 2026, built to
-- put every edge on a boundary:
--
--   1 Mar  L1  00:00:00 IST  (18:30:00Z on 28 Feb: UTC bucketing would file it
--                             under 28 Feb), paid in full, 1000
--          L2  23:59:59 IST  credit, 600
--          cash 300
--   2 Mar  L3  00:00:00 IST  partial, 500 with 200 paid (300 unpaid)
--          upi 150, bank 120, cheque 80, expense 250
--   3 Mar  nothing at all (the zero-filled day)
--
-- Just outside it, on the instants that would show an off-by-one window:
--   28 Feb 23:59:59 IST   load 7777, cash 1, expense 3
--    4 Mar 00:00:00 IST   load 8888, cash 2, expense 5
--
-- And three soft-deleted rows on 1 Mar (load 9999, cash 5555, expense 4444) that
-- must never be counted, plus quarry B rows on 1 Mar that must never leak.
--
-- Expected, 1 to 3 March, as [loads, sales, expenses, cash, upi, bank, cheque,
-- collected, credit, net]:
--   1 Mar  [2, 1600,   0, 300,   0,   0,  0, 300, 600, 1600]
--   2 Mar  [1,  500, 250,   0, 150, 120, 80, 350, 300,  250]
--   3 Mar  [0,    0,   0,   0,   0,   0,  0,   0,   0,    0]
--   total  [3, 2100, 250, 300, 150, 120, 80, 650, 900, 1850]
-- ============================================================================

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(49);


-- ── Fixtures (as postgres) ──────────────────────────────────────────────────
insert into public.quarries (id, name) values
  ('dddddddd-0000-0000-0000-000000000001', 'RTEST quarry A'),
  ('eeeeeeee-0000-0000-0000-000000000001', 'RTEST quarry B');

insert into auth.users (id, instance_id, aud, role, email, created_at, updated_at)
values
  ('dddddddd-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'r-a-super@test.invalid', now(), now()),
  ('dddddddd-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'r-a-user@test.invalid', now(), now()),
  ('eeeeeeee-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'r-b-super@test.invalid', now(), now()),
  ('dddddddd-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'r-admin@test.invalid', now(), now());

insert into public.profiles (id, quarry_id, name, phone, role) values
  ('dddddddd-0000-0000-0000-0000000000a1', 'dddddddd-0000-0000-0000-000000000001',
   'R A Super', '9000000301', 'superuser'),
  ('dddddddd-0000-0000-0000-0000000000a2', 'dddddddd-0000-0000-0000-000000000001',
   'R A User', '9000000302', 'user'),
  ('eeeeeeee-0000-0000-0000-0000000000b1', 'eeeeeeee-0000-0000-0000-000000000001',
   'R B Super', '9000000303', 'superuser'),
  ('dddddddd-0000-0000-0000-0000000000f1', null,
   'R Admin', '9000000304', 'admin');

insert into public.products (id, quarry_id, name, unit, default_rate) values
  ('dddddddd-0000-0000-0000-0000000000c1', 'dddddddd-0000-0000-0000-000000000001',
   'Laterite R', 'truckLoad', 100),
  ('dddddddd-0000-0000-0000-0000000000c2', 'dddddddd-0000-0000-0000-000000000001',
   'Murram R', 'truckLoad', 150),
  ('eeeeeeee-0000-0000-0000-0000000000c1', 'eeeeeeee-0000-0000-0000-000000000001',
   'Laterite RB', 'truckLoad', 100);

insert into public.customers (id, quarry_id, name, opening_balance) values
  ('dddddddd-0000-0000-0000-0000000000d1', 'dddddddd-0000-0000-0000-000000000001', 'Cust RA', 0),
  ('eeeeeeee-0000-0000-0000-0000000000d1', 'eeeeeeee-0000-0000-0000-000000000001', 'Cust RB', 0);

insert into public.trucks (id, quarry_id, number) values
  ('dddddddd-0000-0000-0000-0000000000e1', 'dddddddd-0000-0000-0000-000000000001', 'KL-R-0001'),
  ('eeeeeeee-0000-0000-0000-0000000000e1', 'eeeeeeee-0000-0000-0000-000000000001', 'KL-R-0002');

-- Live loads. The report reads loads.paid_amount and payment_status as they are
-- stored, so they are set directly here (paid_amount need not have a matching
-- payment row for these checks).
insert into public.loads
  (quarry_id, customer_id, truck_id, product_id, quantity, unit, rate,
   total_amount, payment_status, paid_amount, loaded_at)
select 'dddddddd-0000-0000-0000-000000000001',
       'dddddddd-0000-0000-0000-0000000000d1',
       'dddddddd-0000-0000-0000-0000000000e1',
       v.product_id, v.quantity, v.unit::public.measurement_unit, 100,
       v.total, v.status::public.payment_status, v.paid, v.at::timestamptz
from (values
  -- inside 1-3 March; Laterite deliberately changes unit so the product report
  -- must say "mixed" instead of labelling 15 unlike units as one quantity.
  ('dddddddd-0000-0000-0000-0000000000c1'::uuid, 10, 'truckLoad', 1000, 'paid',    1000, '2026-03-01 00:00:00+05:30'),
  ('dddddddd-0000-0000-0000-0000000000c2'::uuid,  4, 'truckLoad',  600, 'credit',     0, '2026-03-01 23:59:59+05:30'),
  ('dddddddd-0000-0000-0000-0000000000c1'::uuid,  5, 'tonnes',     500, 'partial',  200, '2026-03-02 00:00:00+05:30'),
  -- one second outside, on each side
  ('dddddddd-0000-0000-0000-0000000000c1'::uuid,  1, 'truckLoad', 7777, 'credit',     0, '2026-02-28 23:59:59+05:30'),
  ('dddddddd-0000-0000-0000-0000000000c1'::uuid,  1, 'truckLoad', 8888, 'credit',     0, '2026-03-04 00:00:00+05:30')
) as v(product_id, quantity, unit, total, status, paid, at);

-- Quarry B's load on 1 March.
insert into public.loads
  (quarry_id, customer_id, truck_id, product_id, quantity, unit, rate,
   total_amount, payment_status, paid_amount, loaded_at)
values
  ('eeeeeeee-0000-0000-0000-000000000001', 'eeeeeeee-0000-0000-0000-0000000000d1',
   'eeeeeeee-0000-0000-0000-0000000000e1', 'eeeeeeee-0000-0000-0000-0000000000c1',
   1, 'truckLoad', 100, 31337, 'credit', 0, '2026-03-01 12:00:00+05:30');

-- A soft-deleted load on 1 March.
insert into public.loads
  (quarry_id, customer_id, truck_id, product_id, quantity, unit, rate,
   total_amount, payment_status, paid_amount, loaded_at, deleted_at, deleted_by)
values
  ('dddddddd-0000-0000-0000-000000000001', 'dddddddd-0000-0000-0000-0000000000d1',
   'dddddddd-0000-0000-0000-0000000000e1', 'dddddddd-0000-0000-0000-0000000000c1',
   1, 'truckLoad', 100, 9999, 'credit', 0, '2026-03-01 12:00:00+05:30',
   now(), 'dddddddd-0000-0000-0000-0000000000a1');

-- Dedicated old loads anchor the received-money fixtures. They sit outside
-- every report range below, so linking the payments (required since 0049)
-- keeps the collection totals unchanged without changing the tested sales.
insert into public.loads
  (id, quarry_id, customer_id, truck_id, product_id, quantity, unit, rate,
   total_amount, payment_status, paid_amount, loaded_at)
values
  ('dddddddd-0000-0000-0000-0000000000f0',
   'dddddddd-0000-0000-0000-000000000001', 'dddddddd-0000-0000-0000-0000000000d1',
   'dddddddd-0000-0000-0000-0000000000e1', 'dddddddd-0000-0000-0000-0000000000c1',
   1, 'truckLoad', 100000, 100000, 'credit', 0, '2020-01-01 12:00:00+05:30'),
  ('eeeeeeee-0000-0000-0000-0000000000f0',
   'eeeeeeee-0000-0000-0000-000000000001', 'eeeeeeee-0000-0000-0000-0000000000d1',
   'eeeeeeee-0000-0000-0000-0000000000e1', 'eeeeeeee-0000-0000-0000-0000000000c1',
   1, 'truckLoad', 100000, 100000, 'credit', 0, '2020-01-01 12:00:00+05:30');

-- Live payments, each linked to its quarry's dedicated load.
insert into public.payments
  (quarry_id, customer_id, load_id, amount, method, paid_at)
select 'dddddddd-0000-0000-0000-000000000001',
       'dddddddd-0000-0000-0000-0000000000d1',
       'dddddddd-0000-0000-0000-0000000000f0',
       v.amount, v.method::public.payment_method, v.at::timestamptz
from (values
  (300, 'cash',   '2026-03-01 12:00:00+05:30'),
  (150, 'upi',    '2026-03-02 09:00:00+05:30'),
  (120, 'bank',   '2026-03-02 23:59:59+05:30'),
  ( 80, 'cheque', '2026-03-02 00:00:00+05:30'),
  (  1, 'cash',   '2026-02-28 23:59:59+05:30'),
  (  2, 'cash',   '2026-03-04 00:00:00+05:30')
) as v(amount, method, at);

insert into public.payments
  (quarry_id, customer_id, load_id, amount, method, paid_at)
values ('eeeeeeee-0000-0000-0000-000000000001',
        'eeeeeeee-0000-0000-0000-0000000000d1',
        'eeeeeeee-0000-0000-0000-0000000000f0',
        222, 'cash', '2026-03-01 12:00:00+05:30');

insert into public.payments
  (quarry_id, customer_id, load_id, amount, method, paid_at,
   deleted_at, deleted_by)
values ('dddddddd-0000-0000-0000-000000000001',
        'dddddddd-0000-0000-0000-0000000000d1',
        'dddddddd-0000-0000-0000-0000000000f0',
        5555, 'cash', '2026-03-01 15:00:00+05:30',
        now(), 'dddddddd-0000-0000-0000-0000000000a1');

-- Live expenses.
insert into public.expenses (quarry_id, category, title, amount, spent_at)
select 'dddddddd-0000-0000-0000-000000000001', 'others', 'RTEST', v.amount, v.at::timestamptz
from (values
  (250, '2026-03-02 10:00:00+05:30'),
  (  3, '2026-02-28 23:59:59+05:30'),
  (  5, '2026-03-04 00:00:00+05:30')
) as v(amount, at);

insert into public.expenses (quarry_id, category, title, amount, spent_at)
values ('eeeeeeee-0000-0000-0000-000000000001', 'others', 'RTEST B', 111,
        '2026-03-01 12:00:00+05:30');

insert into public.expenses
  (quarry_id, category, title, amount, spent_at, deleted_at, deleted_by)
values ('dddddddd-0000-0000-0000-000000000001', 'others', 'RTEST deleted', 4444,
        '2026-03-01 12:00:00+05:30',
        now(), 'dddddddd-0000-0000-0000-0000000000a1');

create function public.zz_login(p uuid) returns void
language sql as $$
  select set_config('request.jwt.claims',
                    json_build_object('sub', p, 'role', 'authenticated')::text, true),
         set_config('request.jwt.claim.sub', p::text, true)
$$;


-- ============================================================================
-- Part 1 — catalog (as postgres)
-- ============================================================================
select is(
  (select (select count(*) from public.loads
           where quarry_id = 'dddddddd-0000-0000-0000-000000000001' and deleted_at is not null)
        + (select count(*) from public.payments
           where quarry_id = 'dddddddd-0000-0000-0000-000000000001' and deleted_at is not null)
        + (select count(*) from public.expenses
           where quarry_id = 'dddddddd-0000-0000-0000-000000000001' and deleted_at is not null))::int,
  3,
  'the fixtures hold the three soft-deleted rows the totals must leave out'
);

select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('daily_report_range', 'product_report_range')
     and not p.prosecdef
     and 'search_path=""' = any(p.proconfig)),
  2,
  'both report functions are SECURITY INVOKER with an empty search_path'
);

select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('daily_report_range', 'product_report_range')
     and p.provolatile = 's'),
  2,
  'both report functions are STABLE'
);

select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'check_report_range'
     and not p.prosecdef
     and 'search_path=""' = any(p.proconfig)),
  1,
  'private.check_report_range is SECURITY INVOKER with an empty search_path'
);

select ok(
  has_function_privilege('authenticated', 'private.check_report_range(date, date)', 'EXECUTE'),
  'authenticated can execute private.check_report_range (the invoker functions call it)'
);

select ok(
  not has_function_privilege('anon', 'private.check_report_range(date, date)', 'EXECUTE'),
  'anon cannot execute private.check_report_range'
);


-- ============================================================================
-- Part 2 — the limit, as a superuser of quarry A
-- ============================================================================
select public.zz_login('dddddddd-0000-0000-0000-0000000000a1');
set local role authenticated;

-- 31 days inclusive is allowed (31 day rows and the total row)...
select is(
  (select count(*)::int from public.daily_report_range('2026-03-01', '2026-03-31')),
  32,
  'daily_report_range: 1 to 31 March (31 days) returns 31 day rows and the total row'
);

-- ...and 32 is refused, by the database, with 22023 and the message.
select throws_ok(
  $$select * from public.daily_report_range('2026-03-01', '2026-04-01')$$,
  '22023',
  'A report can cover at most 31 days',
  'daily_report_range: 32 days is refused'
);

select lives_ok(
  $$select * from public.product_report_range('2026-03-01', '2026-03-31')$$,
  'product_report_range: 31 days is allowed'
);

select throws_ok(
  $$select * from public.product_report_range('2026-03-01', '2026-04-01')$$,
  '22023',
  'A report can cover at most 31 days',
  'product_report_range: 32 days is refused'
);

-- February 2028 has 29 days: 1 Feb to 2 Mar is 31 days, to 3 Mar is 32.
select lives_ok(
  $$select * from public.daily_report_range('2028-02-01', '2028-03-02')$$,
  'daily_report_range: 1 Feb to 2 Mar 2028 (31 days, across a leap February) is allowed'
);

select throws_ok(
  $$select * from public.daily_report_range('2028-02-01', '2028-03-03')$$,
  '22023',
  'A report can cover at most 31 days',
  'daily_report_range: 1 Feb to 3 Mar 2028 (32 days) is refused'
);

select is(
  (select count(*)::int from public.daily_report_range('2026-12-15', '2027-01-14')),
  32,
  'daily_report_range: 15 Dec to 14 Jan (31 days, across a year end) is allowed'
);

select throws_ok(
  $$select * from public.daily_report_range('2026-03-05', '2026-03-04')$$,
  '22023',
  'The end date is before the start date',
  'daily_report_range: an end date before the start date is refused'
);

select throws_ok(
  $$select * from public.product_report_range('2026-03-05', '2026-03-04')$$,
  '22023',
  'The end date is before the start date',
  'product_report_range: an end date before the start date is refused'
);

select throws_ok(
  $$select * from public.daily_report_range(null, '2026-03-04')$$,
  '22023',
  'Choose a start date and an end date',
  'daily_report_range: a null start date is refused'
);

select throws_ok(
  $$select * from public.daily_report_range('2026-03-04', null)$$,
  '22023',
  'Choose a start date and an end date',
  'daily_report_range: a null end date is refused'
);

select throws_ok(
  $$select * from public.product_report_range(null, '2026-03-04')$$,
  '22023',
  'Choose a start date and an end date',
  'product_report_range: a null start date is refused'
);

select throws_ok(
  $$select * from public.daily_report_range('2026-03-01', 'infinity')$$,
  '22023',
  'Choose a start date and an end date',
  'daily_report_range: an infinite end date is refused'
);

select throws_ok(
  $$select * from public.daily_report_range('2000-01-01', '2026-12-31')$$,
  '22023',
  'A report can cover at most 31 days',
  'daily_report_range: 27 years is refused'
);

-- The widest finite span: the day difference must not overflow on the way to
-- the refusal.
select throws_ok(
  $$select * from public.product_report_range('0001-01-01', '9999-12-31')$$,
  '22023',
  'A report can cover at most 31 days',
  'product_report_range: the widest possible span is refused cleanly'
);

select is(
  (select count(*)::int from public.daily_report_range('2026-03-01', '2026-03-01')),
  2,
  'daily_report_range: a single day returns its day row and the total row'
);


-- ============================================================================
-- Part 3 — the numbers, 1 to 3 March 2026
-- ============================================================================
select is(
  (select count(*)::int from public.daily_report_range('2026-03-01', '2026-03-03')),
  4,
  'three days give three day rows and one total row'
);

select is(
  (select array_agg(day order by day) from public.daily_report_range('2026-03-01', '2026-03-03')
   where not is_total),
  array['2026-03-01', '2026-03-02', '2026-03-03']::date[],
  'the day rows are 1, 2 and 3 March, the quiet 3 March included'
);

select is(
  (select array_agg(is_total) from public.daily_report_range('2026-03-01', '2026-03-03')),
  array[false, false, false, true],
  'the total row comes last, after the day rows'
);

select is(
  (select day from public.daily_report_range('2026-03-01', '2026-03-03') where is_total),
  null::date,
  'the total row has no day'
);

select is(
  (select array[total_loads::numeric, total_sales, total_expenses, cash_collected,
                upi_collected, bank_collected, cheque_collected, total_collected,
                credit_outstanding, net_profit]
   from public.daily_report_range('2026-03-01', '2026-03-03') where day = '2026-03-01'),
  array[2, 1600, 0, 300, 0, 0, 0, 300, 600, 1600]::numeric[],
  '1 March: IST-midnight load counted on the 1st, deleted rows left out, 600 unpaid'
);

select is(
  (select array[total_loads::numeric, total_sales, total_expenses, cash_collected,
                upi_collected, bank_collected, cheque_collected, total_collected,
                credit_outstanding, net_profit]
   from public.daily_report_range('2026-03-01', '2026-03-03') where day = '2026-03-02'),
  array[1, 500, 250, 0, 150, 120, 80, 350, 300, 250]::numeric[],
  '2 March: all four methods, an expense, and 300 unpaid on the partly paid load'
);

select is(
  (select array[total_loads::numeric, total_sales, total_expenses, cash_collected,
                upi_collected, bank_collected, cheque_collected, total_collected,
                credit_outstanding, net_profit]
   from public.daily_report_range('2026-03-01', '2026-03-03') where day = '2026-03-03'),
  array[0, 0, 0, 0, 0, 0, 0, 0, 0, 0]::numeric[],
  '3 March: a day with nothing is a row of zeros'
);

select is(
  (select array[total_loads::numeric, total_sales, total_expenses, cash_collected,
                upi_collected, bank_collected, cheque_collected, total_collected,
                credit_outstanding, net_profit]
   from public.daily_report_range('2026-03-01', '2026-03-03') where is_total),
  array[3, 2100, 250, 300, 150, 120, 80, 650, 900, 1850]::numeric[],
  'the total row: nothing from 28 Feb or 4 March, nothing deleted, nothing of quarry B'
);

select is(
  (select array[sum(total_loads)::numeric, sum(total_sales), sum(total_expenses),
                sum(cash_collected), sum(upi_collected), sum(bank_collected),
                sum(cheque_collected), sum(total_collected), sum(credit_outstanding),
                sum(net_profit)]
   from public.daily_report_range('2026-03-01', '2026-03-03') where not is_total),
  (select array[total_loads::numeric, total_sales, total_expenses, cash_collected,
                upi_collected, bank_collected, cheque_collected, total_collected,
                credit_outstanding, net_profit]
   from public.daily_report_range('2026-03-01', '2026-03-03') where is_total),
  'the total row is exactly the sum of the day rows'
);

-- The window edges, one second either side.
select is(
  (select array[total_loads::numeric, total_sales, total_expenses, cash_collected,
                upi_collected, bank_collected, cheque_collected, total_collected,
                credit_outstanding, net_profit]
   from public.daily_report_range('2026-02-28', '2026-02-28') where not is_total),
  array[1, 7777, 3, 1, 0, 0, 0, 1, 7777, 7774]::numeric[],
  '28 Feb alone: 23:59:59 IST belongs to the 28th, and the 1 March midnight load does not'
);

select is(
  (select array[total_loads::numeric, total_sales, total_expenses, cash_collected,
                upi_collected, bank_collected, cheque_collected, total_collected,
                credit_outstanding, net_profit]
   from public.daily_report_range('2026-03-04', '2026-03-04') where not is_total),
  array[1, 8888, 5, 2, 0, 0, 0, 2, 8888, 8883]::numeric[],
  '4 March alone: midnight IST belongs to the 4th, and 23:59:59 on the 2nd does not'
);


-- ============================================================================
-- Part 4 — parity with the existing views
-- ============================================================================
-- Same window, 28 Feb to 4 March: every day the view has a row for must come
-- back from the RPC with identical figures, and the RPC must hold nothing the
-- view does not (apart from the zero rows for quiet days).
select is(
  (select count(*)::int from (
     select day, total_loads, total_sales, total_expenses, cash_collected,
            upi_collected, bank_collected, cheque_collected, total_collected,
            credit_outstanding, net_profit
     from public.daily_report_range('2026-02-28', '2026-03-04')
     where not is_total
       and day in (select s.day from public.v_daily_summary s
                   where s.day between '2026-02-28' and '2026-03-04')
     except
     select day, total_loads, total_sales, total_expenses, cash_collected,
            upi_collected, bank_collected, cheque_collected, total_collected,
            credit_outstanding, net_profit
     from public.v_daily_summary
     where day between '2026-02-28' and '2026-03-04'
   ) d),
  0,
  'every RPC day row that has activity matches v_daily_summary'
);

select is(
  (select count(*)::int from (
     select day, total_loads, total_sales, total_expenses, cash_collected,
            upi_collected, bank_collected, cheque_collected, total_collected,
            credit_outstanding, net_profit
     from public.v_daily_summary
     where day between '2026-02-28' and '2026-03-04'
     except
     select day, total_loads, total_sales, total_expenses, cash_collected,
            upi_collected, bank_collected, cheque_collected, total_collected,
            credit_outstanding, net_profit
     from public.daily_report_range('2026-02-28', '2026-03-04')
     where not is_total
   ) d),
  0,
  'every v_daily_summary row is in the RPC result'
);

select is(
  (select count(*)::int from (
     select product_id, loads::numeric, quantity, amount
     from public.product_report_range('2026-02-28', '2026-03-04')
     except
     select product_id, sum(loads)::numeric, sum(quantity)::numeric, sum(amount)::numeric
     from public.v_product_daily_breakdown
     where day between '2026-02-28' and '2026-03-04'
     group by product_id
   ) d),
  0,
  'product_report_range matches v_product_daily_breakdown summed over the same days'
);

select is(
  (select count(*)::int from (
     select product_id, sum(loads)::numeric, sum(quantity)::numeric, sum(amount)::numeric
     from public.v_product_daily_breakdown
     where day between '2026-02-28' and '2026-03-04'
     group by product_id
     except
     select product_id, loads::numeric, quantity, amount
     from public.product_report_range('2026-02-28', '2026-03-04')
   ) d),
  0,
  'and v_product_daily_breakdown has no product the RPC lacks'
);


-- ============================================================================
-- Part 5 — products over 1 to 3 March
-- ============================================================================
select is(
  (select array_agg(product_id) from public.product_report_range('2026-03-01', '2026-03-03')),
  array['dddddddd-0000-0000-0000-0000000000c1', 'dddddddd-0000-0000-0000-0000000000c2']::uuid[],
  'products come back largest amount first'
);

select is(
  (select array[loads::numeric, quantity, amount]
   from public.product_report_range('2026-03-01', '2026-03-03')
   where product_id = 'dddddddd-0000-0000-0000-0000000000c1'),
  array[2, 15, 1500]::numeric[],
  'Laterite: two loads, 15 units, 1500 (the 7777, 8888 and deleted 9999 loads are out)'
);

select is(
  (select array[loads::numeric, quantity, amount]
   from public.product_report_range('2026-03-01', '2026-03-03')
   where product_id = 'dddddddd-0000-0000-0000-0000000000c2'),
  array[1, 4, 600]::numeric[],
  'Murram: one load, 4 units, 600'
);

select is(
  (select quantity_unit
   from public.product_report_range('2026-03-01', '2026-03-03')
   where product_id = 'dddddddd-0000-0000-0000-0000000000c1'),
  'mixed',
  'a product sold using two frozen units reports mixed instead of a false unit'
);

select is(
  (select quantity_unit
   from public.product_report_range('2026-03-01', '2026-03-03')
   where product_id = 'dddddddd-0000-0000-0000-0000000000c2'),
  'truckLoad',
  'a product sold using one frozen unit reports that exact unit'
);


-- ============================================================================
-- Part 6 — other callers
-- ============================================================================

-- A read-only user of quarry A reads the same report and meets the same limit.
reset role;
select public.zz_login('dddddddd-0000-0000-0000-0000000000a2');
set local role authenticated;

select is(
  (select array[total_loads::numeric, total_sales, total_expenses, cash_collected,
                upi_collected, bank_collected, cheque_collected, total_collected,
                credit_outstanding, net_profit]
   from public.daily_report_range('2026-03-01', '2026-03-03') where is_total),
  array[3, 2100, 250, 300, 150, 120, 80, 650, 900, 1850]::numeric[],
  'a read-only user reads the same totals'
);

select throws_ok(
  $$select * from public.daily_report_range('2026-03-01', '2026-04-01')$$,
  '22023',
  'A report can cover at most 31 days',
  'a read-only user meets the same 31-day limit'
);

-- Quarry B sees only quarry B.
reset role;
select public.zz_login('eeeeeeee-0000-0000-0000-0000000000b1');
set local role authenticated;

select is(
  (select array[total_loads::numeric, total_sales, total_expenses, cash_collected,
                upi_collected, bank_collected, cheque_collected, total_collected,
                credit_outstanding, net_profit]
   from public.daily_report_range('2026-03-01', '2026-03-03') where is_total),
  array[1, 31337, 111, 222, 0, 0, 0, 222, 31337, 31226]::numeric[],
  'quarry B sees only its own load, payment and expense'
);

select is(
  (select array_agg(product_id) from public.product_report_range('2026-03-01', '2026-03-03')),
  array['eeeeeeee-0000-0000-0000-0000000000c1']::uuid[],
  'quarry B sees only its own product'
);

-- An admin has no quarry: zero-filled zeros, and no products.
reset role;
select public.zz_login('dddddddd-0000-0000-0000-0000000000f1');
set local role authenticated;

select is(
  (select count(*)::int from public.daily_report_range('2026-03-01', '2026-03-03')),
  4,
  'an admin still gets the zero-filled day rows and the total row'
);

select is(
  (select array[total_loads::numeric, total_sales, total_expenses, cash_collected,
                upi_collected, bank_collected, cheque_collected, total_collected,
                credit_outstanding, net_profit]
   from public.daily_report_range('2026-03-01', '2026-03-03') where is_total),
  array[0, 0, 0, 0, 0, 0, 0, 0, 0, 0]::numeric[],
  'an admin sees nothing operational: every total is zero'
);

select is(
  (select count(*)::int from public.product_report_range('2026-03-01', '2026-03-03')),
  0,
  'an admin gets no product rows'
);

reset role;

select * from finish();
rollback;
