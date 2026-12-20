-- ============================================================================
-- 0046 — Truck status (Active / Service)
-- ----------------------------------------------------------------------------
-- The Trucks screens show whether a vehicle is working or in for service. The
-- value is one of the Dart `TruckStatus` enum names:
--
--   active   — working normally (the default)
--   service  — under maintenance
--
-- Additive and backward compatible:
--   * The column is NOT NULL with a constant default, so every existing truck
--     reads as 'active' and Postgres adds it without rewriting the table.
--   * Older app builds never send the column: an insert gets the default and
--     an update leaves the stored value alone.
--   * Nothing else reads it. Loads, reports and RPCs are unchanged, and a
--     truck in service can still be chosen on a load.
--
-- It joins the column-level UPDATE grant from 0006, because authenticated has
-- UPDATE only on named truck columns. INSERT is granted at table level (0006),
-- so no insert grant is needed. RLS (0007) and the audit trigger (0008) already
-- cover every column.
-- ============================================================================

alter table public.trucks
  add column status text not null default 'active';

alter table public.trucks
  add constraint trucks_status_ck
    check (status in ('active', 'service'));

comment on column public.trucks.status is
  'TruckStatus enum name: active (default) or service. Descriptive only.';

grant update (status) on table public.trucks to authenticated;
