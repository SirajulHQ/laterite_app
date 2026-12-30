-- ============================================================================
-- Structural guarantees
-- ----------------------------------------------------------------------------
-- Run with:  supabase test db
--
-- These assertions are about the *shape* of the schema, not about behaviour, so
-- running them as `postgres` is legitimate — they read the catalog rather than
-- reading data. The behavioural proofs (tenant isolation, role enforcement,
-- soft-delete invisibility, the audit log) all have to run as `authenticated`
-- with a real JWT, which Postgres cannot honestly simulate from inside a
-- migration test; those live in scripts/test-security.mjs.
--
-- What this file is good for is catching the class of mistake that behavioural
-- tests miss: a future migration adding a table and forgetting to revoke the
-- Supabase default grants, or adding a view without security_invoker, or
-- granting UPDATE on deleted_at. A behavioural suite only notices once someone
-- writes a test for the new table. These checks are blanket: they assert over
-- *every* table, *every* view and *every* function.
-- ============================================================================

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(99);


-- ── RLS is on, everywhere ───────────────────────────────────────────────────
select is(
  (select count(*)::int
   from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity),
  0,
  'every table in public has RLS enabled'
);

select is(
  (select count(*)::int
   from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r'),
  17,
  'public holds exactly 17 tables (8 original domain + 3 payroll event + quarries, profiles, quarry_members, two counter tables, audit_log)'
);


-- ── No hard deletes, for anyone ─────────────────────────────────────────────
select is(
  (select count(*)::int from pg_policies
   where schemaname = 'public' and cmd in ('DELETE', 'ALL')),
  0,
  'no DELETE policy (and no ALL policy) exists on any table'
);

select is(
  (select count(*)::int from information_schema.table_privileges
   where table_schema = 'public'
     and grantee = 'authenticated'
     and privilege_type = 'DELETE'),
  0,
  'authenticated has no DELETE privilege on any table'
);

select is(
  (select count(*)::int from information_schema.table_privileges
   where table_schema = 'public'
     and grantee = 'authenticated'
     and privilege_type = 'TRUNCATE'),
  0,
  'authenticated cannot TRUNCATE either'
);


-- ── anon gets nothing at all ────────────────────────────────────────────────
-- Supabase's default privileges grant ALL on new objects in public to anon, so
-- this is the check that catches a future migration forgetting to revoke.
select is(
  (select count(*)::int from information_schema.table_privileges
   where table_schema = 'public' and grantee = 'anon'),
  0,
  'anon has no privilege on any table or view in public'
);

select is(
  (select count(*)::int from information_schema.routine_privileges
   where routine_schema = 'public' and grantee = 'anon'),
  0,
  'anon cannot execute any function in public'
);

select ok(
  not has_schema_privilege('anon', 'private', 'USAGE'),
  'anon cannot reach the private schema'
);


-- ── Extension functions are isolated in extensions schema ───────────────────
-- pg_trgm and other extensions must live in extensions, not public, so their
-- helper functions are not exposed through PostgREST.
select is(
  (select count(*)::int
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   join pg_depend d on d.objid = p.oid and d.classid = 'pg_proc'::regclass
   where n.nspname = 'public' and d.deptype = 'e'),
  0,
  'no extension-owned functions remain in public'
);

select is(
  (select count(*)::int
   from pg_extension
   where extname = 'pg_trgm' and extnamespace = (
     select oid from pg_namespace where nspname = 'extensions'
   )),
  1,
  'pg_trgm extension lives in extensions schema'
);


-- ── Every function in public is on the explicit allow-list ──────────────────
-- This catches a future migration adding a function and forgetting to revoke
-- anon, or accidentally installing an extension in public.
select set_eq(
  $$select p.proname::text
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f'
    order by p.proname$$,
  array[
    -- 0055: whole-quarry deletion for the admin console. service_role only.
    'admin_delete_quarry',
    'admin_revoke_user_sessions',
    -- 0057: replace a user's quarry memberships. service_role only.
    'admin_set_user_quarries',
    -- 0052: per-user loads + expenses for the admin Users screens. service_role
    -- only. Deliberately listed here so adding it was a decision.
    'admin_user_activity',
    'create_load',
    'custom_access_token_hook',
    -- 0024: one customer's merged, paged ledger. Deliberately listed here so
    -- adding it was a decision, not an oversight.
    'customer_ledger',
    -- 0033: the Daily Report over a date range (per-day rows plus a total row).
    -- Deliberately listed here so adding it was a decision, not an oversight.
    'daily_report_range',
    'ensure_quarry_counter',
    -- 0023: filtered total for the Expenses screen. Deliberately listed here
    -- so adding it was a decision, not an oversight.
    'expenses_summary',
    -- 0050: bounded labour payroll reads and guarded event writes.
    'labour_attendance_month',
    'labour_history_counts',
    'labour_payroll_summary',
    'labour_wage_ledger',
    'log_labour_overtime',
    -- 0034/0038: filtered Sales History totals and truthful quantity unit.
    -- This must remain the only function added to this allow-list here.
    'loads_summary',
    -- 0022: filtered total for the Payments screen. Deliberately listed here
    -- so adding it was a decision, not an oversight.
    'payments_summary',
    'pay_labour_wages',
    -- 0033: the product breakdown over the same range. Deliberately listed here
    -- so adding it was a decision, not an oversight.
    'product_report_range',
    'quarry_dashboard',
    'recently_deleted',
    'record_labour_advance',
    'record_labour_payment',
    'record_payment',
    'restore_customer',
    'restore_expense',
    'restore_labour_advance',
    'restore_labour_overtime',
    'restore_labour',
    'restore_load',
    'restore_payment',
    'restore_product',
    'restore_salary_payment',
    'restore_truck',
    'sales_trend',
    'save_labour_worker',
    'set_labour_attendance',
    'soft_delete_customer',
    'soft_delete_expense',
    'soft_delete_labour_advance',
    'soft_delete_labour_overtime',
    'soft_delete_labour',
    'soft_delete_load',
    'soft_delete_payment',
    'soft_delete_product',
    'soft_delete_salary_payment',
    'soft_delete_truck',
    -- 0048: per-truck trips, earnings and linked expenses over a range.
    -- Deliberately listed here so adding it was a decision, not an oversight.
    'truck_stats_range'
  ],
  'every function in public is on the known allow-list'
);


-- ── authenticated and anon ──────────────────────────────────────────────────

select ok(
  has_schema_privilege('authenticated', 'private', 'USAGE'),
  'authenticated can reach private (policy evaluation needs it)'
);


-- ── Immutable columns ───────────────────────────────────────────────────────
-- The soft-delete markers being ungranted is what stops a client faking a
-- delete or quietly un-deleting a row by hand.
select is(
  (select count(*)::int from information_schema.column_privileges
   where table_schema = 'public'
     and grantee = 'authenticated'
     and privilege_type = 'UPDATE'
     and column_name in ('deleted_at', 'deleted_by', 'quarry_id', 'created_at', 'id')),
  0,
  'deleted_at, deleted_by, quarry_id, created_at and id are not updatable by authenticated'
);

-- Everything on a load that is fixed once it exists: the number (0006), the
-- product, its name, the frozen price and unit, and the payment snapshot that
-- only sync_load_payment_state may write (0027, 0029, 0031).
select is(
  (select count(*)::int from information_schema.column_privileges
   where table_schema = 'public'
     and table_name = 'loads'
     and grantee = 'authenticated'
     and privilege_type = 'UPDATE'
     and column_name in (
       'challan_number', 'product_id', 'product_name', 'rate', 'unit',
       'payment_status', 'paid_amount', 'payment_method')),
  0,
  'loads: challan_number, product_id, product_name, rate, unit, payment_status, paid_amount and payment_method are frozen'
);

-- The full list, so a column added to the grant later fails here rather than
-- passing unnoticed. These are exactly the columns the edit form sends.
select set_eq(
  $$select column_name::text from information_schema.column_privileges
    where table_schema = 'public'
      and table_name = 'loads'
      and grantee = 'authenticated'
      and privilege_type = 'UPDATE'$$,
  array['customer_id', 'truck_id', 'driver_name', 'driver_phone',
        'quantity', 'total_amount', 'notes', 'loaded_at'],
  'authenticated can UPDATE exactly the eight editable columns of loads'
);

select ok(
  not has_column_privilege('authenticated', 'public.loads', 'labour_ids', 'UPDATE')
  and not has_column_privilege('authenticated', 'public.loads', 'labour_names', 'UPDATE')
  and not has_column_privilege('authenticated', 'public.loads', 'dispatcher_name', 'UPDATE'),
  'authenticated cannot UPDATE loads labour_ids, labour_names or dispatcher_name'
);

select is(
  (select pg_get_constraintdef(c.oid)
   from pg_constraint c
   where c.conrelid = 'public.loads'::regclass
     and c.conname = 'loads_labour_max_ck'),
  'CHECK ((cardinality(labour_ids) <= 20))',
  'loads_labour_max_ck limits a load to 20 labour IDs'
);

-- Money received is recorded and retired only through the RPCs (0031).
select ok(
  not has_table_privilege('authenticated', 'public.payments', 'UPDATE')
  and not has_any_column_privilege('authenticated', 'public.payments', 'UPDATE'),
  'authenticated has no UPDATE on payments, at table or column level'
);

select ok(
  not has_any_column_privilege('anon', 'public.payments', 'UPDATE')
  and not has_any_column_privilege('anon', 'public.loads', 'UPDATE'),
  'anon has no UPDATE on payments or loads'
);


-- ── Audit log is append-only ────────────────────────────────────────────────
select is(
  (select count(*)::int from pg_policies
   where tablename = 'audit_log' and cmd in ('UPDATE', 'DELETE', 'INSERT', 'ALL')),
  0,
  'audit_log has no INSERT, UPDATE, DELETE or ALL policy'
);

select set_eq(
  $$select privilege_type::text from information_schema.table_privileges
    where table_schema = 'public' and table_name = 'audit_log'
      and grantee = 'authenticated'$$,
  array['SELECT'],
  'authenticated holds nothing but SELECT on audit_log'
);

select is(
  (select count(*)::int from pg_indexes
   where tablename = 'audit_log'
     and indexdef like '%quarry_id%created_at%'),
  1,
  'audit_log is indexed on (quarry_id, created_at desc)'
);

select is(
  (select count(*)::int from pg_indexes
   where tablename = 'audit_log'
     and indexdef like '%table_name%record_id%'),
  1,
  'audit_log is indexed on (table_name, record_id)'
);


-- ── quarry_counters is unreachable ──────────────────────────────────────────
select is(
  (select count(*)::int from pg_policies where tablename = 'quarry_counters'),
  0,
  'quarry_counters has no policies'
);

select is(
  (select count(*)::int from information_schema.table_privileges
   where table_schema = 'public' and table_name = 'quarry_counters'
     and grantee in ('anon', 'authenticated')),
  0,
  'quarry_counters is granted to neither anon nor authenticated'
);

-- Receipt counters have the same server-only boundary as challan counters.
select is(
  (select count(*)::int from pg_policies
   where tablename = 'quarry_receipt_counters'),
  0,
  'quarry_receipt_counters has no policies'
);

select is(
  (select count(*)::int from information_schema.table_privileges
   where table_schema = 'public'
     and table_name = 'quarry_receipt_counters'
     and grantee in ('anon', 'authenticated')),
  0,
  'quarry_receipt_counters is granted to neither anon nor authenticated'
);


-- ── Every view reads as the caller ──────────────────────────────────────────
-- Without security_invoker a view runs with its owner's rights and sails past
-- every policy, which would be a silent cross-tenant leak.
select is(
  (select count(*)::int
   from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public'
     and c.relkind = 'v'
     and not coalesce(
       (select option_value = 'true'
        from pg_options_to_table(c.reloptions)
        where option_name = 'security_invoker'),
       false
     )),
  0,
  'every view in public is declared security_invoker'
);


-- ── Soft delete / restore RPCs ──────────────────────────────────────────────
select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname like 'soft\_delete\_%'),
  10,
  'there is a soft_delete_* function for all lifecycle-managed entities'
);

