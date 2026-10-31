-- ============================================================================
-- 0013 — Dashboard and report aggregates
-- ----------------------------------------------------------------------------
-- Every view here is declared `with (security_invoker = true)`. That is not
-- optional: a normal Postgres view runs with its *owner's* rights, so without
-- this a view over loads would hand every quarry's numbers to every caller and
-- sail straight past the policies in 0007. With it, the view reads as the
-- caller and each underlying table's RLS still applies. (Needs PG15+; the
-- project is on 17.)
--
-- Every aggregate also writes `deleted_at is null` out explicitly rather than
-- leaning on the SELECT policy, because a superuser additionally has the
-- recently-deleted read policy. Leaving it implicit would mean a superuser's
-- dashboard silently counted deleted loads while a user's did not.
--
-- Days are bucketed in IST (private.app_timezone()), not UTC. A load entered at
-- 00:30 in Kannur is 19:00 the previous day in UTC, so bucketing by UTC would
-- file a chunk of every morning's work under yesterday — and the owner checks
-- today's total against the cash in the drawer.
-- ============================================================================


-- ── Customer balances ───────────────────────────────────────────────────────
-- opening + billed − collected, the same definition the app has always used,
-- with nothing stored. A soft-deleted load stops being billed and a
-- soft-deleted payment stops being collected, both immediately.
create view public.v_customer_balances
with (security_invoker = true) as
select
  c.quarry_id,
  c.id   as customer_id,
  c.name,
  c.phone,
  c.opening_balance,
  coalesce(b.total_billed, 0)    as total_billed,
  coalesce(p.total_collected, 0) as total_collected,
  c.opening_balance
    + coalesce(b.total_billed, 0)
    - coalesce(p.total_collected, 0) as outstanding
from public.customers c
left join (
  select l.quarry_id, l.customer_id, sum(l.total_amount) as total_billed
  from public.loads l
  where l.deleted_at is null
  group by l.quarry_id, l.customer_id
) b on b.quarry_id = c.quarry_id and b.customer_id = c.id
left join (
  select pm.quarry_id, pm.customer_id, sum(pm.amount) as total_collected
  from public.payments pm
  where pm.deleted_at is null
  group by pm.quarry_id, pm.customer_id
) p on p.quarry_id = c.quarry_id and p.customer_id = c.id
where c.deleted_at is null;

comment on view public.v_customer_balances is
  'Derived customer ledger: opening + billed - collected. Ignores soft-deleted customers, loads and payments.';


-- ── Daily summary ───────────────────────────────────────────────────────────
-- One row per day on which anything happened, mirroring DailySummary in
-- quarry_controller.dart. A day with no activity has no row at all; the app
-- should read that as zeros rather than as missing data.
create view public.v_daily_summary
with (security_invoker = true) as
with loads_by_day as (
  select
    l.quarry_id,
    timezone(private.app_timezone(), l.loaded_at)::date as day,
    count(*)                 as total_loads,
    sum(l.total_amount)      as total_sales,
    sum(
      case when l.payment_status <> 'paid'
           then l.total_amount - l.paid_amount
           else 0 end
    )                        as credit_outstanding
  from public.loads l
  where l.deleted_at is null
  group by l.quarry_id, 2
),
payments_by_day as (
  select
    p.quarry_id,
    timezone(private.app_timezone(), p.paid_at)::date as day,
    sum(case when p.method = 'cash'   then p.amount else 0 end) as cash_collected,
    sum(case when p.method = 'upi'    then p.amount else 0 end) as upi_collected,
    sum(case when p.method = 'bank'   then p.amount else 0 end) as bank_collected,
    sum(case when p.method = 'cheque' then p.amount else 0 end) as cheque_collected
  from public.payments p
  where p.deleted_at is null
  group by p.quarry_id, 2
),
expenses_by_day as (
  select
    e.quarry_id,
    timezone(private.app_timezone(), e.spent_at)::date as day,
    sum(e.amount) as total_expenses
  from public.expenses e
  where e.deleted_at is null
  group by e.quarry_id, 2
),
all_days as (
  select quarry_id, day from loads_by_day
  union
  select quarry_id, day from payments_by_day
  union
  select quarry_id, day from expenses_by_day
)
select
  d.quarry_id,
  d.day,
  coalesce(l.total_loads, 0)        as total_loads,
  coalesce(l.total_sales, 0)        as total_sales,
  coalesce(e.total_expenses, 0)     as total_expenses,
  coalesce(p.cash_collected, 0)     as cash_collected,
  coalesce(p.upi_collected, 0)      as upi_collected,
  coalesce(p.bank_collected, 0)     as bank_collected,
  coalesce(p.cheque_collected, 0)   as cheque_collected,
  coalesce(p.cash_collected, 0)
    + coalesce(p.upi_collected, 0)
    + coalesce(p.bank_collected, 0)
    + coalesce(p.cheque_collected, 0) as total_collected,
  coalesce(l.credit_outstanding, 0) as credit_outstanding,
  coalesce(l.total_sales, 0) - coalesce(e.total_expenses, 0) as net_profit
