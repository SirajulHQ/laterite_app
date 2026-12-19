-- ============================================================================
-- Batch H integrity: migrations 0027 to 0030
-- ----------------------------------------------------------------------------
-- Run with:  supabase test db
--
-- Part 1 reads the catalog. Part 2 drives the real functions as the
-- `authenticated` role with JWT claims set for a real profile, inside this one
-- transaction (rolled back at the end, so nothing is left behind). The HTTP
-- end of the same behaviour is in scripts/test-security.mjs.
--
-- Part 3 states the 0031 lock (UPDATE revoked on the six locked loads columns
-- and on payments) and repeats the payment flows under it. Because 0031 is a
-- real migration, the whole file runs under the lock.
-- ============================================================================

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(79);


-- ── Fixtures (as postgres) ──────────────────────────────────────────────────
insert into public.quarries (id, name) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'HTEST quarry A'),
  ('bbbbbbbb-0000-0000-0000-000000000001', 'HTEST quarry B');

insert into auth.users (id, instance_id, aud, role, email, created_at, updated_at)
values
  ('aaaaaaaa-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'h-a-super@test.invalid', now(), now()),
  ('aaaaaaaa-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'h-a-user@test.invalid', now(), now()),
  ('bbbbbbbb-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'h-b-super@test.invalid', now(), now());

insert into public.profiles (id, quarry_id, name, phone, role) values
  ('aaaaaaaa-0000-0000-0000-0000000000a1', 'aaaaaaaa-0000-0000-0000-000000000001',
   'H A Super', '9000000101', 'superuser'),
  ('aaaaaaaa-0000-0000-0000-0000000000a2', 'aaaaaaaa-0000-0000-0000-000000000001',
   'H A User', '9000000102', 'user'),
  ('bbbbbbbb-0000-0000-0000-0000000000b1', 'bbbbbbbb-0000-0000-0000-000000000001',
   'H B Super', '9000000103', 'superuser');

insert into public.products (id, quarry_id, name, unit, default_rate) values
  ('aaaaaaaa-0000-0000-0000-0000000000c1', 'aaaaaaaa-0000-0000-0000-000000000001',
   'Laterite A', 'truckLoad', 100),
  ('aaaaaaaa-0000-0000-0000-0000000000c2', 'aaaaaaaa-0000-0000-0000-000000000001',
   'Murram A', 'truckLoad', 80),
  ('bbbbbbbb-0000-0000-0000-0000000000c1', 'bbbbbbbb-0000-0000-0000-000000000001',
   'Laterite B', 'truckLoad', 100);

insert into public.customers (id, quarry_id, name, opening_balance) values
  ('aaaaaaaa-0000-0000-0000-0000000000d1', 'aaaaaaaa-0000-0000-0000-000000000001', 'Cust A', 0),
  ('bbbbbbbb-0000-0000-0000-0000000000d1', 'bbbbbbbb-0000-0000-0000-000000000001', 'Cust B', 0);

insert into public.trucks (id, quarry_id, number) values
  ('aaaaaaaa-0000-0000-0000-0000000000e1', 'aaaaaaaa-0000-0000-0000-000000000001', 'KL-H-0001'),
  ('bbbbbbbb-0000-0000-0000-0000000000e1', 'bbbbbbbb-0000-0000-0000-000000000001', 'KL-H-0002');

-- Scratch space the authenticated role may use, and the login helper. Created
-- here, as postgres, because authenticated cannot execute new public functions
-- (0016 changed the default privileges).
create temp table ids (k text primary key, v uuid);
grant all on ids to public;

create temp table upd_log (depth int, total_changed boolean);
grant all on upd_log to public;

create function public.zz_login(p uuid) returns void
language sql as $$
  select set_config('request.jwt.claims',
                    json_build_object('sub', p, 'role', 'authenticated')::text, true),
         set_config('request.jwt.claim.sub', p::text, true)
$$;


-- ============================================================================
-- Part 1 — catalog
-- ============================================================================

-- ── 0027: loads.product_name ────────────────────────────────────────────────
select col_not_null('public', 'loads', 'product_name',
  'loads.product_name is NOT NULL (the backfill left no nulls)');

select col_type_is('public', 'loads', 'product_name', 'text',
  'loads.product_name is text');

select is(
  (select count(*)::int from information_schema.column_privileges
   where table_schema = 'public' and table_name = 'loads'
     and column_name = 'product_name'
     and grantee = 'authenticated' and privilege_type = 'UPDATE'),
  0,
  'authenticated has no UPDATE on loads.product_name'
);

select ok(
  has_column_privilege('authenticated', 'public.loads', 'product_name', 'SELECT'),
  'authenticated can still read loads.product_name'
);

select is(
  (select count(*)::int from pg_constraint
   where conname = 'loads_product_name_ck' and contype = 'c'),
  1,
  'a blank product_name is refused by a check constraint'
);

select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'create_load'),
  1,
  'there is still exactly one create_load (no overload from 0027)'
);

select is(
  (select p.pronargs::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'create_load'),
  16,
  'create_load has 16 parameters including the defaulted labour array'
);

select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'create_load'
     and not p.prosecdef
     and 'search_path=""' = any(p.proconfig)),
  1,
  'create_load is still SECURITY INVOKER with an empty search_path'
);