select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname like 'restore\_%'),
  10,
  'there is a restore_* function for all lifecycle-managed entities'
);

-- SECURITY DEFINER is the whole reason these exist, and an empty search_path is
-- what stops a definer function being redirected at a decoy table.
select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and (p.proname like 'soft\_delete\_%' or p.proname like 'restore\_%')
     and (not p.prosecdef
          or p.proconfig is null
          -- Postgres stores an empty search_path as the literal search_path=""
          or not ('search_path=""' = any(p.proconfig)))),
  0,
  'every soft_delete_*/restore_* is SECURITY DEFINER with an empty search_path'
);

select is(
  (select count(*)::int from information_schema.routine_privileges
   where routine_schema = 'public'
     and grantee = 'authenticated'
     and routine_name like 'soft\_delete\_%'),
  10,
  'authenticated can call all soft_delete_* functions (require_superuser gates them at runtime)'
);


-- ── Challan numbering ───────────────────────────────────────────────────────
-- A full unique constraint, not a partial index: it has to span soft-deleted
-- rows so a deleted load keeps its number and the number is never reissued.
select is(
  (select count(*)::int from pg_constraint
   where conname = 'loads_challan_uq' and contype = 'u'),
  1,
  'loads has a full unique constraint on (quarry_id, challan_number), covering deleted rows'
);

