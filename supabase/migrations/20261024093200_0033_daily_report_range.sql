-- ============================================================================
-- 0033 — Daily Report over a date range
-- ----------------------------------------------------------------------------
-- The Daily Report used to show one day, read from v_daily_summary and
-- v_product_daily_breakdown. This adds the two server calls a range needs:
--
--   public.daily_report_range(p_from, p_to)    one row per day, then one total row
--   public.product_report_range(p_from, p_to)  one row per product over the range
--
-- plus private.check_report_range(), the single place the rules for a range
-- live. Nothing existing is touched: v_daily_summary, v_product_daily_breakdown
-- and every function stay byte for byte as they were, so installed app builds
-- (and today's dashboard) keep working before and after this migration.
--
-- THE LIMIT IS ENFORCED HERE, not only in the app. A range is refused, with
-- SQLSTATE 22023 (the code this schema already uses for "that input is not
-- allowed"), when:
--
--   * either date is null or infinite     'Choose a start date and an end date'
--   * p_to is before p_from               'The end date is before the start date'
--   * it covers more than 31 days         'A report can cover at most 31 days'
--
-- 31 days is inclusive: 1 Dec to 31 Dec is allowed, 1 Dec to 1 Jan is not. The
-- test is written as p_to - p_from > 30 rather than "+ 1 > 31" so that two
-- far-apart dates cannot overflow the integer date difference on the way to
-- being refused.
--
-- DAYS ARE IST. p_from and p_to are calendar dates in private.app_timezone(),
-- exactly the buckets v_daily_summary uses. The rows are first narrowed to the
-- half-open instant window
--
--     [ p_from 00:00 IST , (p_to + 1) 00:00 IST )
--
-- written against the bare column (loaded_at, paid_at, spent_at) so the
-- existing (quarry_id, <timestamp> desc) partial indexes can serve it, and only
-- then bucketed with timezone(private.app_timezone(), col)::date. Wrapping the
-- column in timezone() inside the WHERE would hide it from those indexes.
-- Passing dates rather than instants also means the phone's own time zone never
-- enters into which day is meant.
--
-- ZERO-FILLED. A view cannot invent a row for a day on which nothing happened;
-- these functions build the list of days first (p_from + n) and join each
-- source to it, so a quiet day comes back as a row of zeros. Loads, payments and
-- expenses are each aggregated on their own and joined per day, never joined to
-- one another, so no source can multiply another.
--
-- THE TOTAL ROW. is_total = true, day is null, and every figure is the exact sum
-- of the day rows above it (numeric, so nothing is rounded on the way). It is
-- always the last row. The columns after is_total and day are named and typed
-- like v_daily_summary's, so the app reads a day and a total the same way.
--
-- credit_outstanding IS NOT A BALANCE. As in v_daily_summary it is, for the
-- loads sold on that day that are not fully paid, total_amount - paid_amount
-- as the loads stand NOW. It moves when a later payment is recorded against
-- one of those loads, and it excludes the customer's opening balance and any
-- payment that is not tied to a load. Summed over the range it reads "still
-- unpaid on the sales made in this period, as of now". It is not a closing
-- balance and must not be presented as one.
--
-- SECURITY INVOKER with an empty search_path, like every other read function
-- here. RLS on loads, payments and expenses scopes the read to the caller's
-- quarry, and the policies' own quarry_id predicate is what lets the index be
-- used. An admin has no quarry, reads no rows, and gets zeros (the same
-- "admin sees nothing operational" invariant as quarry_dashboard and
-- sales_trend). Live rows only: deleted_at is null is written out in each
-- aggregate, as in 0013, so a superuser's report cannot count deleted rows.
-- ============================================================================


-- ── The rules for a range, in one place ─────────────────────────────────────
create or replace function private.check_report_range(p_from date, p_to date)
returns void
language plpgsql
stable
security invoker
set search_path = ''
as $$
begin
  if p_from is null or p_to is null
     or not isfinite(p_from) or not isfinite(p_to) then
    raise exception 'Choose a start date and an end date'
      using errcode = '22023';
  end if;

  if p_to < p_from then
    raise exception 'The end date is before the start date'
      using errcode = '22023';
  end if;

  -- 31 days inclusive: p_to may be at most 30 days after p_from.
  if p_to - p_from > 30 then
    raise exception 'A report can cover at most 31 days'
      using errcode = '22023';
  end if;
end;
$$;

comment on function private.check_report_range(date, date) is
  'Refuses a report range that has a null or infinite end, runs backwards, or covers more than 31 days (inclusive). SQLSTATE 22023.';

-- private is not an exposed schema, so this cannot be routed to by PostgREST.
-- authenticated needs EXECUTE only because the invoker functions below call it
-- as the caller (the same arrangement as private.app_timezone()).
revoke all on function private.check_report_range(date, date) from public;
revoke all on function private.check_report_range(date, date) from anon;
grant execute on function private.check_report_range(date, date) to authenticated;


-- ── Per-day report with a total row ─────────────────────────────────────────
create or replace function public.daily_report_range(p_from date, p_to date)
returns table (
  is_total           boolean,
  day                date,
  total_loads        bigint,
  total_sales        numeric,
  total_expenses     numeric,
  cash_collected     numeric,
  upi_collected      numeric,
  bank_collected     numeric,
  cheque_collected   numeric,
  total_collected    numeric,
  credit_outstanding numeric,
  net_profit         numeric
)
language plpgsql
stable
security invoker
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_lo timestamptz;
  v_hi timestamptz;
begin
  perform private.check_report_range(p_from, p_to);

  -- Half-open window, start of p_from to the start of the day after p_to, in IST.
  v_lo := (p_from)::timestamp at time zone private.app_timezone();
  v_hi := (p_to + 1)::timestamp at time zone private.app_timezone();

  return query
  with
  loads_by_day as (
    select
      timezone(private.app_timezone(), l.loaded_at)::date as d,
      count(*)                                            as n_loads,
      sum(l.total_amount)                                 as sales,
      sum(
        case when l.payment_status <> 'paid'
             then l.total_amount - l.paid_amount
             else 0 end
      )                                                   as credit
    from public.loads l
    where l.deleted_at is null
      and l.loaded_at >= v_lo
      and l.loaded_at <  v_hi
    group by 1
  ),
  payments_by_day as (
    select
      timezone(private.app_timezone(), p.paid_at)::date as d,
      sum(case when p.method = 'cash'   then p.amount else 0 end) as cash,
      sum(case when p.method = 'upi'    then p.amount else 0 end) as upi,
      sum(case when p.method = 'bank'   then p.amount else 0 end) as bank,
      sum(case when p.method = 'cheque' then p.amount else 0 end) as cheque
    from public.payments p
    where p.deleted_at is null
      and p.paid_at >= v_lo
      and p.paid_at <  v_hi
    group by 1
  ),
  expenses_by_day as (
    select
      timezone(private.app_timezone(), e.spent_at)::date as d,
      sum(e.amount) as spent
    from public.expenses e
    where e.deleted_at is null
      and e.spent_at >= v_lo
      and e.spent_at <  v_hi
    group by 1
  ),
  per_day as (
    select
      cal.d                                   as report_day,
      coalesce(l.n_loads, 0)::bigint          as n_loads,
      coalesce(l.sales,   0)::numeric         as sales,
      coalesce(e.spent,   0)::numeric         as spent,
      coalesce(p.cash,    0)::numeric         as cash,
      coalesce(p.upi,     0)::numeric         as upi,
      coalesce(p.bank,    0)::numeric         as bank,
      coalesce(p.cheque,  0)::numeric         as cheque,
      coalesce(l.credit,  0)::numeric         as credit
    from (
      select p_from + g.n as d
      from generate_series(0, p_to - p_from) as g(n)
    ) cal
    left join loads_by_day    l on l.d = cal.d
    left join payments_by_day p on p.d = cal.d
    left join expenses_by_day e on e.d = cal.d
  )
  select
    false                                   as is_total,
    x.report_day                            as day,
    x.n_loads                               as total_loads,
    x.sales                                 as total_sales,
    x.spent                                 as total_expenses,
    x.cash                                  as cash_collected,
    x.upi                                   as upi_collected,
    x.bank                                  as bank_collected,
    x.cheque                                as cheque_collected,
    (x.cash + x.upi + x.bank + x.cheque)    as total_collected,
    x.credit                                as credit_outstanding,
    (x.sales - x.spent)                     as net_profit
  from per_day x
  union all
  select
    true,
    null::date,
    coalesce(sum(x.n_loads), 0)::bigint,
    coalesce(sum(x.sales),   0)::numeric,
    coalesce(sum(x.spent),   0)::numeric,
    coalesce(sum(x.cash),    0)::numeric,
    coalesce(sum(x.upi),     0)::numeric,
    coalesce(sum(x.bank),    0)::numeric,
    coalesce(sum(x.cheque),  0)::numeric,
    coalesce(sum(x.cash + x.upi + x.bank + x.cheque), 0)::numeric,
    coalesce(sum(x.credit),  0)::numeric,
    coalesce(sum(x.sales - x.spent), 0)::numeric
  from per_day x
  order by 1, 2;
end;
$$;

comment on function public.daily_report_range(date, date) is
  'Daily report over [p_from, p_to] (IST days, at most 31 inclusive): one zero-filled row per day, then one is_total row of exact sums. credit_outstanding is unpaid-now on loads sold that day, not a balance. SECURITY INVOKER: RLS narrows to the caller''s quarry; an admin gets zeros. Refuses a bad range with 22023.';

revoke all on function public.daily_report_range(date, date) from public;
revoke all on function public.daily_report_range(date, date) from anon;
grant execute on function public.daily_report_range(date, date) to authenticated;


-- ── Product breakdown over the range ────────────────────────────────────────
-- One row per product, not per product per day: 31 days of per-product rows
-- would approach the API's max_rows (1000) for a quarry with many products, and
-- the screen only needs the range total per product. Ordered by amount, then
-- product_id, so the order is total and repeatable. A product with no live
-- loads in the range has no row.
create or replace function public.product_report_range(p_from date, p_to date)
returns table (
  product_id uuid,
  loads      bigint,
  quantity   numeric,
  amount     numeric
)
language plpgsql
stable
security invoker
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_lo timestamptz;
  v_hi timestamptz;
begin
  perform private.check_report_range(p_from, p_to);

  v_lo := (p_from)::timestamp at time zone private.app_timezone();
  v_hi := (p_to + 1)::timestamp at time zone private.app_timezone();

  return query
  select
    l.product_id,
    count(*)::bigint,
    sum(l.quantity)::numeric,
    sum(l.total_amount)::numeric
  from public.loads l
  where l.deleted_at is null
    and l.loaded_at >= v_lo
    and l.loaded_at <  v_hi
  group by l.product_id
  order by sum(l.total_amount) desc, l.product_id;
end;
$$;

comment on function public.product_report_range(date, date) is
  'Loads, quantity and amount per product over [p_from, p_to] (IST days, at most 31 inclusive), largest amount first. Same range rules as daily_report_range. SECURITY INVOKER: RLS narrows to the caller''s quarry; an admin gets no rows.';

revoke all on function public.product_report_range(date, date) from public;
revoke all on function public.product_report_range(date, date) from anon;
grant execute on function public.product_report_range(date, date) to authenticated;