select is(
  (select count(*)::int from information_schema.routine_privileges
   where routine_schema = 'public' and routine_name = 'create_load'
     and grantee = 'anon'),
  0,
  'anon still cannot execute create_load'
);

select is(
  (select count(*)::int from information_schema.routine_privileges
   where routine_schema = 'public' and routine_name = 'create_load'
     and grantee = 'authenticated' and privilege_type = 'EXECUTE'),
  1,
  'authenticated can still execute create_load'
);

select is(
  (select count(*)::int from pg_trigger
   where tgrelid = 'public.loads'::regclass
     and tgname = 'loads_freeze_product_name'
     and tgenabled = 'O' and not tgisinternal),
  1,
  'loads has the enabled BEFORE INSERT trigger that freezes product_name'
);

select is(
  (select count(*)::int from pg_trigger
   where tgrelid = 'public.loads'::regclass
     and tgname = 'loads_audit' and tgenabled = 'O'),
  1,
  'the loads audit trigger is enabled again after the backfill'
);

-- ── 0028: customer_ledger ───────────────────────────────────────────────────
select is(
  (select pg_get_function_result(p.oid) from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'customer_ledger'),
  'TABLE(entry_type text, entry_id uuid, entry_at timestamp with time zone, amount numeric, balance_after numeric, challan_number text, load_id uuid, truck_number text, receipt_number text, product_name text, quantity numeric, unit measurement_unit, rate numeric, payment_status payment_status, method payment_method, reference text, notes text)',
  'customer_ledger() keeps its result columns, in order'
);

select ok(
  (select p.prosrc !~* 'products' from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'customer_ledger'),
  'customer_ledger() no longer reads products'
);

select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'customer_ledger'
     and not p.prosecdef and 'search_path=""' = any(p.proconfig)),
  1,
  'customer_ledger() is still SECURITY INVOKER with an empty search_path'
);

-- ── 0029: sync_load_payment_state ───────────────────────────────────────────
select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'sync_load_payment_state'
     and p.prosecdef and 'search_path=""' = any(p.proconfig)),
  1,
  'private.sync_load_payment_state is SECURITY DEFINER with an empty search_path'
);

select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'sync_load_payment_state'),
  0,
  'it is not in public, so PostgREST cannot route to it'
);

select ok(
  not has_function_privilege('anon', 'private.sync_load_payment_state(uuid, uuid)', 'EXECUTE'),
  'anon cannot execute sync_load_payment_state'
);

select ok(
  has_function_privilege('authenticated', 'private.sync_load_payment_state(uuid, uuid)', 'EXECUTE'),
  'authenticated can execute it (the invoker RPCs need to call it)'
);

select ok(
  has_function_privilege('service_role', 'private.sync_load_payment_state(uuid, uuid)', 'EXECUTE'),
  'service_role can execute it'
);

