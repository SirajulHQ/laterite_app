-- ============================================================================
-- 0026 — quarry_dashboard() gains overdue_customers
-- ----------------------------------------------------------------------------
-- The dashboard's "overdue customers" figure used to be counted in the app by
-- walking every customer's balance, which needed every load and payment in
-- memory. It is now one more column on the call the dashboard already makes:
--
--   overdue_customers — number of live customers whose outstanding balance is
--                       more than 0.5, i.e. rows of v_customer_balances with
--                       outstanding > 0.5. The 0.5 is the app's existing
--                       threshold (half a rupee is rounding, not debt).
--
-- Compatible with installed app builds. The five existing columns keep their
-- names, types, order and definitions, byte for byte; the new column is added
-- LAST. An installed build reads the result by column name and never looks at
-- the extra key, so it keeps working before and after this migration.
--
-- Why DROP then CREATE: Postgres cannot change a function's output columns with
-- CREATE OR REPLACE. Both statements run inside this migration's single
-- transaction, so no other session ever sees the function missing. The grants
-- are re-applied below, because dropping a function discards them.
-- ============================================================================

drop function public.quarry_dashboard();

create function public.quarry_dashboard()
returns table (
  total_outstanding  numeric,
  total_expenses     numeric,
  total_labour_pay   numeric,
  total_loads        bigint,
  total_sales        numeric,
  overdue_customers  bigint
)
language sql
stable
security invoker
set search_path = ''
as $$
  select
    coalesce(
      (select sum(v.outstanding) from public.v_customer_balances v), 0
    )::numeric,
    coalesce(
      (select sum(e.amount) from public.expenses e where e.deleted_at is null), 0
    )::numeric,
    coalesce(
      (select sum(l.salary + l.ot_hours * l.ot_rate)
       from public.labour l where l.deleted_at is null), 0
    )::numeric,
    coalesce(
      (select count(*) from public.loads l where l.deleted_at is null), 0
    )::bigint,
    coalesce(
      (select sum(l.total_amount) from public.loads l where l.deleted_at is null), 0
    )::numeric,
    coalesce(
      (select count(*) from public.v_customer_balances v where v.outstanding > 0.5), 0
    )::bigint
$$;

comment on function public.quarry_dashboard() is
  'Aggregate totals for the caller''s quarry: outstanding, expenses, labour pay, loads, sales, and the number of customers owing more than 0.5. SECURITY INVOKER: RLS narrows automatically. Admin gets zeros.';

revoke all on function public.quarry_dashboard() from public;
revoke all on function public.quarry_dashboard() from anon;
grant execute on function public.quarry_dashboard() to authenticated;
