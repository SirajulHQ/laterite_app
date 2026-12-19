-- ============================================================================
-- 0044 — Product category
-- ----------------------------------------------------------------------------
-- The product form now records what kind of material a product is, chosen from
-- a fixed list. The values are the Dart `ProductCategory` enum names:
--
--   lateriteStone, crushedAggregate, sandDust, ballast, boulders, other
--
-- Null means "not set", which is what every existing product gets, so older
-- app builds that never send the column keep working. The category is
-- descriptive only: no RPC, report or load reads it.
--
-- It joins the column-level UPDATE grant from 0006, because authenticated has
-- UPDATE only on named product columns. INSERT is granted at table level
-- (0006), so no insert grant is needed. RLS (0007) and the audit trigger
-- (0008) already cover every column.
-- ============================================================================

alter table public.products
  add column category text;

alter table public.products
  add constraint products_category_ck
    check (
      category is null
      or category in (
        'lateriteStone',
        'crushedAggregate',
        'sandDust',
        'ballast',
        'boulders',
        'other'
      )
    );

comment on column public.products.category is
  'Kind of material (ProductCategory enum name). Null = not set. Descriptive only.';

grant update (category) on table public.products to authenticated;
