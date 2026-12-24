-- ============================================================================
-- Padhaar amount rule: migration 0032
-- ----------------------------------------------------------------------------
-- Run with:  supabase test db
--
-- Part 1 reads the catalog. Part 2 writes expenses as the `authenticated`
-- superuser of a quarry, the way the app does (plain INSERT and UPDATE on the
-- table), and checks what the server stored. Part 3 checks the CHECK on its own
-- (trigger off) and what a legacy row with a wrong amount does, as postgres.
-- Everything is rolled back at the end.
-- ============================================================================

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(36);


-- ── Fixtures (as postgres) ──────────────────────────────────────────────────
insert into public.quarries (id, name)
values ('cccccccc-0000-0000-0000-000000000001', 'PTEST quarry');

insert into auth.users (id, instance_id, aud, role, email, created_at, updated_at)
values ('cccccccc-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-000000000000',
        'authenticated', 'authenticated', 'p-super@test.invalid', now(), now());

insert into public.profiles (id, quarry_id, name, phone, role)
values ('cccccccc-0000-0000-0000-0000000000a1', 'cccccccc-0000-0000-0000-000000000001',
        'P Super', '9000000201', 'superuser');

insert into public.labour (
  id, quarry_id, name, salary, role, wage_type, wage_rate, wage_effective_from
)
values ('cccccccc-0000-0000-0000-0000000000b1', 'cccccccc-0000-0000-0000-000000000001',
        'P Labour', 1000, 'Loader', 'daily', 1000,
        timezone(private.app_timezone(), now())::date - 13);

-- 0050 makes salary mirrors real payroll deductions. Give this legacy mirror
-- fixture enough reviewed, present-day earnings for both its insert and edit.
insert into public.labour_attendance (
  quarry_id, labour_id, attendance_date, status
)
select 'cccccccc-0000-0000-0000-000000000001',
       'cccccccc-0000-0000-0000-0000000000b1',
       d::date,
       'present'::public.labour_attendance_status
from generate_series(
  timezone(private.app_timezone(), now())::date - 13,
  timezone(private.app_timezone(), now())::date,
  interval '1 day'
) d;

create temp table cnt (k text primary key, n int);
grant all on cnt to public;

create function public.zz_login(p uuid) returns void
language sql as $$
  select set_config('request.jwt.claims',
                    json_build_object('sub', p, 'role', 'authenticated')::text, true),
         set_config('request.jwt.claim.sub', p::text, true)
$$;


-- ============================================================================
-- Part 1 — catalog
-- ============================================================================
select is(
  (select tgtype::int from pg_trigger
   where tgrelid = 'public.expenses'::regclass and tgname = 'expenses_padhaar_amount'
     and tgenabled = 'O'),
  23,
  'expenses_padhaar_amount is an enabled BEFORE INSERT OR UPDATE row trigger (tgtype 23)'
);

select is(
  (select tgattr::text from pg_trigger
   where tgrelid = 'public.expenses'::regclass and tgname = 'expenses_padhaar_amount'),
  '',
  'it has no column list, so any UPDATE of a row passes through it'
);

select is(
  (select convalidated from pg_constraint
   where conrelid = 'public.expenses'::regclass and conname = 'expenses_padhaar_amount_ck'),
  false,
  'expenses_padhaar_amount_ck exists and is NOT VALID (to be validated by hand)'
);

select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'padhaar_amount_rule'
     and not p.prosecdef and 'search_path=""' = any(p.proconfig)),
  1,
  'the trigger function pins an empty search_path and is not SECURITY DEFINER'
);


-- ============================================================================
-- Part 2 — as the superuser of the quarry
-- ============================================================================
select public.zz_login('cccccccc-0000-0000-0000-0000000000a1');
set local role authenticated;

-- The server overrides a wrong client amount.
insert into public.expenses (id, quarry_id, category, title, amount, quantity, rate)
values ('eeeeeeee-0000-0000-0000-000000000001', 'cccccccc-0000-0000-0000-000000000001',
        'padhaar', 'p1', 1, 2.5, 10.55);

