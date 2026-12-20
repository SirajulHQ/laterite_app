-- ============================================================================
-- 0047 — Optional truck on an expense
-- ----------------------------------------------------------------------------
-- The truck detail screen totals the expenses spent on one vehicle (diesel,
-- tyres, service). An expense can now name the truck it was spent on.
--
-- Additive and backward compatible:
--   * truck_id is nullable with no default, so every existing expense reads as
--     "no truck" and older app builds that never send it keep working.
--   * The foreign key is composite on (quarry_id, truck_id), the same pattern
--     as expenses_labour_fk, so an expense can only point at a truck of its own
--     quarry. A null truck_id is not checked (MATCH SIMPLE).
--   * ON DELETE RESTRICT matches the other links. Trucks are soft-deleted, so
--     this never blocks the app's delete; it only stops a hard delete from
--     leaving an expense pointing at nothing.
--   * The partial index serves the one new read, "this truck's live expenses,
--     newest first", and costs nothing for expenses without a truck.
--
-- Existing functions (expenses_summary, daily_report_range, …) do not read the
-- column and are unchanged. It joins the column-level UPDATE grant from 0006;
-- INSERT is granted at table level, and RLS (0007) and the audit trigger
-- (0008) already cover every column.
-- ============================================================================

alter table public.expenses
  add column truck_id uuid;

alter table public.expenses
  add constraint expenses_truck_fk
    foreign key (quarry_id, truck_id)
    references public.trucks (quarry_id, id)
    on delete restrict;

create index expenses_truck_spent_idx
  on public.expenses (quarry_id, truck_id, spent_at desc, id desc)
  where deleted_at is null and truck_id is not null;

comment on column public.expenses.truck_id is
  'Optional truck this expense was spent on. Null = not linked to a truck.';

grant update (truck_id) on table public.expenses to authenticated;