select is(
  (select count(*)::int from pg_trigger
   where tgname = 'loads_assign_challan_number' and not tgisinternal),
  1,
  'loads has the BEFORE INSERT trigger that overwrites challan_number'
);


-- ── Payment receipt numbering ───────────────────────────────────────────────
select is(
  (select count(*)::int
   from information_schema.columns
   where table_schema = 'public' and table_name = 'payments'
     and column_name = 'receipt_number' and is_nullable = 'NO'),
  1,
  'payments.receipt_number is required'
);

select is(
  (select count(*)::int from pg_constraint
   where conname = 'payments_receipt_uq' and contype = 'u'),
  1,
  'payments has a full unique receipt constraint covering deleted rows'
);

select is(
  (select count(*)::int from pg_trigger
   where tgrelid = 'public.payments'::regclass
     and tgname = 'payments_assign_receipt_number'
     and tgenabled = 'O' and not tgisinternal),
  1,
  'payments has the enabled BEFORE INSERT receipt-number trigger'
);

select is(
  (select count(*)::int from pg_constraint
   where conname = 'quarry_receipt_counters_last_number_ck'
     and contype = 'c'),
  1,
  'receipt counters cannot become negative'
);

select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'next_receipt_number'
     and p.prosecdef and 'search_path=""' = any(p.proconfig)),
  1,
  'next_receipt_number is SECURITY DEFINER with an empty search_path'
);