-- ── 0030: the resync trigger ────────────────────────────────────────────────
select is(
  (select tgtype::int from pg_trigger
   where tgrelid = 'public.loads'::regclass and tgname = 'loads_resync_payment_state'),
  17,
  'loads_resync_payment_state is an AFTER UPDATE row trigger (tgtype 17)'
);

select set_eq(
  $$select a.attname::text
    from pg_trigger t
    join pg_attribute a on a.attrelid = t.tgrelid and a.attnum = any(t.tgattr)
    where t.tgrelid = 'public.loads'::regclass
      and t.tgname = 'loads_resync_payment_state'$$,
  array['quantity', 'total_amount'],
  'it fires only for UPDATEs that name quantity or total_amount'
);

select ok(
  (select tgqual is not null from pg_trigger
   where tgrelid = 'public.loads'::regclass and tgname = 'loads_resync_payment_state'),
  'and has a WHEN clause, so an unchanged value does nothing'
);

select is(
  (select count(*)::int from pg_trigger
   where tgrelid = 'public.loads'::regclass
     and tgname = 'loads_resync_payment_state' and tgenabled = 'O'),
  1,
  'the trigger is enabled'
);


-- ============================================================================
-- Part 2 — behaviour as an authenticated superuser of quarry A
-- ============================================================================
select public.zz_login('aaaaaaaa-0000-0000-0000-0000000000a1');
set local role authenticated;

select lives_ok(
  $$prepare old_create_load_call(
      uuid, uuid, uuid, numeric, numeric, numeric,
      public.payment_status, public.payment_method, numeric,
      public.measurement_unit, text, text, text, timestamptz, uuid
    ) as
    select public.create_load(
      p_customer_id => $1, p_truck_id => $2, p_product_id => $3,
      p_quantity => $4, p_rate => $5, p_total_amount => $6,
      p_payment_status => $7, p_payment_method => $8, p_paid_amount => $9,
      p_unit => $10, p_driver_name => $11, p_driver_phone => $12,
      p_notes => $13, p_loaded_at => $14, p_id => $15
    )$$,
  'the old 15-argument named create_load call still resolves'
);
deallocate old_create_load_call;

-- L1: paid in full at loading.
insert into ids
select 'L1', (public.create_load(
  p_customer_id  => 'aaaaaaaa-0000-0000-0000-0000000000d1',
  p_truck_id     => 'aaaaaaaa-0000-0000-0000-0000000000e1',
  p_product_id   => 'aaaaaaaa-0000-0000-0000-0000000000c1',
  p_quantity     => 10, p_rate => 100, p_total_amount => 1000,
  p_payment_status => 'paid', p_payment_method => 'cash', p_paid_amount => 1000
)).id;

select is(
  (select product_name from public.loads where id = (select v from ids where k = 'L1')),
  'Laterite A',
  'create_load copies the product name onto the load'
);

select is(
  (select payment_status::text || '/' || paid_amount::text
   from public.loads where id = (select v from ids where k = 'L1')),
  'paid/1000.00',
  'create_load still records the money taken and reconciles the status'
);

-- A rename must not reach the old load.
update public.products set name = 'Laterite A (renamed)'
where id = 'aaaaaaaa-0000-0000-0000-0000000000c1';

select is(
  (select product_name from public.loads where id = (select v from ids where k = 'L1')),
  'Laterite A',
  'renaming the product does not change an old load''s name'
);

insert into ids
select 'L2', (public.create_load(
  p_customer_id  => 'aaaaaaaa-0000-0000-0000-0000000000d1',
  p_truck_id     => 'aaaaaaaa-0000-0000-0000-0000000000e1',
  p_product_id   => 'aaaaaaaa-0000-0000-0000-0000000000c1',
  p_quantity     => 1, p_rate => 100, p_total_amount => 100
)).id;

select is(
  (select product_name from public.loads where id = (select v from ids where k = 'L2')),
  'Laterite A (renamed)',
  'a load created after the rename carries the new name'
);

