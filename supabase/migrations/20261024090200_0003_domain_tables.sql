-- ============================================================================
-- 0003 — Domain tables
-- ----------------------------------------------------------------------------
-- Mirrors the Dart models one-to-one:
--   products        <- lib/features/products/model/product.dart
--   customers       <- lib/features/customers/model/customer.dart
--   trucks          <- lib/features/trucks/model/truck.dart
--   labour          <- lib/features/labour/model/labour.dart  (Labour)
--   salary_payments <- lib/features/labour/model/labour.dart  (SalaryPayment,
--                      which is an embedded list in Dart and a child table here)
--   loads           <- lib/features/loading/model/load_entry.dart
--   payments        <- lib/features/payments/model/payment.dart
--   expenses        <- lib/features/expenses/model/expense.dart
--
-- Three columns are added to every table and are the only schema additions the
-- Dart models do not already have:
--   quarry_id   not null  — tenant key
--   deleted_at  nullable  — soft delete marker
--   deleted_by  nullable  — who soft-deleted it
--
-- Conventions
--   * Columns are snake_case (Postgres idiom). The Dart models use camelCase.
--     SupabaseDataSource (phase 2) maps between the two; the mapping table is
--     in docs/backend.md.
--   * Dart represents "no link" as the empty string (Payment.loadId = '',
--     Expense.labourId = ''). Here it is NULL, so the foreign keys can be real.
--     The phase-2 mapper translates '' <-> null.
--   * ids are uuid. The app already generates uuid v4 client-side, and may keep
--     doing so; the default is only a fallback.
--   * Every cross-table reference is a COMPOSITE foreign key on
--     (quarry_id, id). That makes a cross-tenant reference impossible at the
--     storage layer, not just at the policy layer — a superuser who guesses a
--     customer id from another quarry still cannot attach a load to it.
--   * No updated_at: the audit log is the change history.
--   * No ON DELETE CASCADE anywhere, because there are no hard deletes.
-- ============================================================================


-- ── products ────────────────────────────────────────────────────────────────
-- Unit and default rate are configurable per product, per the domain rule that
-- measurement must not be hard-coded into transaction logic.
create table public.products (
  id           uuid primary key default gen_random_uuid(),
  quarry_id    uuid not null references public.quarries (id) on delete restrict,

  name         text not null check (length(btrim(name)) between 1 and 120),
  unit         public.measurement_unit not null default 'truckLoad',
  default_rate numeric(12, 2) not null default 0 check (default_rate >= 0),
  active       boolean not null default true,

  created_at   timestamptz not null default now(),
  deleted_at   timestamptz,
  deleted_by   uuid references auth.users (id) on delete set null,

  constraint products_tenant_uq unique (quarry_id, id),
  constraint products_soft_delete_ck check ((deleted_at is null) = (deleted_by is null))
);

create index products_quarry_live_idx
  on public.products (quarry_id) where deleted_at is null;
create index products_quarry_deleted_idx
  on public.products (quarry_id, deleted_at desc) where deleted_at is not null;
create unique index products_name_live_uq
  on public.products (quarry_id, lower(btrim(name))) where deleted_at is null;


-- ── customers ───────────────────────────────────────────────────────────────
-- opening_balance is what the customer already owed when first added. The
-- running balance stays derived (opening + billed - collected) and is never
-- stored, so history cannot drift. May be negative when the customer is in
-- advance.
create table public.customers (
  id              uuid primary key default gen_random_uuid(),
  quarry_id       uuid not null references public.quarries (id) on delete restrict,

  name            text not null check (length(btrim(name)) between 1 and 120),
  phone           text not null default '',
  address         text not null default '',
  company         text not null default '',
  gst_number      text not null default '',
  opening_balance numeric(14, 2) not null default 0,

  created_at      timestamptz not null default now(),
  deleted_at      timestamptz,
  deleted_by      uuid references auth.users (id) on delete set null,

  constraint customers_tenant_uq unique (quarry_id, id),
  constraint customers_soft_delete_ck check ((deleted_at is null) = (deleted_by is null))
);

create index customers_quarry_live_idx
  on public.customers (quarry_id, lower(name)) where deleted_at is null;
create index customers_quarry_deleted_idx
  on public.customers (quarry_id, deleted_at desc) where deleted_at is not null;


-- ── trucks ──────────────────────────────────────────────────────────────────
-- A truck is not a sale: one truck makes many trips. Driver details live here
-- for convenience and are copied onto each load, where they can be overridden.
create table public.trucks (
  id           uuid primary key default gen_random_uuid(),
  quarry_id    uuid not null references public.quarries (id) on delete restrict,

  number       text not null check (length(btrim(number)) between 1 and 32),
  owner_name   text not null default '',
  driver_name  text not null default '',
  driver_phone text not null default '',
  truck_type   text not null default '',
  capacity     numeric(12, 2) not null default 0 check (capacity >= 0),

  created_at   timestamptz not null default now(),
  deleted_at   timestamptz,
  deleted_by   uuid references auth.users (id) on delete set null,

  constraint trucks_tenant_uq unique (quarry_id, id),
  constraint trucks_soft_delete_ck check ((deleted_at is null) = (deleted_by is null))
);

