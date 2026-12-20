-- ============================================================================
-- 0048 — Per-truck trips, earnings and expenses over a date range
-- ----------------------------------------------------------------------------
-- Backs the Trucks list ("14 trips" on each card) and the truck detail cards
-- ("Month Earnings", "Truck Expenses"). Both screens ask for the same range,
-- the current IST month, through this one function, so the trip count on the
-- list always equals the count on the detail card.
--
-- One row per truck that has a live load or a live linked expense in
-- [p_from, p_to] (IST calendar days, inclusive). A truck with neither has no
-- row, which the app reads as 0 trips, ₹ 0 earned and ₹ 0 spent.
--
--   trip_count     live loads on the truck in the range
--   earnings       sum of those loads' total_amount
--   quantity       sum of those loads' quantity
--   quantity_unit  the one unit frozen on those loads, 'mixed' when they used
--                  more than one, null when there are no loads (same rule as
--                  product_report_range in 0045)
--   expense_total  sum of live expenses linked to the truck (0047)
--
-- Additive: a new function only. v_truck_stats (0025) stays as it is, and the
-- app keeps using it for the all-time load count in the delete confirmation.
--
-- The range rules are private.check_report_range (0033): both ends required,
-- not backwards, at most 31 days. A calendar month always fits. SECURITY
-- INVOKER with an empty search_path, like the other report functions: RLS on
-- loads and expenses narrows the rows to the caller's quarry, and an admin
-- (no quarry) gets no rows.
-- ============================================================================

create function public.truck_stats_range(p_from date, p_to date)
returns table (
  truck_id      uuid,
  trip_count    bigint,
  earnings      numeric,
  quantity      numeric,
  quantity_unit text,
  expense_total numeric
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

  -- Half-open window: the start of p_from to the start of the day after p_to,
  -- both in the quarry's timezone (IST).
  v_lo := (p_from)::timestamp at time zone private.app_timezone();
  v_hi := (p_to + 1)::timestamp at time zone private.app_timezone();

  return query
  with trips as (
    select
      l.truck_id,
      count(*)::bigint                as trip_count,
      sum(l.total_amount)::numeric    as earnings,
      sum(l.quantity)::numeric        as quantity,
      case
        when count(distinct l.unit) = 1 then min(l.unit::text)
        else 'mixed'
      end                             as quantity_unit
    from public.loads l
    where l.deleted_at is null
      and l.loaded_at >= v_lo
      and l.loaded_at <  v_hi
    group by l.truck_id
  ),
  costs as (
    select
      e.truck_id,
      sum(e.amount)::numeric as expense_total
    from public.expenses e
    where e.deleted_at is null
      and e.truck_id is not null
      and e.spent_at >= v_lo
      and e.spent_at <  v_hi
    group by e.truck_id
  )
  select
    coalesce(t.truck_id, c.truck_id),
    coalesce(t.trip_count, 0)::bigint,
    coalesce(t.earnings, 0)::numeric,
    coalesce(t.quantity, 0)::numeric,
    t.quantity_unit,
    coalesce(c.expense_total, 0)::numeric
  from trips t
  full join costs c on c.truck_id = t.truck_id
  order by 1;
end;
$$;

comment on function public.truck_stats_range(date, date) is
  'Per-truck trips, earnings, quantity (with its truthful frozen unit or "mixed") and linked expense total over [p_from, p_to] (IST days, at most 31 inclusive). SECURITY INVOKER: RLS scopes rows to the caller quarry; an admin gets no rows.';

revoke all on function public.truck_stats_range(date, date) from public;
revoke all on function public.truck_stats_range(date, date) from anon;
grant execute on function public.truck_stats_range(date, date) to authenticated;