select is(
  (select product_name from public.customer_ledger(
     'aaaaaaaa-0000-0000-0000-0000000000d1') where entry_id = (select v from ids where k = 'L1')),
  'Laterite A',
  'the ledger shows the frozen name of the old load, not the renamed product'
);

-- A soft-deleted product used to turn the ledger name into null.
select public.soft_delete_product('aaaaaaaa-0000-0000-0000-0000000000c1');

select is(
  (select product_name from public.customer_ledger(
     'aaaaaaaa-0000-0000-0000-0000000000d1') where entry_id = (select v from ids where k = 'L1')),
  'Laterite A',
  'the ledger keeps the name after the product is soft-deleted'
);

select is(
  (select product_name from public.loads where id = (select v from ids where k = 'L1')),
  'Laterite A',
  'and so does the load itself'
);

select throws_ok(
  $$select public.create_load(
      p_customer_id => 'aaaaaaaa-0000-0000-0000-0000000000d1',
      p_truck_id    => 'aaaaaaaa-0000-0000-0000-0000000000e1',
      p_product_id  => 'aaaaaaaa-0000-0000-0000-0000000000c1',
      p_quantity => 1, p_rate => 1, p_total_amount => 1)$$,
  'P0002',
  'Product is not available in this quarry',
  'create_load still refuses a soft-deleted product'
);

-- Frozen against edits.
select throws_ok(
  $$update public.loads set product_name = 'Forged'$$,
  '42501',
  null,
  'a client cannot UPDATE loads.product_name'
);

-- Direct inserts cannot plant a name either.
insert into public.loads (
  id, quarry_id, customer_id, truck_id, product_id, product_name,
  quantity, unit, rate, total_amount)
values (
  'aaaaaaaa-0000-0000-0000-0000000000f1', 'aaaaaaaa-0000-0000-0000-000000000001',
  'aaaaaaaa-0000-0000-0000-0000000000d1', 'aaaaaaaa-0000-0000-0000-0000000000e1',
  'aaaaaaaa-0000-0000-0000-0000000000c2', 'FORGED NAME',
  1, 'truckLoad', 80, 80);

select is(
  (select product_name from public.loads where id = 'aaaaaaaa-0000-0000-0000-0000000000f1'),
  'Murram A',
  'a direct insert gets the product''s real name, whatever it sent'
);

select throws_ok(
  $$insert into public.loads (
      quarry_id, customer_id, truck_id, product_id, product_name,
      quantity, unit, rate, total_amount)
    values (
      'aaaaaaaa-0000-0000-0000-000000000001',
      'aaaaaaaa-0000-0000-0000-0000000000d1', 'aaaaaaaa-0000-0000-0000-0000000000e1',
      'bbbbbbbb-0000-0000-0000-0000000000c1', 'x', 1, 'truckLoad', 1, 1)$$,
  'P0002',
  'Product is not available in this quarry',
  'a direct insert naming another quarry''s product is refused'
);

-- ── An edit that raises the total moves the status ──────────────────────────
-- Count every UPDATE a load receives, with the trigger depth it ran at, to
-- prove the resync does not recurse.
reset role;
create function public.zz_count_updates() returns trigger language plpgsql as $$
begin
  insert into pg_temp.upd_log values (pg_trigger_depth(), old.total_amount is distinct from new.total_amount);
  return null;
end $$;
create trigger zz_count_updates after update on public.loads
  for each row execute function public.zz_count_updates();
select public.zz_login('aaaaaaaa-0000-0000-0000-0000000000a1');
set local role authenticated;

-- L3: paid in full, 1000 against 1000.
insert into ids
select 'L3', (public.create_load(
  p_customer_id  => 'aaaaaaaa-0000-0000-0000-0000000000d1',
  p_truck_id     => 'aaaaaaaa-0000-0000-0000-0000000000e1',
  p_product_id   => 'aaaaaaaa-0000-0000-0000-0000000000c2',
  p_quantity     => 10, p_rate => 100, p_total_amount => 1000,
  p_payment_status => 'paid', p_payment_method => 'upi', p_paid_amount => 1000
)).id;

delete from upd_log;
update public.loads set quantity = 15, total_amount = 1500
where id = (select v from ids where k = 'L3');

