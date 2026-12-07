-- ============================================================================
-- 0027 — Freeze the product name on the load
-- ----------------------------------------------------------------------------
-- loads already freezes unit and rate so that repricing a product never
-- rewrites history. The product NAME was the odd one out: the challan, the load
-- screens and the customer ledger all joined products on product_id, so
-- renaming a product renamed every old challan, and soft-deleting one made its
-- name vanish from old loads (RLS hides deleted products, and the ledger fell
-- back to a generic "Load").
--
-- This copies the name onto the row when the load is created and never lets it
-- change:
--   * add loads.product_name and backfill it from products (a load's product is
--     never hard-deleted: loads_product_fk is ON DELETE RESTRICT and products
--     are only ever soft-deleted, so every load, deleted or not, finds its
--     product);
--   * NOT NULL once backfilled, with a non-blank check, like challan_number;
--   * no UPDATE grant. 0006 grants UPDATE column by column and this column is
--     not in any list, so a client cannot edit it. The default SELECT grant is
--     table-level, so it is readable like every other column;
--   * create_load copies the name in the same lookup that validates the
--     product and freezes the unit, and the signature is UNCHANGED, so every
--     installed app build keeps working. Not adding a parameter also matters
--     for 0016, which revokes and grants create_load by bare name and relies on
--     there being exactly one;
--   * a BEFORE INSERT trigger overwrites whatever name an insert carries, the
--     same way loads_assign_challan_number overwrites the challan number.
--     INSERT is granted on the table, so without it a superuser inserting
--     directly could plant any name; with it the name is always the product's
--     name at that moment. The app never inserts directly, so this only closes
--     a side door.
-- ============================================================================

alter table public.loads add column product_name text;

comment on column public.loads.product_name is
  'The product''s name when the load was created. Frozen: never edited, never follows a rename or a soft delete of the product.';


-- ── Backfill ────────────────────────────────────────────────────────────────
-- The audit trigger would write one 'update' entry, carrying the whole row
-- twice, for every load in the quarry. That is a schema backfill of derived
-- data, not something anyone did, and thousands of identical entries would
-- bury the trail that matters. It is switched off for this one statement and
-- back on straight after, inside the same transaction, so nothing else can
-- slip through unaudited.
alter table public.loads disable trigger loads_audit;

update public.loads l
   set product_name = pr.name
  from public.products pr
 where pr.quarry_id = l.quarry_id
   and pr.id = l.product_id;

alter table public.loads enable trigger loads_audit;

-- Fails the whole migration, rolling it back, if any load found no product.
alter table public.loads alter column product_name set not null;

alter table public.loads
  add constraint loads_product_name_ck
  check (length(btrim(product_name)) > 0);


-- ── Backstop for direct inserts ─────────────────────────────────────────────
-- SECURITY INVOKER: it reads products as the caller, so RLS applies. A product
-- the caller cannot see (another quarry's, or soft-deleted) is refused here
-- with the same error create_load gives, instead of a bare NOT NULL violation.
create or replace function private.freeze_load_product_name()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  select pr.name
    into new.product_name
  from public.products pr
  where pr.quarry_id = new.quarry_id
    and pr.id = new.product_id;

  if new.product_name is null then
    raise exception 'Product is not available in this quarry'
      using errcode = 'P0002';
  end if;

  return new;
end;
$$;

revoke all on function private.freeze_load_product_name() from public;

create trigger loads_freeze_product_name
  before insert on public.loads
  for each row execute function private.freeze_load_product_name();


-- ── create_load: same signature, now copies the name ────────────────────────
-- Identical to 0010 apart from the product lookup, which returns the name as
-- well as the unit, and the extra column in the insert. CREATE OR REPLACE keeps
-- the existing owner and the EXECUTE grants from 0010/0016.
create or replace function public.create_load(
  p_customer_id    uuid,
  p_truck_id       uuid,
  p_product_id     uuid,
  p_quantity       numeric,
  p_rate           numeric,
  p_total_amount   numeric,
  p_payment_status public.payment_status default 'credit',
  p_payment_method public.payment_method default 'cash',
  p_paid_amount    numeric default 0,
  p_unit           public.measurement_unit default null,
  p_driver_name    text default '',
  p_driver_phone   text default '',
  p_notes          text default '',
  p_loaded_at      timestamptz default now(),
  p_id             uuid default null
)
returns public.loads
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_unit   public.measurement_unit;
  v_name   text;
  v_load   public.loads;
begin
  if p_quantity is null or p_quantity <= 0 then
    raise exception 'Quantity must be greater than zero'
      using errcode = '22023';
  end if;

  -- Validates the product and freezes its unit and name in one lookup.
  select coalesce(p_unit, pr.unit), pr.name
    into v_unit, v_name
  from public.products pr
  where pr.id = p_product_id
    and pr.quarry_id = v_quarry
    and pr.deleted_at is null;

  if v_unit is null then
    raise exception 'Product is not available in this quarry'
      using errcode = 'P0002';
  end if;

  -- challan_number is absent from this list on purpose. NOT NULL is checked
  -- after BEFORE triggers run, so the column is filled by 0009's trigger and by
  -- nothing else — not even by this function.
  insert into public.loads (
    id, quarry_id,
    customer_id, truck_id, product_id, product_name,
    driver_name, driver_phone,
    quantity, unit, rate, total_amount,
    payment_status, payment_method, paid_amount,
    notes, loaded_at
  )
  values (
    coalesce(p_id, gen_random_uuid()), v_quarry,
    p_customer_id, p_truck_id, p_product_id, v_name,
    coalesce(p_driver_name, ''), coalesce(p_driver_phone, ''),
    p_quantity, v_unit, p_rate, p_total_amount,
    p_payment_status, p_payment_method, coalesce(p_paid_amount, 0),
    coalesce(p_notes, ''), coalesce(p_loaded_at, now())
  )
  returning * into v_load;

  -- Money taken at the weighbridge becomes a real payment row, so the ledger
  -- and the day's collections agree. Same condition the app used.
  if coalesce(p_paid_amount, 0) > 0 and p_payment_method <> 'credit' then
    insert into public.payments (
      id, quarry_id, customer_id, load_id, amount, method, notes, paid_at
    )
    values (
      gen_random_uuid(), v_quarry, p_customer_id, v_load.id,
      p_paid_amount, p_payment_method, 'Collected at loading', v_load.loaded_at
    );
  end if;

  -- Reconcile immediately rather than leaving the snapshot to drift until the
  -- next payment. For every sane combination this agrees with what the form
  -- sent; where it disagrees (status "paid" with nothing actually collected)
  -- the reconciled value is the correct one.
  perform private.sync_load_payment_state(v_quarry, v_load.id);

  -- Re-read so the caller sees the reconciled payment columns. (challan_number
  -- was already in the RETURNING above: a BEFORE trigger's changes to NEW show
  -- up there.)
  select l.* into v_load
  from public.loads l
  where l.id = v_load.id;

  return v_load;
end;
$$;

comment on function public.create_load is
  'Creates a load inside one transaction: allocates the challan number, freezes the product name, rate and unit, records money taken at loading, reconciles payment status.';