select is(
  (select count(*)::int from pg_trigger
   where tgrelid = 'public.payments'::regclass
     and tgname = 'payments_audit' and tgenabled = 'O'),
  1,
  'payments_audit is enabled after receipt-number backfill/repair'
);


-- ── Customer credit limit and notes (0043) ──────────────────────────────────
select is(
  (select count(*)::int from information_schema.column_privileges
   where table_schema = 'public' and table_name = 'customers'
     and grantee = 'authenticated' and privilege_type = 'UPDATE'
     and column_name in ('credit_limit', 'notes')),
  2,
  'authenticated can update customers.credit_limit and customers.notes'
);

select is(
  (select count(*)::int from pg_constraint
   where conname in ('customers_credit_limit_ck', 'customers_notes_len_ck')
     and contype = 'c'),
  2,
  'customers refuse a negative credit limit and over-long notes'
);


-- ── Product category (0044) ─────────────────────────────────────────────────
select is(
  (select count(*)::int from information_schema.column_privileges
   where table_schema = 'public' and table_name = 'products'
     and grantee = 'authenticated' and privilege_type = 'UPDATE'
     and column_name = 'category'),
  1,
  'authenticated can update products.category'
);

select is(
  (select is_nullable from information_schema.columns
   where table_schema = 'public' and table_name = 'products'
     and column_name = 'category'),
  'YES',
  'products.category is nullable, so existing products need no value'
);

select is(
  (select pg_get_constraintdef(oid) from pg_constraint
   where conname = 'products_category_ck' and contype = 'c'),
  'CHECK (((category IS NULL) OR (category = ANY (ARRAY[''lateriteStone''::text, ''crushedAggregate''::text, ''sandDust''::text, ''ballast''::text, ''boulders''::text, ''other''::text]))))',
  'products accept only the six ProductCategory names, or null'
);


-- ── Truck status (0046) ─────────────────────────────────────────────────────
select is(
  (select is_nullable || ' ' || column_default from information_schema.columns
   where table_schema = 'public' and table_name = 'trucks'
     and column_name = 'status'),
  'NO ''active''::text',
  'trucks.status is NOT NULL with default active, so existing trucks are Active'
);

select is(
  (select pg_get_constraintdef(oid) from pg_constraint
   where conname = 'trucks_status_ck' and contype = 'c'),
  'CHECK ((status = ANY (ARRAY[''active''::text, ''service''::text])))',
  'trucks accept only the two TruckStatus names'
);

select is(
  (select count(*)::int from information_schema.column_privileges
   where table_schema = 'public' and table_name = 'trucks'
     and grantee = 'authenticated' and privilege_type = 'UPDATE'
     and column_name = 'status'),
  1,
  'authenticated can update trucks.status'
);