create index trucks_quarry_live_idx
  on public.trucks (quarry_id) where deleted_at is null;
create index trucks_quarry_deleted_idx
  on public.trucks (quarry_id, deleted_at desc) where deleted_at is not null;
create unique index trucks_number_live_uq
  on public.trucks (quarry_id, upper(btrim(number))) where deleted_at is null;


-- ── labour ──────────────────────────────────────────────────────────────────
-- overtime = ot_hours * ot_rate and total_pay = salary + overtime stay computed
-- in Dart (Labour.overtime / Labour.totalPay); they are not stored.
create table public.labour (
  id         uuid primary key default gen_random_uuid(),
  quarry_id  uuid not null references public.quarries (id) on delete restrict,

  name       text not null check (length(btrim(name)) between 1 and 120),
  phone      text not null default '',
  salary     numeric(14, 2) not null default 0 check (salary >= 0),
  ot_hours   numeric(10, 2) not null default 0 check (ot_hours >= 0),
  ot_rate    numeric(12, 2) not null default 0 check (ot_rate >= 0),

  created_at timestamptz not null default now(),
  deleted_at timestamptz,
  deleted_by uuid references auth.users (id) on delete set null,

  constraint labour_tenant_uq unique (quarry_id, id),
  constraint labour_soft_delete_ck check ((deleted_at is null) = (deleted_by is null))
);

create index labour_quarry_live_idx
  on public.labour (quarry_id, lower(name)) where deleted_at is null;
create index labour_quarry_deleted_idx
  on public.labour (quarry_id, deleted_at desc) where deleted_at is not null;


-- ── loads ───────────────────────────────────────────────────────────────────
-- The central operational record: one truck loading event.
--   * rate and unit are FROZEN at the time of sale. Changing a product's price
--     or unit later must never alter a historical load, so both are copied onto
--     the row rather than joined from products.
--   * challan_number is assigned by the create_load RPC from quarry_counters
--     and is immutable afterwards (0006 withholds UPDATE on this column).
--   * The unique constraint below spans soft-deleted rows on purpose: a deleted
--     load keeps its number and the number is never handed out again.
--   * payment_status / paid_amount are a denormalised snapshot kept in sync with
--     the payments table by the record_payment RPC (phase 1.4).
create table public.loads (
  id             uuid primary key default gen_random_uuid(),
  quarry_id      uuid not null references public.quarries (id) on delete restrict,

  customer_id    uuid not null,
  truck_id       uuid not null,
  product_id     uuid not null,

  driver_name    text not null default '',
  driver_phone   text not null default '',

  quantity       numeric(14, 3) not null check (quantity > 0),
  unit           public.measurement_unit not null,
  rate           numeric(12, 2) not null check (rate >= 0),
  total_amount   numeric(14, 2) not null check (total_amount >= 0),

  payment_status public.payment_status not null default 'credit',
  payment_method public.payment_method not null default 'cash',
  paid_amount    numeric(14, 2) not null default 0 check (paid_amount >= 0),

  notes          text not null default '',
  loaded_at      timestamptz not null default now(),

  challan_number text not null check (length(btrim(challan_number)) > 0),

  created_at     timestamptz not null default now(),
  deleted_at     timestamptz,
  deleted_by     uuid references auth.users (id) on delete set null,

  constraint loads_tenant_uq unique (quarry_id, id),

  -- Never reused, including after a soft delete.
  constraint loads_challan_uq unique (quarry_id, challan_number),

  constraint loads_soft_delete_ck check ((deleted_at is null) = (deleted_by is null)),

  -- Same-tenant references, enforced by the storage layer.
  constraint loads_customer_fk foreign key (quarry_id, customer_id)
    references public.customers (quarry_id, id) on delete restrict,
  constraint loads_truck_fk foreign key (quarry_id, truck_id)
    references public.trucks (quarry_id, id) on delete restrict,
  constraint loads_product_fk foreign key (quarry_id, product_id)
    references public.products (quarry_id, id) on delete restrict
);

create index loads_quarry_loaded_idx
  on public.loads (quarry_id, loaded_at desc) where deleted_at is null;
create index loads_customer_idx
  on public.loads (quarry_id, customer_id, loaded_at desc) where deleted_at is null;
create index loads_truck_idx
  on public.loads (quarry_id, truck_id, loaded_at desc) where deleted_at is null;
create index loads_product_idx
  on public.loads (quarry_id, product_id, loaded_at desc) where deleted_at is null;
create index loads_quarry_deleted_idx
  on public.loads (quarry_id, deleted_at desc) where deleted_at is not null;