select is(
  (select payment_status::text || '/' || paid_amount::text
   from public.loads where id = (select v from ids where k = 'L3')),
  'partial/1000.00',
  'raising a paid load''s total flips it to partial, paid_amount unchanged'
);

select is(
  (select count(*)::int from upd_log),
  2,
  'no recursion: the edit produced exactly two UPDATEs (the edit and one sync)'
);

select is(
  (select max(depth)::int from upd_log),
  2,
  'and the sync ran one level down, never deeper'
);

delete from upd_log;
update public.loads set total_amount = 1000
where id = (select v from ids where k = 'L3');

select is(
  (select payment_status::text from public.loads where id = (select v from ids where k = 'L3')),
  'paid',
  'lowering the total back to what was paid flips it to paid again'
);

delete from upd_log;
update public.loads set notes = 'only a note'
where id = (select v from ids where k = 'L3');

select is(
  (select count(*)::int from upd_log),
  1,
  'an edit that changes neither quantity nor total does not sync (one UPDATE)'
);

delete from upd_log;
update public.loads set quantity = 12, total_amount = 1000
where id = (select v from ids where k = 'L3');

select is(
  (select count(*)::int from upd_log),
  1,
  'a changed quantity with a status that is still right writes nothing extra'
);

delete from upd_log;
update public.loads set quantity = 12, total_amount = 1000
where id = (select v from ids where k = 'L3');

select is(
  (select count(*)::int from upd_log),
  1,
  'rewriting the same values is one UPDATE and no sync'
);

-- A credit load with no payments stays credit when its total moves.
insert into ids
select 'L4', (public.create_load(
  p_customer_id  => 'aaaaaaaa-0000-0000-0000-0000000000d1',
  p_truck_id     => 'aaaaaaaa-0000-0000-0000-0000000000e1',
  p_product_id   => 'aaaaaaaa-0000-0000-0000-0000000000c2',
  p_quantity     => 1, p_rate => 500, p_total_amount => 500
)).id;

update public.loads set total_amount = 900
where id = (select v from ids where k = 'L4');

select is(
  (select payment_status::text || '/' || paid_amount::text
   from public.loads where id = (select v from ids where k = 'L4')),
  'credit/0.00',
  'a credit load stays credit when its total changes'
);

-- A partly paid load: lowering the total to the amount paid settles it.
select public.record_payment(
  p_customer_id => 'aaaaaaaa-0000-0000-0000-0000000000d1',
  p_amount => 400, p_method => 'cash',
  p_load_id => (select v from ids where k = 'L4'));

select is(
  (select payment_status::text from public.loads where id = (select v from ids where k = 'L4')),
  'partial',
  'record_payment against a load still moves it to partial'
);

update public.loads set total_amount = 400
where id = (select v from ids where k = 'L4');

select is(
  (select payment_status::text from public.loads where id = (select v from ids where k = 'L4')),
  'paid',
  'lowering the total to the amount already paid settles the load'
);

-- ── The payment RPCs behave as before, now with a DEFINER sync ──────────────
insert into ids
select 'L5', (public.create_load(
  p_customer_id  => 'aaaaaaaa-0000-0000-0000-0000000000d1',
  p_truck_id     => 'aaaaaaaa-0000-0000-0000-0000000000e1',
  p_product_id   => 'aaaaaaaa-0000-0000-0000-0000000000c2',
  p_quantity     => 1, p_rate => 1000, p_total_amount => 1000,
  p_payment_status => 'credit', p_payment_method => 'credit'
)).id;

select is(
  (select payment_status::text || '/' || payment_method::text
   from public.loads where id = (select v from ids where k = 'L5')),
  'credit/credit',
  'create_load: a credit load starts as credit'
);

insert into ids
select 'P1', (public.record_payment(
  p_customer_id => 'aaaaaaaa-0000-0000-0000-0000000000d1',
  p_amount => 300, p_method => 'upi', p_paid_at => now() - interval '1 hour',
  p_load_id => (select v from ids where k = 'L5'))).id;