select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-000000000001'),
  '26.38',
  '2.5 x 10.55 = 26.375 is stored as 26.38, not the 1 the client sent'
);

insert into public.expenses (id, quarry_id, category, title, amount, quantity, rate)
values ('eeeeeeee-0000-0000-0000-000000000002', 'cccccccc-0000-0000-0000-000000000001',
        'padhaar', 'p2', 999, 0.009, 15);

select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-000000000002'),
  '0.14',
  '0.009 x 15 = 0.135 (0.13499999999999998 in float) is stored as 0.14'
);

insert into public.expenses (id, quarry_id, category, title, amount, quantity, rate)
values ('eeeeeeee-0000-0000-0000-000000000003', 'cccccccc-0000-0000-0000-000000000001',
        'padhaar', 'p3', 0, 3.3333, 3);

select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-000000000003'),
  '10.00',
  '3.3333 x 3 = 9.9999 rounds up to 10.00'
);

insert into public.expenses (id, quarry_id, category, title, amount, quantity, rate)
values ('eeeeeeee-0000-0000-0000-000000000004', 'cccccccc-0000-0000-0000-000000000001',
        'padhaar', 'p4', 1000, 5, 200);

select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-000000000004'),
  '1000.00',
  'a correct client amount is stored as it was'
);

insert into public.expenses (id, quarry_id, category, title, amount, quantity, rate)
values ('eeeeeeee-0000-0000-0000-000000000005', 'cccccccc-0000-0000-0000-000000000001',
        'padhaar', 'p5', 5, 1234.5678, 99.99);

select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-000000000005'),
  '123444.43',
  '1234.5678 x 99.99 = 123444.434122 is stored as 123444.43'
);

-- Updates.
update public.expenses set quantity = 4 where id = 'eeeeeeee-0000-0000-0000-000000000001';
select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-000000000001'),
  '42.20',
  'changing the quantity recomputes the amount from the stored rate'
);

update public.expenses set amount = 5 where id = 'eeeeeeee-0000-0000-0000-000000000001';
select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-000000000001'),
  '42.20',
  'writing a wrong amount directly is put back'
);

update public.expenses set rate = 20 where id = 'eeeeeeee-0000-0000-0000-000000000001';
select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-000000000001'),
  '80.00',
  'changing the rate recomputes the amount from the stored quantity'
);

-- ── Audit: an UPDATE that changes nothing writes no audit row ───────────────
-- The row is at 4 x 20 = 80.00 now. Remember how many entries it has.
insert into cnt
select 'e1', count(*)::int from public.audit_log
where record_id = 'eeeeeeee-0000-0000-0000-000000000001';

update public.expenses set title = title
where id = 'eeeeeeee-0000-0000-0000-000000000001';

select is(
  (select count(*)::int from public.audit_log
   where record_id = 'eeeeeeee-0000-0000-0000-000000000001'),
  (select n from cnt where k = 'e1'),
  'an UPDATE that changes nothing writes no audit row'
);

update public.expenses set amount = 1
where id = 'eeeeeeee-0000-0000-0000-000000000001';

select is(
  (select count(*)::int from public.audit_log
   where record_id = 'eeeeeeee-0000-0000-0000-000000000001'),
  (select n from cnt where k = 'e1'),
  'a wrong amount the trigger puts straight back nets out to no change and no audit row'
);

update public.expenses set amount = 80
where id = 'eeeeeeee-0000-0000-0000-000000000001';

select is(
  (select count(*)::int from public.audit_log
   where record_id = 'eeeeeeee-0000-0000-0000-000000000001'),
  (select n from cnt where k = 'e1'),
  're-sending the correct amount writes no audit row either'
);

update public.expenses set notes = 'a real change'
where id = 'eeeeeeee-0000-0000-0000-000000000001';

select is(
  (select count(*)::int from public.audit_log
   where record_id = 'eeeeeeee-0000-0000-0000-000000000001'),
  (select n from cnt where k = 'e1') + 1,
  'a real change writes exactly one audit row'
);