-- ── Expense truck link (0047) ───────────────────────────────────────────────
select is(
  (select is_nullable from information_schema.columns
   where table_schema = 'public' and table_name = 'expenses'
     and column_name = 'truck_id'),
  'YES',
  'expenses.truck_id is nullable, so existing expenses need no truck'
);

select is(
  (select pg_get_constraintdef(oid) from pg_constraint
   where conname = 'expenses_truck_fk' and contype = 'f'),
  'FOREIGN KEY (quarry_id, truck_id) REFERENCES trucks(quarry_id, id) ON DELETE RESTRICT',
  'an expense can only name a truck of its own quarry'
);

select is(
  (select count(*)::int from information_schema.column_privileges
   where table_schema = 'public' and table_name = 'expenses'
     and grantee = 'authenticated' and privilege_type = 'UPDATE'
     and column_name = 'truck_id'),
  1,
  'authenticated can update expenses.truck_id'
);


-- ── truck_stats_range() (0048) ──────────────────────────────────────────────
select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'truck_stats_range'
     and not p.prosecdef and p.provolatile = 's'
     and 'search_path=""' = any(p.proconfig)),
  1,
  'truck_stats_range() is STABLE, SECURITY INVOKER, with an empty search_path'
);

select is(
  (select pg_get_function_result(p.oid) from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'truck_stats_range'),
  'TABLE(truck_id uuid, trip_count bigint, earnings numeric, quantity numeric, quantity_unit text, expense_total numeric)',
  'truck_stats_range() returns exactly the six columns the app reads'
);

select is(
  (select count(*)::int from information_schema.routine_privileges
   where routine_schema = 'public' and routine_name = 'truck_stats_range'
     and grantee = 'anon'),
  0,
  'anon cannot call truck_stats_range()'
);

select throws_ok(
  $$select * from public.truck_stats_range('2026-03-01', '2026-04-01')$$,
  '22023',
  'A report can cover at most 31 days',
  'truck_stats_range() refuses more than 31 days'
);


-- ── Load-linked payments only (0049) ────────────────────────────────────────
select is(
  (select count(*)::int from pg_constraint
   where conname in ('customers_opening_balance_zero_ck',
                     'payments_load_required_ck') and contype = 'c'),
  2,
  '0049 installs the zero-opening and load-required checks'
);

select is(
  (select count(*)::int from pg_trigger
   where tgrelid = 'public.payments'::regclass
     and tgname in ('payments_validate_load',
                    'payments_sync_insert_or_restore')
     and tgenabled = 'O'),
  2,
  'payment insert/restore validation and synchronization triggers are enabled'
);

select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private'
     and p.proname in ('validate_load_payment',
                       'sync_payment_insert_or_restore')
     and p.prosecdef and 'search_path=""' = any(p.proconfig)),
  2,
  'the two 0049 trigger functions are SECURITY DEFINER with empty search paths'
);

select is(
  (select count(*)::int from information_schema.routine_privileges
   where routine_schema = 'private'
     and routine_name in ('validate_load_payment',
                           'sync_payment_insert_or_restore')
     and grantee in ('anon', 'authenticated')),
  0,
  'clients cannot call the private payment trigger functions'
);

select is(
  (select count(*)::int from information_schema.parameters
   where specific_schema = 'public'
     and specific_name like 'record_payment_%'
     and parameter_mode = 'IN'),
  8,
  'record_payment keeps its eight-argument compatibility signature'
);

select is(
  (select data_type from information_schema.columns
   where table_schema = 'public' and table_name = 'v_customer_balances'
     and column_name = 'opening_balance'),
  'numeric',
  'v_customer_balances keeps the opening_balance compatibility column'
);

select is(
  (select count(*)::int from public.payments where load_id is null),
  0,
  'the stored payment invariant has no unlinked rows'
);


-- ── Audit trigger on every domain and payroll event table ───────────────────
select is(
  (select count(*)::int from pg_trigger t
   join pg_class c on c.oid = t.tgrelid
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public'
     and not t.tgisinternal
     and t.tgname like '%\_audit'),
  11,
  'all eight original domain and three payroll event tables carry the audit trigger'
);


-- ── Soft-deleted rows are unreachable through the tables ────────────────────
-- Permissive policies OR together, so a second superuser-only SELECT policy
-- admitting deleted rows would make them visible to a plain `select *`. 0015
-- removed exactly that mistake; this is the regression guard. Each domain table
-- must have precisely one SELECT policy.
select is(
  (select count(*)::int
   from (
     select tablename
     from pg_policies
     where schemaname = 'public'
       and cmd = 'SELECT'
       and tablename in ('products', 'customers', 'trucks', 'labour',
                         'loads', 'payments', 'expenses', 'salary_payments')
     group by tablename
     having count(*) <> 1
   ) bad),
  0,
  'each domain table has exactly one SELECT policy, so nothing can OR deleted rows back in'
);