-- ── payments ────────────────────────────────────────────────────────────────
-- Money received. load_id null = a general payment against the customer
-- balance; load_id set = money against that specific load, which is what keeps
-- the load's payment_status moving between credit / partial / paid.
create table public.payments (
  id          uuid primary key default gen_random_uuid(),
  quarry_id   uuid not null references public.quarries (id) on delete restrict,

  customer_id uuid not null,
  load_id     uuid,

  amount      numeric(14, 2) not null check (amount > 0),
  method      public.payment_method not null default 'cash',
  reference   text not null default '',
  notes       text not null default '',
  paid_at     timestamptz not null default now(),

  created_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  deleted_by  uuid references auth.users (id) on delete set null,

  constraint payments_tenant_uq unique (quarry_id, id),
  constraint payments_soft_delete_ck check ((deleted_at is null) = (deleted_by is null)),

  constraint payments_customer_fk foreign key (quarry_id, customer_id)
    references public.customers (quarry_id, id) on delete restrict,
  -- MATCH SIMPLE: not enforced when load_id is null, which is the
  -- general-balance-payment case.
  constraint payments_load_fk foreign key (quarry_id, load_id)
    references public.loads (quarry_id, id) on delete restrict
);

create index payments_quarry_paid_idx
  on public.payments (quarry_id, paid_at desc) where deleted_at is null;
create index payments_customer_idx
  on public.payments (quarry_id, customer_id, paid_at desc) where deleted_at is null;
create index payments_load_idx
  on public.payments (quarry_id, load_id) where deleted_at is null and load_id is not null;
create index payments_quarry_deleted_idx
  on public.payments (quarry_id, deleted_at desc) where deleted_at is not null;


-- ── expenses ────────────────────────────────────────────────────────────────
-- For the hourly-rated categories (tipper, jcb) amount is hours * hourly_rate;
-- for the rest amount is entered directly. That derivation stays in Dart
-- (Expense.computeAmount) and only the resolved amount is stored, matching the
-- current behaviour.
--
-- Category/field combinations are deliberately NOT constrained here. The Dart
-- forms let a user switch category while keeping a previously picked labour or
-- hours value, and a check constraint would turn that into a failed save.
--
-- bill_image_path currently holds a device-local file path. It stays text for
-- now; moving bills to Supabase Storage is a separate change.
create table public.expenses (
  id              uuid primary key default gen_random_uuid(),
  quarry_id       uuid not null references public.quarries (id) on delete restrict,

  category        public.expense_category not null default 'others',
  title           text not null default '',
  amount          numeric(14, 2) not null default 0 check (amount >= 0),
  hours           numeric(10, 2) not null default 0 check (hours >= 0),
  hourly_rate     numeric(12, 2) not null default 0 check (hourly_rate >= 0),
  notes           text not null default '',
  bill_image_path text not null default '',
  spent_at        timestamptz not null default now(),

  -- salary category only
  labour_id       uuid,
  ot_hours        numeric(10, 2) not null default 0 check (ot_hours >= 0),

  created_at      timestamptz not null default now(),
  deleted_at      timestamptz,
  deleted_by      uuid references auth.users (id) on delete set null,

  constraint expenses_tenant_uq unique (quarry_id, id),
  constraint expenses_soft_delete_ck check ((deleted_at is null) = (deleted_by is null)),

  constraint expenses_labour_fk foreign key (quarry_id, labour_id)
    references public.labour (quarry_id, id) on delete restrict
);

create index expenses_quarry_spent_idx
  on public.expenses (quarry_id, spent_at desc) where deleted_at is null;
create index expenses_category_idx
  on public.expenses (quarry_id, category, spent_at desc) where deleted_at is null;
create index expenses_labour_idx
  on public.expenses (quarry_id, labour_id) where deleted_at is null and labour_id is not null;
create index expenses_quarry_deleted_idx
  on public.expenses (quarry_id, deleted_at desc) where deleted_at is not null;


-- ── salary_payments ─────────────────────────────────────────────────────────
-- The salary history shown on the labour detail page. In Dart this is a list
-- embedded in Labour.payments; relationally it is a child table.
--
-- A salary expense is mirrored here 1:1 *by id*: the mirrored row's id equals
-- the expense's id, exactly as the current repository does
-- (_syncSalaryPaymentForExpense). So a mirrored row is identified by
-- `salary_payments.id = expenses.id`, and a row whose id matches no expense was
-- recorded directly against the labour. Phase 1.4 keeps the two in step.
create table public.salary_payments (
  id         uuid primary key default gen_random_uuid(),
  quarry_id  uuid not null references public.quarries (id) on delete restrict,

  labour_id  uuid not null,
  amount     numeric(14, 2) not null check (amount >= 0),
  paid_at    timestamptz not null default now(),
  note       text not null default '',

  created_at timestamptz not null default now(),
  deleted_at timestamptz,
  deleted_by uuid references auth.users (id) on delete set null,

  constraint salary_payments_tenant_uq unique (quarry_id, id),
  constraint salary_payments_soft_delete_ck check ((deleted_at is null) = (deleted_by is null)),

  constraint salary_payments_labour_fk foreign key (quarry_id, labour_id)
    references public.labour (quarry_id, id) on delete restrict
);

create index salary_payments_labour_idx
  on public.salary_payments (quarry_id, labour_id, paid_at desc) where deleted_at is null;
create index salary_payments_quarry_deleted_idx
  on public.salary_payments (quarry_id, deleted_at desc) where deleted_at is not null;