select is(
  (select payment_status::text || '/' || paid_amount::text
   from public.loads where id = (select v from ids where k = 'L5')),
  'partial/300.00',
  'record_payment: 300 of 1000 makes it partial'
);

insert into ids
select 'P2', (public.record_payment(
  p_customer_id => 'aaaaaaaa-0000-0000-0000-0000000000d1',
  p_amount => 700, p_method => 'cash',
  p_load_id => (select v from ids where k = 'L5'))).id;

select is(
  (select payment_status::text || '/' || paid_amount::text || '/' || payment_method::text
   from public.loads where id = (select v from ids where k = 'L5')),
  'paid/1000.00/cash',
  'record_payment: the rest settles it, and the method that settled it replaces "credit"'
);

select public.soft_delete_payment((select v from ids where k = 'P2'));

select is(
  (select payment_status::text || '/' || paid_amount::text
   from public.loads where id = (select v from ids where k = 'L5')),
  'partial/300.00',
  'soft_delete_payment moves the load back towards credit'
);

select public.restore_payment((select v from ids where k = 'P2'));

select is(
  (select payment_status::text || '/' || paid_amount::text
   from public.loads where id = (select v from ids where k = 'L5')),
  'paid/1000.00',
  'restore_payment moves it forward again'
);

select public.soft_delete_load((select v from ids where k = 'L5'));
select public.restore_load((select v from ids where k = 'L5'));

select is(
  (select payment_status::text || '/' || paid_amount::text
   from public.loads where id = (select v from ids where k = 'L5')),
  'paid/1000.00',
  'restore_load brings the load back reconciled to its restored payments'
);

select is(
  (select product_name from public.loads where id = (select v from ids where k = 'L5')),
  'Murram A',
  'and the frozen name survives a delete and restore'
);

-- The 0.5 rupee tolerance is unchanged.
insert into ids
select 'L6', (public.create_load(
  p_customer_id  => 'aaaaaaaa-0000-0000-0000-0000000000d1',
  p_truck_id     => 'aaaaaaaa-0000-0000-0000-0000000000e1',
  p_product_id   => 'aaaaaaaa-0000-0000-0000-0000000000c2',
  p_quantity     => 1, p_rate => 1000, p_total_amount => 1000,
  p_payment_status => 'partial', p_payment_method => 'cash', p_paid_amount => 999.6
)).id;

select is(
  (select payment_status::text from public.loads where id = (select v from ids where k = 'L6')),
  'paid',
  'within half a rupee of the total still counts as paid'
);

-- A "paid" load with nothing collected is reconciled to credit.
insert into ids
select 'L7', (public.create_load(
  p_customer_id  => 'aaaaaaaa-0000-0000-0000-0000000000d1',
  p_truck_id     => 'aaaaaaaa-0000-0000-0000-0000000000e1',
  p_product_id   => 'aaaaaaaa-0000-0000-0000-0000000000c2',
  p_quantity     => 1, p_rate => 1000, p_total_amount => 1000,
  p_payment_status => 'paid', p_payment_method => 'cash', p_paid_amount => 0
)).id;

select is(
  (select payment_status::text from public.loads where id = (select v from ids where k = 'L7')),
  'credit',
  'create_load reconciles "paid with nothing collected" to credit'
);


-- ── The DEFINER sync checks who is asking ───────────────────────────────────
-- A load in quarry B, made by B's own superuser.
reset role;
select public.zz_login('bbbbbbbb-0000-0000-0000-0000000000b1');
set local role authenticated;

insert into ids
select 'LB', (public.create_load(
  p_customer_id  => 'bbbbbbbb-0000-0000-0000-0000000000d1',
  p_truck_id     => 'bbbbbbbb-0000-0000-0000-0000000000e1',
  p_product_id   => 'bbbbbbbb-0000-0000-0000-0000000000c1',
  p_quantity     => 1, p_rate => 500, p_total_amount => 500,
  p_payment_status => 'paid', p_payment_method => 'cash', p_paid_amount => 500
)).id;

-- Make it drift, out of band, so a successful sync would be visible.
reset role;
update public.loads set payment_status = 'credit', paid_amount = 0
where id = (select v from ids where k = 'LB');