select is(
  (select count(*)::int from pg_policies
   where schemaname = 'public' and policyname like '%recently\_deleted%'),
  3,
  'only the three payroll event tables expose retained rows to superusers; parent restore owns their lifecycle'
);

-- Reading deleted rows is a deliberate, separately gated call.
select is(
  (select count(*)::int from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname = 'recently_deleted'
     and p.prosecdef
     and 'search_path=""' = any(p.proconfig)),
  1,
  'recently_deleted() exists, is SECURITY DEFINER and pins an empty search_path'
);


-- ── Measurement units are exactly the five Dart names ───────────────────────
select set_eq(
  $$select unnest(enum_range(null::public.measurement_unit))::text$$,
  array['pieces', 'truckLoad', 'cubicFeet', 'cubicMetre', 'tonnes'],
  'measurement_unit holds exactly the five MeasurementUnit names from enums.dart'
);

select ok(
  'padhaar' = any(enum_range(null::public.expense_category)::text[]),
  'expense_category enum contains padhaar (added in 0017)'
);


-- ── quarry_dashboard() exists, is SECURITY INVOKER, and is callable ─────────
select is(
  (select count(*)::int
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname = 'quarry_dashboard'
     and not p.prosecdef   -- SECURITY INVOKER (not DEFINER)
  ),
  1,
  'quarry_dashboard() exists and is SECURITY INVOKER'
);

select is(
  (select count(*)::int
   from information_schema.routine_privileges
   where routine_schema = 'public'
     and routine_name = 'quarry_dashboard'
     and grantee = 'authenticated'
     and privilege_type = 'EXECUTE'),
  1,
  'authenticated can call quarry_dashboard()'
);

select is(
  (select count(*)::int
   from information_schema.routine_privileges
   where routine_schema = 'public'
     and routine_name = 'quarry_dashboard'
     and grantee = 'anon'),
  0,
  'anon cannot call quarry_dashboard()'
);


-- ── payments_summary() and the payments paging indexes (0022) ───────────────
select is(
  (select count(*)::int
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname = 'payments_summary'
     and not p.prosecdef   -- SECURITY INVOKER (not DEFINER)
  ),
  1,
  'payments_summary() exists and is SECURITY INVOKER'
);

select is(
  (select count(*)::int
   from information_schema.routine_privileges
   where routine_schema = 'public'
     and routine_name = 'payments_summary'
     and grantee = 'authenticated'
     and privilege_type = 'EXECUTE'),
  1,
  'authenticated can call payments_summary()'
);

select is(
  (select count(*)::int
   from information_schema.routine_privileges
   where routine_schema = 'public'
     and routine_name = 'payments_summary'
     and grantee = 'anon'),
  0,
  'anon cannot call payments_summary()'
);

-- The paging order is (paid_at desc, id desc); both indexes are pinned by
-- name and definition so the general and per-load reads keep stable paging.
select is(
  (select indexdef from pg_indexes
   where schemaname = 'public'
     and tablename = 'payments'
     and indexname = 'idx_payments_paid_at_id'),
  'CREATE INDEX idx_payments_paid_at_id ON public.payments USING btree (quarry_id, paid_at DESC, id DESC) WHERE (deleted_at IS NULL)',
  'idx_payments_paid_at_id has the expected stable page-order definition'
);

select is(
  (select indexdef from pg_indexes
   where schemaname = 'public'
     and tablename = 'payments'
     and indexname = 'idx_payments_load_paid_at_id'),
  'CREATE INDEX idx_payments_load_paid_at_id ON public.payments USING btree (quarry_id, load_id, paid_at DESC, id DESC) WHERE ((deleted_at IS NULL) AND (load_id IS NOT NULL))',
  'idx_payments_load_paid_at_id has the expected per-load page-order definition'
);

