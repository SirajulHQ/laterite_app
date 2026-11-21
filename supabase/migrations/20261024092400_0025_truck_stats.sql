-- ============================================================================
-- 0025 — Per-truck load count and sales total
-- ----------------------------------------------------------------------------
-- Backs the Trucks list ("N loads" on every tile) and the header of the truck
-- screen ("Total loads", "Sales handled"). Until now the app counted these by
-- walking every load it had loaded into memory at startup; this view lets the
-- server do it, so the app no longer needs the full loads list.
--
-- One row per truck that has at least one live load. A truck with no loads has
-- no row, which the app reads as 0 loads and 0 sales.
--
-- security_invoker = true, exactly like the other views (0013): the view reads
-- as the caller, so loads' RLS decides which quarry's rows are counted and an
-- admin (no quarry) sees nothing. Soft-deleted loads are excluded explicitly
-- rather than left to the SELECT policy, so a superuser's number matches a
-- user's.
--
-- Additive only: a new view, nothing existing is altered or dropped.
-- ============================================================================

create view public.v_truck_stats
with (security_invoker = true) as
select
  l.quarry_id,
  l.truck_id,
  count(*)::bigint                          as load_count,
  coalesce(sum(l.total_amount), 0)::numeric as total_sales
from public.loads l
where l.deleted_at is null
group by l.quarry_id, l.truck_id;

comment on view public.v_truck_stats is
  'Live loads per truck: count and total sales. One row per truck with at least one live load. security_invoker, so RLS narrows to the caller''s quarry.';

-- Same grants pattern as the reporting views in 0016: nothing for anon or
-- public, read-only for authenticated. The default privileges set in 0016
-- already stop new objects arriving with grants; the revokes keep this
-- migration correct on its own and say what is intended.
revoke all on public.v_truck_stats from public;
revoke all on public.v_truck_stats from anon;
revoke all on public.v_truck_stats from authenticated;

grant select on public.v_truck_stats to authenticated;