select public.zz_login('aaaaaaaa-0000-0000-0000-0000000000a1');
set local role authenticated;

select throws_ok(
  format('select private.sync_load_payment_state(%L, %L)',
         'bbbbbbbb-0000-0000-0000-000000000001', (select v from ids where k = 'LB')),
  '42501',
  'Not allowed to reconcile loads in this quarry',
  'sync refuses a superuser of quarry A naming quarry B'
);

select ok(
  private.sync_load_payment_state(
    'aaaaaaaa-0000-0000-0000-000000000001', (select v from ids where k = 'LB')) is null,
  'naming their own quarry with B''s load finds nothing and returns null'
);

reset role;
select is(
  (select payment_status::text || '/' || paid_amount::text
   from public.loads where id = (select v from ids where k = 'LB')),
  'credit/0.00',
  'quarry B''s load is untouched by both attempts'
);

-- A read-only user of the load's own quarry is refused too.
select public.zz_login('aaaaaaaa-0000-0000-0000-0000000000a2');
set local role authenticated;

select throws_ok(
  format('select private.sync_load_payment_state(%L, %L)',
         'aaaaaaaa-0000-0000-0000-000000000001', (select v from ids where k = 'L5')),
  '42501',
  'Not allowed to reconcile loads in this quarry',
  'sync refuses a read-only user, even for their own quarry'
);

-- B's own superuser may.
reset role;
select public.zz_login('bbbbbbbb-0000-0000-0000-0000000000b1');
set local role authenticated;

select is(
  (select (private.sync_load_payment_state(
      'bbbbbbbb-0000-0000-0000-000000000001', (select v from ids where k = 'LB'))).payment_status::text),
  'paid',
  'a superuser of the load''s own quarry can sync it'
);

-- A trusted backend with no auth.uid() (service_role, or SQL as postgres).
reset role;
update public.loads set payment_status = 'credit', paid_amount = 0
where id = (select v from ids where k = 'LB');
select set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);

select is(
  (select (private.sync_load_payment_state(
      'bbbbbbbb-0000-0000-0000-000000000001', (select v from ids where k = 'LB'))).payment_status::text),
  'paid',
  'a caller with no auth.uid() (service_role, SQL) is allowed'
);

select ok(
  private.sync_load_payment_state('bbbbbbbb-0000-0000-0000-000000000001', null) is null,
  'a general payment (no load) is a no-op'
);

-- anon cannot reach it at all.
set local role anon;
select throws_ok(
  format('select private.sync_load_payment_state(%L, %L)',
         'bbbbbbbb-0000-0000-0000-000000000001', (select v from ids where k = 'LB')),
  '42501',
  null,
  'anon cannot call sync_load_payment_state'
);
reset role;


-- ============================================================================
-- Part 3 — the 0031 lock, as the migration really left it
-- ----------------------------------------------------------------------------
-- Nothing here changes a grant: 0031 has already revoked UPDATE on the six
-- locked loads columns and on payments, and the whole file above ran under it
-- too. This part states it outright, and repeats the payment flows to show
-- that nothing 0029 was meant to protect depends on the revoked grants. (The
-- catalog assertion of the exact grant list is in 01_structure.sql.)
-- ============================================================================
select public.zz_login('aaaaaaaa-0000-0000-0000-0000000000a1');
set local role authenticated;

select throws_ok(
  $$update public.loads set product_id = 'aaaaaaaa-0000-0000-0000-0000000000c2'
    where id = (select v from ids where k = 'L5')$$,
  '42501', null,
  'a direct edit of product_id is refused'
);

select throws_ok(
  $$update public.loads set rate = 1 where id = (select v from ids where k = 'L5')$$,
  '42501', null,
  'a direct edit of rate is refused'
);

select throws_ok(
  $$update public.loads set unit = 'tonnes' where id = (select v from ids where k = 'L5')$$,
  '42501', null,
  'a direct edit of unit is refused'
);

