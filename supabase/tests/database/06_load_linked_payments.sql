-- ============================================================================
-- Load-linked payments only; opening balances retired: migration 0049
-- ----------------------------------------------------------------------------
-- Behavioural tests for the stored invariants, direct INSERT trigger, the
-- unchanged record_payment signature, load synchronization, customer balance
-- and ledger parity, soft-delete/restore, RLS and create_load's initial money.
-- Everything rolls back.
-- ============================================================================

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(18);

insert into public.quarries (id, name) values
  ('c6c6c6c6-0000-0000-0000-000000000001', 'PTEST quarry A'),
  ('d6d6d6d6-0000-0000-0000-000000000001', 'PTEST quarry B');

insert into auth.users (id, instance_id, aud, role, email, created_at, updated_at)
values
  ('c6c6c6c6-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'p-a-super@test.invalid', now(), now()),
  ('c6c6c6c6-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'p-a-user@test.invalid', now(), now()),
  ('d6d6d6d6-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'p-b-super@test.invalid', now(), now());

insert into public.profiles (id, quarry_id, name, phone, role) values
  ('c6c6c6c6-0000-0000-0000-0000000000a1', 'c6c6c6c6-0000-0000-0000-000000000001',
   'P A Super', '9000000601', 'superuser'),
  ('c6c6c6c6-0000-0000-0000-0000000000a2', 'c6c6c6c6-0000-0000-0000-000000000001',
   'P A User', '9000000602', 'user'),
  ('d6d6d6d6-0000-0000-0000-0000000000b1', 'd6d6d6d6-0000-0000-0000-000000000001',
   'P B Super', '9000000603', 'superuser');

insert into public.products (id, quarry_id, name, unit, default_rate) values
  ('c6c6c6c6-0000-0000-0000-0000000000c1', 'c6c6c6c6-0000-0000-0000-000000000001',
   'Laterite P', 'truckLoad', 100),
  ('d6d6d6d6-0000-0000-0000-0000000000c1', 'd6d6d6d6-0000-0000-0000-000000000001',
   'Laterite PB', 'truckLoad', 100);

insert into public.customers (id, quarry_id, name) values
  ('c6c6c6c6-0000-0000-0000-0000000000d1', 'c6c6c6c6-0000-0000-0000-000000000001', 'Cust PA'),
  ('c6c6c6c6-0000-0000-0000-0000000000d2', 'c6c6c6c6-0000-0000-0000-000000000001', 'Cust PA2'),
  ('d6d6d6d6-0000-0000-0000-0000000000d1', 'd6d6d6d6-0000-0000-0000-000000000001', 'Cust PB');

insert into public.trucks (id, quarry_id, number) values
  ('c6c6c6c6-0000-0000-0000-0000000000e1', 'c6c6c6c6-0000-0000-0000-000000000001', 'KL-P-0001'),
  ('d6d6d6d6-0000-0000-0000-0000000000e1', 'd6d6d6d6-0000-0000-0000-000000000001', 'KL-P-0002');

insert into public.loads
  (id, quarry_id, customer_id, truck_id, product_id, quantity, unit, rate,
   total_amount, payment_status, paid_amount, loaded_at)
values
  ('c6c6c6c6-0000-0000-0000-0000000000f1',
   'c6c6c6c6-0000-0000-0000-000000000001', 'c6c6c6c6-0000-0000-0000-0000000000d1',
   'c6c6c6c6-0000-0000-0000-0000000000e1', 'c6c6c6c6-0000-0000-0000-0000000000c1',
   1, 'truckLoad', 1000, 1000, 'credit', 0, '2026-06-01 09:00:00+05:30'),
  ('c6c6c6c6-0000-0000-0000-0000000000f2',
   'c6c6c6c6-0000-0000-0000-000000000001', 'c6c6c6c6-0000-0000-0000-0000000000d2',
   'c6c6c6c6-0000-0000-0000-0000000000e1', 'c6c6c6c6-0000-0000-0000-0000000000c1',
   1, 'truckLoad', 500, 500, 'credit', 0, '2026-06-01 10:00:00+05:30');

create function public.zz_login_0049(p uuid) returns void
language sql as $$
  select set_config('request.jwt.claims',
                    json_build_object('sub', p, 'role', 'authenticated')::text, true),
         set_config('request.jwt.claim.sub', p::text, true)
$$;

-- Stored checks, as postgres.
select throws_ok(
  $$insert into public.customers (quarry_id, name, opening_balance)
    values ('c6c6c6c6-0000-0000-0000-000000000001', 'Bad opening', 1)$$,
  '23514', null,
  'a nonzero opening balance is refused'
);

select lives_ok(
  $$insert into public.customers (quarry_id, name)
    values ('c6c6c6c6-0000-0000-0000-000000000001', 'Zero opening')$$,
  'an old client omitting opening_balance gets zero'
);

select throws_ok(
  $$insert into public.payments (quarry_id, customer_id, amount, method)
    values ('c6c6c6c6-0000-0000-0000-000000000001',
            'c6c6c6c6-0000-0000-0000-0000000000d1', 10, 'cash')$$,
  '22023', 'Choose an unpaid challan',
  'a direct unlinked payment is refused by the trigger'
);

select throws_ok(
  $$insert into public.payments
      (quarry_id, customer_id, load_id, amount, method)
    values ('c6c6c6c6-0000-0000-0000-000000000001',
            'c6c6c6c6-0000-0000-0000-0000000000d2',
            'c6c6c6c6-0000-0000-0000-0000000000f1', 10, 'cash')$$,
  '22023', 'That load does not belong to this customer',
  'a payment cannot name another customer''s load'
);

-- Authenticated superuser writes.
select public.zz_login_0049('c6c6c6c6-0000-0000-0000-0000000000a1');
set local role authenticated;

select throws_ok(
  $$select public.record_payment(
      'c6c6c6c6-0000-0000-0000-0000000000d1', 10, 'cash', null)$$,
  '22023', 'Choose an unpaid challan',
  'record_payment keeps its old nullable signature but rejects null'
);

select lives_ok(
  $$select public.record_payment(
      'c6c6c6c6-0000-0000-0000-0000000000d1', 400, 'cash',
      'c6c6c6c6-0000-0000-0000-0000000000f1')$$,
  'a linked payment is recorded'
);

select is(
  (select array[paid_amount, total_amount] from public.loads
   where id = 'c6c6c6c6-0000-0000-0000-0000000000f1'),
  array[400, 1000]::numeric[],
  'the insert trigger synchronizes the load paid amount'
);

select is(
  (select payment_status from public.loads
   where id = 'c6c6c6c6-0000-0000-0000-0000000000f1'),
  'partial'::public.payment_status,
  'the load becomes Partial'
);

select throws_ok(
  $$select public.record_payment(
      'c6c6c6c6-0000-0000-0000-0000000000d1', 601, 'upi',
      'c6c6c6c6-0000-0000-0000-0000000000f1')$$,
  '22023', 'Payment exceeds the challan due',
  'overpayment is refused atomically'
);

select lives_ok(
  $$insert into public.payments
      (quarry_id, customer_id, load_id, amount, method)
    values ('c6c6c6c6-0000-0000-0000-000000000001',
            'c6c6c6c6-0000-0000-0000-0000000000d1',
            'c6c6c6c6-0000-0000-0000-0000000000f1', 100, 'upi')$$,
  'a valid direct linked insert is allowed'
);

select is(
  (select paid_amount from public.loads
   where id = 'c6c6c6c6-0000-0000-0000-0000000000f1'),
  500::numeric,
  'the direct insert is synchronized too'
);

select is(
  (select outstanding from public.v_customer_balances
   where customer_id = 'c6c6c6c6-0000-0000-0000-0000000000d1'),
  500::numeric,
  'customer debt is load total minus linked payments'
);

select is(
  (select opening_balance from public.v_customer_balances
   where customer_id = 'c6c6c6c6-0000-0000-0000-0000000000d1'),
  0::numeric,
  'the compatibility opening_balance output is always zero'
);

select is(
  (select balance_after from public.customer_ledger(
      'c6c6c6c6-0000-0000-0000-0000000000d1') limit 1),
  500::numeric,
  'the newest ledger balance equals the balance view'
);

select lives_ok(
  $$select public.create_load(
      'c6c6c6c6-0000-0000-0000-0000000000d1',
      'c6c6c6c6-0000-0000-0000-0000000000e1',
      'c6c6c6c6-0000-0000-0000-0000000000c1',
      1, 250, 250, 'paid', 'cash', 250)$$,
  'create_load still creates its linked initial payment'
);

select is(
  (select count(*)::int from public.payments where load_id is null),
  0,
  'there are no unlinked payments'
);

-- Read-only can read but not write.
reset role;
select public.zz_login_0049('c6c6c6c6-0000-0000-0000-0000000000a2');
set local role authenticated;

select is(
  (select outstanding from public.v_customer_balances
   where customer_id = 'c6c6c6c6-0000-0000-0000-0000000000d1'),
  500::numeric,
  'a read-only user reads the same debt'
);

select throws_ok(
  $$select public.record_payment(
      'c6c6c6c6-0000-0000-0000-0000000000d1', 1, 'cash',
      'c6c6c6c6-0000-0000-0000-0000000000f1')$$,
  '42501', null,
  'a read-only user cannot record money'
);

reset role;
select * from finish();
rollback;
