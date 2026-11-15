-- ============================================================================
-- 0019 — Dashboard totals RPC
-- ----------------------------------------------------------------------------
-- Returns aggregate totals for the caller's quarry in one round-trip:
--   total_outstanding — sum of v_customer_balances.outstanding
--   total_expenses    — sum of all live expenses
--   total_labour_pay   — sum of (salary + ot_hours * ot_rate) for live labour
--   total_loads        — count of live loads
--   total_sales        — sum of live loads.total_amount
--
-- SECURITY INVOKER so RLS on the underlying tables (and the security_invoker
-- views) automatically narrows to the caller's quarry. An admin has
-- current_quarry_id() = null, so every underlying read returns zero rows and
-- every total is 0 — same "admin sees nothing" invariant as everywhere else.
--
-- Live rows only: every sub-query filters deleted_at is null (the views
-- already do this; the direct table reads do it explicitly).
-- ============================================================================

create or replace function public.quarry_dashboard()
returns table (
  total_outstanding numeric,
  total_expenses    numeric,
  total_labour_pay   numeric,
  total_loads       bigint,
  total_sales        numeric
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
    )::numeric
$$;

comment on function public.quarry_dashboard() is
  'Aggregate totals for the caller''s quarry: outstanding, expenses, labour pay, loads, sales. SECURITY INVOKER — RLS narrows automatically. Admin gets zeros.';

revoke all on function public.quarry_dashboard() from public;
revoke all on function public.quarry_dashboard() from anon;
grant execute on function public.quarry_dashboard() to authenticated;
