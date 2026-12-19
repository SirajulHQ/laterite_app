-- ============================================================================
-- 0045 — Truthful quantity units in product reports
-- ----------------------------------------------------------------------------
-- A product's measurement unit can change, while every load keeps the unit it
-- was sold with. Summing a range and labelling it with the product's current
-- unit can therefore misstate historical data. Return the one unit actually
-- present in the range, or the sentinel "mixed" when more than one unit is
-- present. The app can then show a load count instead of an invalid quantity.
-- ============================================================================

drop function public.product_report_range(date, date);

create function public.product_report_range(p_from date, p_to date)
returns table (
  product_id    uuid,
  loads         bigint,
  quantity      numeric,
  amount        numeric,
  quantity_unit text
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
    sum(l.total_amount)::numeric,
    case
      when count(distinct l.unit) = 1 then min(l.unit::text)
      else 'mixed'
    end
  from public.loads l
  where l.deleted_at is null
    and l.loaded_at >= v_lo
    and l.loaded_at <  v_hi
  group by l.product_id
  order by sum(l.total_amount) desc, l.product_id;
end;
$$;

comment on function public.product_report_range(date, date) is
  'Loads, quantity, amount and truthful frozen quantity unit per product over [p_from, p_to] (IST days, at most 31 inclusive). quantity_unit is "mixed" when the range contains multiple units. SECURITY INVOKER: RLS scopes rows to the caller quarry.';

revoke all on function public.product_report_range(date, date) from public;
revoke all on function public.product_report_range(date, date) from anon;
grant execute on function public.product_report_range(date, date) to authenticated;
