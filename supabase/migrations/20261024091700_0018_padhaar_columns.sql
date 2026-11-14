-- ============================================================================
-- 0018 — Add quantity and rate columns for the Padhaar expense category
-- ----------------------------------------------------------------------------
-- Padhaar (goods taken on credit) records are entered as quantity × rate so
-- the owner can see how many units were taken and at what price, not just the
-- total. The resolved total is still stored in expenses.amount, exactly like
-- hourly categories (tipper/JCB).
--
-- Both columns are nullable — existing rows stay valid with NULL — and carry
-- a positive-when-present check constraint. No NOT NULL default is added
-- because the category/field combinations are deliberately left open by design
-- (the migration comment in 0003 explains why a category-conditional
-- constraint would cause failed saves when switching categories mid-form).
--
-- Runs in its own transaction after 0017 committed the 'padhaar' enum value.
-- ============================================================================

alter table public.expenses
  add column quantity numeric(14, 4),
  add column rate     numeric(14, 2);

alter table public.expenses
  add constraint expenses_quantity_positive_ck
    check (quantity is null or quantity > 0);

alter table public.expenses
  add constraint expenses_rate_positive_ck
    check (rate is null or rate > 0);

comment on column public.expenses.quantity is
  'Padhaar category only: number of units of goods taken on credit.';
comment on column public.expenses.rate is
  'Padhaar category only: price per unit. The resolved total is stored in amount.';

-- Column-level UPDATE grant — same pattern as the rest of 0006.
-- quantity and rate are mutable (edit expense); the rest of the frozen
-- columns (id, quarry_id, created_at, deleted_at, deleted_by) remain absent.
grant update (quantity, rate) on table public.expenses to authenticated;
