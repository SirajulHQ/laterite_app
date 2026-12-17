-- ============================================================================
-- 0034 — Exact filtered totals for Sales History
--
-- Predicates intentionally match SupabaseDataSource.readLoadsPage:
-- customer, product, truck, payment status, half-open loaded_at range, and
-- challan/driver text search. RLS still scopes every read to the caller's
-- quarry because this is SECURITY INVOKER.
-- ============================================================================

create or replace function public.loads_summary(
  p_customer_id    uuid        default null,
  p_product_id     uuid        default null,
  p_truck_id       uuid        default null,
  p_payment_status text        default null,
  p_from           timestamptz default null,
  p_to             timestamptz default null,
  p_search         text        default null
)
returns table (
  total_amount   numeric,
  total_quantity numeric,
  total_count    bigint
)
language sql
stable
security invoker
set search_path = ''
as $$
  select
    coalesce(sum(l.total_amount), 0)::numeric,
    coalesce(sum(l.quantity), 0)::numeric,
    count(*)::bigint
  from public.loads l
  where l.deleted_at is null
    and (p_customer_id is null or l.customer_id = p_customer_id)
    and (p_product_id is null or l.product_id = p_product_id)
    and (p_truck_id is null or l.truck_id = p_truck_id)
    and (
      p_payment_status is null
      or l.payment_status = p_payment_status::public.payment_status
    )
    and (p_from is null or l.loaded_at >= p_from)
    and (p_to is null or l.loaded_at < p_to)
    and (
      p_search is null
      or l.challan_number ilike '%' || p_search || '%'
      or l.driver_name ilike '%' || p_search || '%'
    )
$$;

comment on function public.loads_summary(
  uuid, uuid, uuid, text, timestamptz, timestamptz, text
) is
  'Exact amount, quantity, and count for the filters used by Sales History. '
  'SECURITY INVOKER; RLS scopes results to the caller quarry.';

revoke all on function public.loads_summary(
  uuid, uuid, uuid, text, timestamptz, timestamptz, text
) from public;
revoke all on function public.loads_summary(
  uuid, uuid, uuid, text, timestamptz, timestamptz, text
) from anon;
grant execute on function public.loads_summary(
  uuid, uuid, uuid, text, timestamptz, timestamptz, text
) to authenticated;