-- The trigram index has to resolve its operator class out of the extensions
-- schema. pg_indexes renders the opclass name unqualified, so asking the
-- catalog which schema the opclass actually lives in is the only honest check:
-- a gin_trgm_ops coming from public would mean pg_trgm had been installed
-- there again.
select is(
  (select count(*)::int
   from pg_index i
   join pg_class idx on idx.oid = i.indexrelid
   join pg_class tbl on tbl.oid = i.indrelid
   join pg_namespace tn on tn.oid = tbl.relnamespace
   where tn.nspname = 'public'
     and tbl.relname = 'payments'
     and idx.relname = 'idx_payments_search_notes'
     and exists (
       select 1
       from unnest(i.indclass::oid[]) as used(opclass_oid)
       join pg_opclass o on o.oid = used.opclass_oid
       join pg_namespace opn on opn.oid = o.opcnamespace
       where o.opcname = 'gin_trgm_ops'
         and opn.nspname = 'extensions'
     )),
  1,
  'payments.notes trigram index resolves gin_trgm_ops from the extensions schema'
);


-- ── expenses_summary() and the expenses paging indexes (0023) ───────────────
select is(
  (select count(*)::int
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname = 'expenses_summary'
     and not p.prosecdef   -- SECURITY INVOKER (not DEFINER)
  ),
  1,
  'expenses_summary() exists and is SECURITY INVOKER'
);

select is(
  (select count(*)::int
   from information_schema.routine_privileges
   where routine_schema = 'public'
     and routine_name = 'expenses_summary'
     and grantee = 'authenticated'
     and privilege_type = 'EXECUTE'),
  1,
  'authenticated can call expenses_summary()'
);

select is(
  (select count(*)::int
   from information_schema.routine_privileges
   where routine_schema = 'public'
     and routine_name = 'expenses_summary'
     and grantee = 'anon'),
  0,
  'anon cannot call expenses_summary()'
);

-- The paging order is (spent_at desc, id desc); without the id tiebreaker in
-- the index two rows sharing a spent_at could swap between pages. Pinned by
-- name and definition, like the payments indexes, because 0047 adds a second
-- (per-truck) index that also ends in spent_at desc, id desc.
select is(
  (select indexdef from pg_indexes
   where schemaname = 'public'
     and tablename = 'expenses'
     and indexname = 'idx_expenses_spent_at_id'),
  'CREATE INDEX idx_expenses_spent_at_id ON public.expenses USING btree (quarry_id, spent_at DESC, id DESC) WHERE (deleted_at IS NULL)',
  'expenses is indexed on (quarry_id, spent_at desc, id desc) for stable paging'
);

select is(
  (select indexdef from pg_indexes
   where schemaname = 'public'
     and tablename = 'expenses'
     and indexname = 'expenses_truck_spent_idx'),
  'CREATE INDEX expenses_truck_spent_idx ON public.expenses USING btree (quarry_id, truck_id, spent_at DESC, id DESC) WHERE ((deleted_at IS NULL) AND (truck_id IS NOT NULL))',
  'a truck''s live linked expenses page in the same stable order (0047)'
);

-- Same catalog-level check as for payments: pg_indexes renders the opclass
-- unqualified, so ask which schema the opclasses actually live in. Both
-- columns (title, notes) must resolve gin_trgm_ops from extensions.
select is(
  (select count(*)::int
   from pg_index i
   join pg_class idx on idx.oid = i.indexrelid
   join pg_class tbl on tbl.oid = i.indrelid
   join pg_namespace tn on tn.oid = tbl.relnamespace
   where tn.nspname = 'public'
     and tbl.relname = 'expenses'
     and idx.relname = 'idx_expenses_search_text'
     and (
       select count(*)
       from unnest(i.indclass::oid[]) as used(opclass_oid)
       join pg_opclass o on o.oid = used.opclass_oid
       join pg_namespace opn on opn.oid = o.opcnamespace
       where o.opcname = 'gin_trgm_ops'
         and opn.nspname = 'extensions'
     ) = 2),
  1,
  'expenses title and notes trigram index resolves gin_trgm_ops from the extensions schema'
);


-- ── customer_ledger() (0024) ────────────────────────────────────────────────
select is(
  (select count(*)::int
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname = 'customer_ledger'
     and not p.prosecdef   -- SECURITY INVOKER (not DEFINER)
  ),
  1,
  'customer_ledger() exists and is SECURITY INVOKER'
);

select is(
  (select count(*)::int
   from information_schema.routine_privileges
   where routine_schema = 'public'
     and routine_name = 'customer_ledger'
     and grantee = 'authenticated'
     and privilege_type = 'EXECUTE'),
  1,
  'authenticated can call customer_ledger()'
);

select is(
  (select count(*)::int
   from information_schema.routine_privileges
   where routine_schema = 'public'
     and routine_name = 'customer_ledger'
     and grantee = 'anon'),
  0,
  'anon cannot call customer_ledger()'
);