select throws_ok(
  $$update public.loads set payment_status = 'credit' where id = (select v from ids where k = 'L5')$$,
  '42501', null,
  'a direct edit of payment_status is refused'
);

select throws_ok(
  $$update public.loads set paid_amount = 1 where id = (select v from ids where k = 'L5')$$,
  '42501', null,
  'a direct edit of paid_amount is refused'
);

select throws_ok(
  $$update public.loads set payment_method = 'upi' where id = (select v from ids where k = 'L5')$$,
  '42501', null,
  'a direct edit of payment_method is refused'
);

select throws_ok(
  $$update public.payments set amount = 1 where id = (select v from ids where k = 'P1')$$,
  '42501', null,
  'a direct edit of a payment''s amount is refused'
);

select throws_ok(
  $$update public.payments set load_id = null where id = (select v from ids where k = 'P1')$$,
  '42501', null,
  'a direct edit of a payment''s load link is refused'
);

insert into ids
select 'L8', (public.create_load(
  p_customer_id  => 'aaaaaaaa-0000-0000-0000-0000000000d1',
  p_truck_id     => 'aaaaaaaa-0000-0000-0000-0000000000e1',
  p_product_id   => 'aaaaaaaa-0000-0000-0000-0000000000c2',
  p_quantity     => 1, p_rate => 1000, p_total_amount => 1000,
  p_payment_status => 'partial', p_payment_method => 'upi', p_paid_amount => 250
)).id;

select is(
  (select payment_status::text || '/' || paid_amount::text
   from public.loads where id = (select v from ids where k = 'L8')),
  'partial/250.00',
  'locked: create_load with money collected still works'
);

insert into ids
select 'L9', (public.create_load(
  p_customer_id  => 'aaaaaaaa-0000-0000-0000-0000000000d1',
  p_truck_id     => 'aaaaaaaa-0000-0000-0000-0000000000e1',
  p_product_id   => 'aaaaaaaa-0000-0000-0000-0000000000c2',
  p_quantity     => 1, p_rate => 1000, p_total_amount => 1000,
  p_payment_status => 'paid', p_payment_method => 'cash', p_paid_amount => 0
)).id;

select is(
  (select payment_status::text from public.loads where id = (select v from ids where k = 'L9')),
  'credit',
  'locked: create_load that must correct the form''s status still works'
);

insert into ids
select 'P3', (public.record_payment(
  p_customer_id => 'aaaaaaaa-0000-0000-0000-0000000000d1',
  p_amount => 750, p_method => 'cash',
  p_load_id => (select v from ids where k = 'L8'))).id;

select is(
  (select payment_status::text || '/' || paid_amount::text
   from public.loads where id = (select v from ids where k = 'L8')),
  'paid/1000.00',
  'locked: record_payment still settles the load'
);

select public.soft_delete_payment((select v from ids where k = 'P3'));

select is(
  (select payment_status::text || '/' || paid_amount::text
   from public.loads where id = (select v from ids where k = 'L8')),
  'partial/250.00',
  'locked: soft_delete_payment still moves it back'
);

select public.restore_payment((select v from ids where k = 'P3'));

select is(
  (select payment_status::text from public.loads where id = (select v from ids where k = 'L8')),
  'paid',
  'locked: restore_payment still moves it forward'
);

select public.soft_delete_load((select v from ids where k = 'L8'));
select public.restore_load((select v from ids where k = 'L8'));

select is(
  (select payment_status::text || '/' || paid_amount::text
   from public.loads where id = (select v from ids where k = 'L8')),
  'paid/1000.00',
  'locked: restore_load still reconciles'
);

update public.loads set total_amount = 2000
where id = (select v from ids where k = 'L8');

select is(
  (select payment_status::text || '/' || paid_amount::text
   from public.loads where id = (select v from ids where k = 'L8')),
  'partial/1000.00',
  'locked: an edit that raises the total still flips a paid load to partial'
);

select lives_ok(
  $$update public.loads set driver_name = 'Sunil', notes = 'edited', quantity = 2
    where id = (select v from ids where k = 'L8')$$,
  'locked: the editable columns can still be edited'
);

select * from finish();
rollback;