-- ── Other categories are untouched ──────────────────────────────────────────
insert into public.expenses (id, quarry_id, category, title, amount, quantity, rate)
values ('eeeeeeee-0000-0000-0000-000000000006', 'cccccccc-0000-0000-0000-000000000001',
        'fuel', 'f1', 500, 3, 7);

select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-000000000006'),
  '500.00',
  'a fuel expense is not touched, even with a quantity and rate on it (not 3 x 7)'
);

insert into public.expenses (id, quarry_id, category, title, amount, hours, hourly_rate)
values ('eeeeeeee-0000-0000-0000-000000000007', 'cccccccc-0000-0000-0000-000000000001',
        'tipper', 't1', 200, 2, 100);

select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-000000000007'),
  '200.00',
  'an hourly (tipper) expense keeps the amount it was given'
);

update public.expenses set amount = 777 where id = 'eeeeeeee-0000-0000-0000-000000000006';

select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-000000000006'),
  '777.00',
  'and a non-padhaar amount can still be edited'
);

-- ── Switching category ──────────────────────────────────────────────────────
insert into public.expenses (id, quarry_id, category, title, amount, quantity, rate)
values ('eeeeeeee-0000-0000-0000-000000000008', 'cccccccc-0000-0000-0000-000000000001',
        'padhaar', 'sw', 20, 2, 10);

update public.expenses
set category = 'fuel', quantity = null, rate = null, amount = 150
where id = 'eeeeeeee-0000-0000-0000-000000000008';

select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-000000000008'),
  '150.00',
  'padhaar -> fuel (as the form does it: quantity and rate cleared) keeps the new amount'
);

update public.expenses
set category = 'padhaar', quantity = 3, rate = 5, amount = 1
where id = 'eeeeeeee-0000-0000-0000-000000000008';

select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-000000000008'),
  '15.00',
  'fuel -> padhaar with quantity and rate takes the computed amount'
);

-- ── Padhaar without quantity or rate: as 0018 left it ───────────────────────
insert into public.expenses (id, quarry_id, category, title, amount, quantity, rate)
values ('eeeeeeee-0000-0000-0000-000000000009', 'cccccccc-0000-0000-0000-000000000001',
        'padhaar', 'nq', 123, null, null);

select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-000000000009'),
  '123.00',
  'padhaar with neither quantity nor rate is allowed and keeps its amount'
);

insert into public.expenses (id, quarry_id, category, title, amount, quantity, rate)
values ('eeeeeeee-0000-0000-0000-00000000000a', 'cccccccc-0000-0000-0000-000000000001',
        'padhaar', 'nr', 77, 2, null);

select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-00000000000a'),
  '77.00',
  'padhaar with a quantity but no rate is allowed and keeps its amount'
);

update public.expenses set rate = 10 where id = 'eeeeeeee-0000-0000-0000-00000000000a';

select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-00000000000a'),
  '20.00',
  'once the rate is filled in, the amount follows the rule'
);

select throws_ok(
  $$insert into public.expenses (quarry_id, category, title, amount, quantity, rate)
    values ('cccccccc-0000-0000-0000-000000000001', 'padhaar', 'z', 0, 0, 10)$$,
  '23514', null,
  '0018 still refuses a zero quantity'
);

select throws_ok(
  $$insert into public.expenses (quarry_id, category, title, amount, quantity, rate)
    values ('cccccccc-0000-0000-0000-000000000001', 'padhaar', 'z', 0, 2, 0)$$,
  '23514', null,
  '0018 still refuses a zero rate'
);

-- ── The salary mirror still follows its expense ─────────────────────────────
insert into public.expenses (id, quarry_id, category, title, amount, labour_id)
values ('eeeeeeee-0000-0000-0000-00000000000b', 'cccccccc-0000-0000-0000-000000000001',
        'salary', 'P Labour', 12000, 'cccccccc-0000-0000-0000-0000000000b1');

select is(
  (select amount::text from public.salary_payments
   where id = 'eeeeeeee-0000-0000-0000-00000000000b'),
  '12000.00',
  'a salary expense still creates its salary_payments mirror with the same amount'
);

update public.expenses set amount = 13000 where id = 'eeeeeeee-0000-0000-0000-00000000000b';

