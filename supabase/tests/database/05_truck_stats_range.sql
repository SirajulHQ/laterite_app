-- ============================================================================
-- Truck status, the expense truck link and truck_stats_range: 0046–0048
-- ----------------------------------------------------------------------------
-- Run with:  supabase test db
--
-- 01_structure.sql pins the catalog (columns, grants, the function's shape).
-- This file runs the function and the new constraints against real rows, as
-- the `authenticated` role with the JWT claims of real profiles (a superuser
-- and a read-only user of quarry A, a superuser of quarry B, and an admin).
-- Everything is rolled back at the end.
--
-- THE DATA, quarry A, range 1 to 3 March 2026 (IST):
--   truck T1  loads  1 Mar 00:00:00 IST  10 truckLoad  1000
--                    3 Mar 23:59:59 IST   5 tonnes     500
--             outside: 28 Feb 23:59:59 IST (7777) and 4 Mar 00:00:00 IST (8888)
--             soft-deleted: 2 Mar (9999)
--             expense 120 on 1 Mar
--   truck T2  no loads; expense 300 on 2 Mar; a soft-deleted linked expense
--             (4444) and one on 4 Mar 00:00 IST (999), both left out
--   truck T3  nothing at all, so no row
--   an unlinked expense (50) counts for no truck
-- Quarry B: truck TB with a load (31337) and a linked expense (222).
--
-- Expected for quarry A over 1–3 March:
--   T1  trips 2, earnings 1500, quantity 15, unit 'mixed', expenses 120
--   T2  trips 0, earnings 0,    quantity 0,  unit null,    expenses 300
-- ============================================================================

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(19);


-- ── Fixtures (as postgres) ──────────────────────────────────────────────────
insert into public.quarries (id, name) values
  ('a5a5a5a5-0000-0000-0000-000000000001', 'TTEST quarry A'),
  ('b5b5b5b5-0000-0000-0000-000000000001', 'TTEST quarry B');

insert into auth.users (id, instance_id, aud, role, email, created_at, updated_at)
values
  ('a5a5a5a5-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 't-a-super@test.invalid', now(), now()),
  ('a5a5a5a5-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 't-a-user@test.invalid', now(), now()),
  ('b5b5b5b5-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 't-b-super@test.invalid', now(), now()),
  ('a5a5a5a5-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 't-admin@test.invalid', now(), now());

insert into public.profiles (id, quarry_id, name, phone, role) values
  ('a5a5a5a5-0000-0000-0000-0000000000a1', 'a5a5a5a5-0000-0000-0000-000000000001',
   'T A Super', '9000000501', 'superuser'),
  ('a5a5a5a5-0000-0000-0000-0000000000a2', 'a5a5a5a5-0000-0000-0000-000000000001',
   'T A User', '9000000502', 'user'),
  ('b5b5b5b5-0000-0000-0000-0000000000b1', 'b5b5b5b5-0000-0000-0000-000000000001',
   'T B Super', '9000000503', 'superuser'),
  ('a5a5a5a5-0000-0000-0000-0000000000f1', null,
   'T Admin', '9000000504', 'admin');

insert into public.products (id, quarry_id, name, unit, default_rate) values
  ('a5a5a5a5-0000-0000-0000-0000000000c1', 'a5a5a5a5-0000-0000-0000-000000000001',
   'Laterite T', 'truckLoad', 100),
  ('b5b5b5b5-0000-0000-0000-0000000000c1', 'b5b5b5b5-0000-0000-0000-000000000001',
   'Laterite TB', 'truckLoad', 100);

insert into public.customers (id, quarry_id, name, opening_balance) values
  ('a5a5a5a5-0000-0000-0000-0000000000d1', 'a5a5a5a5-0000-0000-0000-000000000001', 'Cust TA', 0),
  ('b5b5b5b5-0000-0000-0000-0000000000d1', 'b5b5b5b5-0000-0000-0000-000000000001', 'Cust TB', 0);

-- Inserted without a status, as an older app build would: they must read as
-- 'active' (0046's default).
insert into public.trucks (id, quarry_id, number) values
  ('a5a5a5a5-0000-0000-0000-0000000000e1', 'a5a5a5a5-0000-0000-0000-000000000001', 'KL-T-0001'),
  ('a5a5a5a5-0000-0000-0000-0000000000e2', 'a5a5a5a5-0000-0000-0000-000000000001', 'KL-T-0002'),
  ('a5a5a5a5-0000-0000-0000-0000000000e3', 'a5a5a5a5-0000-0000-0000-000000000001', 'KL-T-0003'),
  ('b5b5b5b5-0000-0000-0000-0000000000e1', 'b5b5b5b5-0000-0000-0000-000000000001', 'KL-T-0009');

insert into public.loads
  (quarry_id, customer_id, truck_id, product_id, quantity, unit, rate,
   total_amount, payment_status, paid_amount, loaded_at)
select 'a5a5a5a5-0000-0000-0000-000000000001',
       'a5a5a5a5-0000-0000-0000-0000000000d1',
       'a5a5a5a5-0000-0000-0000-0000000000e1',
       'a5a5a5a5-0000-0000-0000-0000000000c1',
       v.quantity, v.unit::public.measurement_unit, 100, v.total,
       'credit', 0, v.at::timestamptz
from (values
  (10, 'truckLoad', 1000, '2026-03-01 00:00:00+05:30'),
  ( 5, 'tonnes',     500, '2026-03-03 23:59:59+05:30'),
  ( 1, 'truckLoad', 7777, '2026-02-28 23:59:59+05:30'),
  ( 1, 'truckLoad', 8888, '2026-03-04 00:00:00+05:30')
) as v(quantity, unit, total, at);

insert into public.loads
  (quarry_id, customer_id, truck_id, product_id, quantity, unit, rate,
   total_amount, payment_status, paid_amount, loaded_at, deleted_at, deleted_by)
values
  ('a5a5a5a5-0000-0000-0000-000000000001', 'a5a5a5a5-0000-0000-0000-0000000000d1',
   'a5a5a5a5-0000-0000-0000-0000000000e1', 'a5a5a5a5-0000-0000-0000-0000000000c1',
   1, 'truckLoad', 100, 9999, 'credit', 0, '2026-03-02 12:00:00+05:30',
   now(), 'a5a5a5a5-0000-0000-0000-0000000000a1');

insert into public.loads
  (quarry_id, customer_id, truck_id, product_id, quantity, unit, rate,
   total_amount, payment_status, paid_amount, loaded_at)
values
  ('b5b5b5b5-0000-0000-0000-000000000001', 'b5b5b5b5-0000-0000-0000-0000000000d1',
   'b5b5b5b5-0000-0000-0000-0000000000e1', 'b5b5b5b5-0000-0000-0000-0000000000c1',
   1, 'truckLoad', 100, 31337, 'credit', 0, '2026-03-01 12:00:00+05:30');

insert into public.expenses (quarry_id, category, title, amount, spent_at, truck_id)
values
  ('a5a5a5a5-0000-0000-0000-000000000001', 'fuel', 'T1 diesel', 120,
   '2026-03-01 08:00:00+05:30', 'a5a5a5a5-0000-0000-0000-0000000000e1'),
  ('a5a5a5a5-0000-0000-0000-000000000001', 'spare', 'T2 tyre', 300,
   '2026-03-02 10:00:00+05:30', 'a5a5a5a5-0000-0000-0000-0000000000e2'),
  ('a5a5a5a5-0000-0000-0000-000000000001', 'fuel', 'T2 next day', 999,
   '2026-03-04 00:00:00+05:30', 'a5a5a5a5-0000-0000-0000-0000000000e2'),
  ('a5a5a5a5-0000-0000-0000-000000000001', 'others', 'unlinked', 50,
   '2026-03-02 10:00:00+05:30', null),
  ('b5b5b5b5-0000-0000-0000-000000000001', 'fuel', 'TB diesel', 222,
   '2026-03-01 08:00:00+05:30', 'b5b5b5b5-0000-0000-0000-0000000000e1');

insert into public.expenses
  (quarry_id, category, title, amount, spent_at, truck_id, deleted_at, deleted_by)
values ('a5a5a5a5-0000-0000-0000-000000000001', 'fuel', 'T2 deleted', 4444,
        '2026-03-02 11:00:00+05:30', 'a5a5a5a5-0000-0000-0000-0000000000e2',
        now(), 'a5a5a5a5-0000-0000-0000-0000000000a1');

create function public.zz_login(p uuid) returns void
language sql as $$
  select set_config('request.jwt.claims',
                    json_build_object('sub', p, 'role', 'authenticated')::text, true),
         set_config('request.jwt.claim.sub', p::text, true)
$$;


-- ============================================================================
-- Part 1 — 0046 and 0047 constraints (as postgres)
-- ============================================================================
select is(
  (select array_agg(status order by number) from public.trucks
   where quarry_id = 'a5a5a5a5-0000-0000-0000-000000000001'),
  array['active', 'active', 'active'],
  'a truck inserted without a status, as an older build does, is active'
);

select throws_ok(
  $$update public.trucks set status = 'parked'
    where id = 'a5a5a5a5-0000-0000-0000-0000000000e1'$$,
  '23514',
  null,
  'a status outside active / service is refused'
);

select throws_ok(
  $$insert into public.expenses (quarry_id, category, amount, truck_id)
    values ('a5a5a5a5-0000-0000-0000-000000000001', 'fuel', 1,
            'b5b5b5b5-0000-0000-0000-0000000000e1')$$,
  '23503',
  null,
  'an expense cannot name another quarry''s truck'
);

select throws_ok(
  $$update public.expenses set truck_id = 'b5b5b5b5-0000-0000-0000-0000000000e1'
    where title = 'unlinked'$$,
  '23503',
  null,
  'an expense cannot be moved onto another quarry''s truck'
);


-- ============================================================================
-- Part 2 — quarry A's superuser
-- ============================================================================
select public.zz_login('a5a5a5a5-0000-0000-0000-0000000000a1');
set local role authenticated;

select is(
  (select array_agg(truck_id order by truck_id)
   from public.truck_stats_range('2026-03-01', '2026-03-03')),
  array['a5a5a5a5-0000-0000-0000-0000000000e1',
        'a5a5a5a5-0000-0000-0000-0000000000e2']::uuid[],
  'one row per truck with loads or linked expenses; T3 with neither has none'
);

select is(
  (select array[trip_count::numeric, earnings, quantity, expense_total]
   from public.truck_stats_range('2026-03-01', '2026-03-03')
   where truck_id = 'a5a5a5a5-0000-0000-0000-0000000000e1'),
  array[2, 1500, 15, 120]::numeric[],
  'T1: two trips on the IST edges, 1500 earned, 15 carried, 120 spent; outside and deleted loads left out'
);

select is(
  (select quantity_unit from public.truck_stats_range('2026-03-01', '2026-03-03')
   where truck_id = 'a5a5a5a5-0000-0000-0000-0000000000e1'),
  'mixed',
  'T1 used two units, so the quantity is reported as mixed'
);

select is(
  (select quantity_unit from public.truck_stats_range('2026-03-01', '2026-03-01')
   where truck_id = 'a5a5a5a5-0000-0000-0000-0000000000e1'),
  'truckLoad',
  'on 1 March alone T1 used one unit, which is returned'
);

select is(
  (select array[trip_count::numeric, earnings, quantity, expense_total]
   from public.truck_stats_range('2026-03-01', '2026-03-03')
   where truck_id = 'a5a5a5a5-0000-0000-0000-0000000000e2'),
  array[0, 0, 0, 300]::numeric[],
  'T2 has expenses but no loads: zero trips, and only its live in-range expense'
);

select is(
  (select quantity_unit from public.truck_stats_range('2026-03-01', '2026-03-03')
   where truck_id = 'a5a5a5a5-0000-0000-0000-0000000000e2'),
  null,
  'a truck with no loads has no quantity unit'
);

select is(
  (select coalesce(sum(expense_total), 0)
   from public.truck_stats_range('2026-03-01', '2026-03-03')),
  420::numeric,
  'the unlinked expense belongs to no truck'
);

select throws_ok(
  $$select * from public.truck_stats_range('2026-03-03', '2026-03-01')$$,
  '22023',
  'The end date is before the start date',
  'a backwards range is refused with the shared message'
);

-- A superuser can change the status; the row keeps its other columns.
select lives_ok(
  $$update public.trucks set status = 'service'
    where id = 'a5a5a5a5-0000-0000-0000-0000000000e1'$$,
  'a superuser can set a truck to service'
);

select is(
  (select status || ' ' || number from public.trucks
   where id = 'a5a5a5a5-0000-0000-0000-0000000000e1'),
  'service KL-T-0001',
  'the status is stored'
);


-- ============================================================================
-- Part 3 — other callers
-- ============================================================================

-- A read-only user of quarry A reads the same stats but cannot change status.
reset role;
select public.zz_login('a5a5a5a5-0000-0000-0000-0000000000a2');
set local role authenticated;

select is(
  (select count(*)::int from public.truck_stats_range('2026-03-01', '2026-03-03')),
  2,
  'a read-only user reads the same rows'
);

update public.trucks set status = 'active'
where id = 'a5a5a5a5-0000-0000-0000-0000000000e1';

reset role;
select is(
  (select status from public.trucks
   where id = 'a5a5a5a5-0000-0000-0000-0000000000e1'),
  'service',
  'a read-only user''s status update changes nothing'
);

-- Quarry B sees only quarry B.
select public.zz_login('b5b5b5b5-0000-0000-0000-0000000000b1');
set local role authenticated;

select is(
  (select array_agg(truck_id) from public.truck_stats_range('2026-03-01', '2026-03-03')),
  array['b5b5b5b5-0000-0000-0000-0000000000e1']::uuid[],
  'quarry B sees only its own truck'
);

select is(
  (select array[trip_count::numeric, earnings, expense_total]
   from public.truck_stats_range('2026-03-01', '2026-03-03')),
  array[1, 31337, 222]::numeric[],
  'quarry B''s figures are its own'
);

-- An admin has no quarry and gets no rows.
reset role;
select public.zz_login('a5a5a5a5-0000-0000-0000-0000000000f1');
set local role authenticated;

select is(
  (select count(*)::int from public.truck_stats_range('2026-03-01', '2026-03-03')),
  0,
  'an admin gets no truck rows'
);

reset role;

select * from finish();
rollback;