-- ── v_truck_stats (0025) ────────────────────────────────────────────────────
-- security_invoker on every view is already asserted for all views above; these
-- pin down this one view's shape and grants.
select is(
  (select count(*)::int
   from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public'
     and c.relname = 'v_truck_stats'
     and c.relkind = 'v'),
  1,
  'v_truck_stats exists as a view'
);

select set_eq(
  $$select column_name::text from information_schema.columns
    where table_schema = 'public' and table_name = 'v_truck_stats'$$,
  array['quarry_id', 'truck_id', 'load_count', 'total_sales'],
  'v_truck_stats exposes exactly quarry_id, truck_id, load_count and total_sales'
);

select set_eq(
  $$select privilege_type::text from information_schema.table_privileges
    where table_schema = 'public' and table_name = 'v_truck_stats'
      and grantee = 'authenticated'$$,
  array['SELECT'],
  'authenticated holds nothing but SELECT on v_truck_stats'
);

select is(
  (select count(*)::int from information_schema.table_privileges
   where table_schema = 'public' and table_name = 'v_truck_stats'
     and grantee = 'anon'),
  0,
  'anon has no privilege on v_truck_stats'
);


-- ── quarry_dashboard() result shape (0026) ──────────────────────────────────
-- Installed app builds read this result by column name. The first five columns
-- must therefore never change name, type or order; new columns may only be
-- appended. This pins the whole result type, so changing any of it fails here.
select is(
  (select pg_get_function_result(p.oid)
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'quarry_dashboard'),
  'TABLE(total_outstanding numeric, total_expenses numeric, total_labour_pay numeric, total_loads bigint, total_sales numeric, overdue_customers bigint)',
  'quarry_dashboard() keeps its five original columns in order and appends overdue_customers'
);


-- ── daily_report_range() and product_report_range() (0033) ──────────────────
-- Behaviour (the 31-day limit, the totals, the IST window) is proved in
-- 04_daily_report_range.sql. These pin the shape and the grants.
select is(
  (select count(*)::int
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname = 'daily_report_range'
     and not p.prosecdef   -- SECURITY INVOKER (not DEFINER)
  ),
  1,
  'daily_report_range() exists and is SECURITY INVOKER'
);

select is(
  (select count(*)::int
   from information_schema.routine_privileges
   where routine_schema = 'public'
     and routine_name = 'daily_report_range'
     and grantee = 'authenticated'
     and privilege_type = 'EXECUTE'),
  1,
  'authenticated can call daily_report_range()'
);

select is(
  (select count(*)::int
   from information_schema.routine_privileges
   where routine_schema = 'public'
     and routine_name = 'daily_report_range'
     and grantee = 'anon'),
  0,
  'anon cannot call daily_report_range()'
);

select is(
  (select count(*)::int
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname = 'product_report_range'
     and not p.prosecdef   -- SECURITY INVOKER (not DEFINER)
  ),
  1,
  'product_report_range() exists and is SECURITY INVOKER'
);

select is(
  (select count(*)::int
   from information_schema.routine_privileges
   where routine_schema = 'public'
     and routine_name = 'product_report_range'
     and grantee = 'authenticated'
     and privilege_type = 'EXECUTE'),
  1,
  'authenticated can call product_report_range()'
);

select is(
  (select count(*)::int
   from information_schema.routine_privileges
   where routine_schema = 'public'
     and routine_name = 'product_report_range'
     and grantee = 'anon'),
  0,
  'anon cannot call product_report_range()'
);

-- The app reads these results by column name, and the day rows are meant to be
-- read like v_daily_summary's. Pinning the whole result type means a change to
-- any column fails here rather than in a build that was already shipped.
select is(
  (select pg_get_function_result(p.oid)
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'daily_report_range'),
  'TABLE(is_total boolean, day date, total_loads bigint, total_sales numeric, total_expenses numeric, cash_collected numeric, upi_collected numeric, bank_collected numeric, cheque_collected numeric, total_collected numeric, credit_outstanding numeric, net_profit numeric)',
  'daily_report_range() returns exactly is_total, day and the ten v_daily_summary figures, in order'
);

select is(
  (select pg_get_function_result(p.oid)
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'product_report_range'),
  'TABLE(product_id uuid, loads bigint, quantity numeric, amount numeric, quantity_unit text)',
  'product_report_range() returns product totals plus the truthful frozen unit'
);


select * from finish();
rollback;