from all_days d
left join loads_by_day    l on l.quarry_id = d.quarry_id and l.day = d.day
left join payments_by_day p on p.quarry_id = d.quarry_id and p.day = d.day
left join expenses_by_day e on e.quarry_id = d.quarry_id and e.day = d.day;

comment on view public.v_daily_summary is
  'Per-day KPIs in IST. Days with no activity are absent; read as zeros.';


-- ── Per-product breakdown per day ───────────────────────────────────────────
-- Backs DailySummary.byProduct.
create view public.v_product_daily_breakdown
with (security_invoker = true) as
select
  l.quarry_id,
  timezone(private.app_timezone(), l.loaded_at)::date as day,
  l.product_id,
  count(*)            as loads,
  sum(l.quantity)     as quantity,
  sum(l.total_amount) as amount
from public.loads l
where l.deleted_at is null
group by l.quarry_id, 2, l.product_id;

comment on view public.v_product_daily_breakdown is
  'Loads, quantity and amount per product per day. Ignores soft-deleted loads.';


-- ── Sales trend ─────────────────────────────────────────────────────────────
-- An RPC rather than a view, because the point is that days with no sales come
-- back as 0 instead of being missing — a view cannot invent rows that are not
-- there. Matches salesTrend(days) in the repository, oldest day first.
create or replace function public.sales_trend(p_days integer default 7)
returns table (day date, total numeric)
language sql
stable
security invoker
set search_path = ''
as $$
  with span as (
    select
      timezone(private.app_timezone(), now())::date as today,
      least(greatest(coalesce(p_days, 7), 1), 365)  as n
  ),
  days as (
    select (s.today - offset_days)::date as day
    from span s,
         generate_series(s.n - 1, 0, -1) as offset_days
  )
  select
    d.day,
    coalesce(sum(l.total_amount), 0)::numeric as total
  from days d
  left join public.loads l
    on l.deleted_at is null
   and timezone(private.app_timezone(), l.loaded_at)::date = d.day
  group by d.day
  order by d.day;
$$;

comment on function public.sales_trend(integer) is
  'Daily sales totals for the last N days (capped at 365), oldest first, zero-filled.';


-- ── Privileges ──────────────────────────────────────────────────────────────
-- Read-only for both quarry roles: a `user` is allowed to see the dashboard and
-- the reports, just not to change anything. An admin gets empty results here
-- for the same reason as everywhere else — RLS on the underlying tables finds
-- no quarry for them.
revoke all on public.v_customer_balances from anon;
revoke all on public.v_daily_summary from anon;
revoke all on public.v_product_daily_breakdown from anon;

grant select on public.v_customer_balances to authenticated;
grant select on public.v_daily_summary to authenticated;
grant select on public.v_product_daily_breakdown to authenticated;

revoke all on function public.sales_trend(integer) from public;
revoke all on function public.sales_trend(integer) from anon;
grant execute on function public.sales_trend(integer) to authenticated;