select is(
  (select amount::text from public.salary_payments
   where id = 'eeeeeeee-0000-0000-0000-00000000000b'),
  '13000.00',
  'and the mirror follows an edit'
);

-- ── Soft delete and restore of a padhaar expense ────────────────────────────
select public.soft_delete_expense('eeeeeeee-0000-0000-0000-000000000004');

-- A deleted row is invisible to the caller, so look at it as postgres.
reset role;
select is(
  (select (deleted_at is not null)::text || '/' || amount::text
   from public.expenses
   where id = 'eeeeeeee-0000-0000-0000-000000000004'),
  'true/1000.00',
  'soft_delete_expense works on a padhaar expense and leaves its amount alone'
);

select public.zz_login('cccccccc-0000-0000-0000-0000000000a1');
set local role authenticated;
select public.restore_expense('eeeeeeee-0000-0000-0000-000000000004');

select is(
  (select (deleted_at is null)::text || '/' || amount::text
   from public.expenses where id = 'eeeeeeee-0000-0000-0000-000000000004'),
  'true/1000.00',
  'restore_expense brings it back unchanged'
);


-- ============================================================================
-- Part 3 — the CHECK on its own, and legacy rows (as postgres)
-- ============================================================================
reset role;

-- The CHECK is a second layer: with the trigger off, a wrong amount is refused.
alter table public.expenses disable trigger expenses_padhaar_amount;

select throws_ok(
  $$insert into public.expenses (quarry_id, category, title, amount, quantity, rate)
    values ('cccccccc-0000-0000-0000-000000000001', 'padhaar', 'bad', 999, 2, 10)$$,
  '23514', null,
  'with the trigger off, the CHECK still refuses amount <> round(quantity * rate, 2)'
);

alter table public.expenses enable trigger expenses_padhaar_amount;

-- Two legacy rows, as production may hold them: written before the rule, with
-- an amount that is not quantity x rate. Built by taking the constraint off,
-- inserting with the trigger off, and putting the constraint back NOT VALID.
alter table public.expenses drop constraint expenses_padhaar_amount_ck;
alter table public.expenses disable trigger expenses_padhaar_amount;

insert into public.expenses (id, quarry_id, category, title, amount, quantity, rate) values
  ('eeeeeeee-0000-0000-0000-0000000000c1', 'cccccccc-0000-0000-0000-000000000001',
   'padhaar', 'legacy 1', 999, 2, 10),
  ('eeeeeeee-0000-0000-0000-0000000000c2', 'cccccccc-0000-0000-0000-000000000001',
   'padhaar', 'legacy 2', 888, 3, 10);

alter table public.expenses enable trigger expenses_padhaar_amount;
alter table public.expenses
  add constraint expenses_padhaar_amount_ck
  check (category <> 'padhaar' or quantity is null or rate is null
         or amount = round(quantity * rate, 2))
  not valid;

select public.zz_login('cccccccc-0000-0000-0000-0000000000a1');
set local role authenticated;

select lives_ok(
  $$select public.soft_delete_expense('eeeeeeee-0000-0000-0000-0000000000c1')$$,
  'a legacy row with a wrong amount can still be soft-deleted (the trigger corrects it first)'
);

reset role;

select is(
  (select amount::text from public.expenses where id = 'eeeeeeee-0000-0000-0000-0000000000c1'),
  '20.00',
  'and was corrected to quantity x rate on the way'
);

select throws_ok(
  $$alter table public.expenses validate constraint expenses_padhaar_amount_ck$$,
  '23514', null,
  'VALIDATE fails while an uncorrected legacy row exists (the pre-flight check is needed)'
);

update public.expenses set notes = 'touched' where id = 'eeeeeeee-0000-0000-0000-0000000000c2';

select lives_ok(
  $$alter table public.expenses validate constraint expenses_padhaar_amount_ck$$,
  'VALIDATE succeeds once every row is consistent'
);

select is(
  (select convalidated from pg_constraint
   where conrelid = 'public.expenses'::regclass and conname = 'expenses_padhaar_amount_ck'),
  true,
  'and the constraint is then validated (all of this is rolled back)'
);

select * from finish();
rollback;
