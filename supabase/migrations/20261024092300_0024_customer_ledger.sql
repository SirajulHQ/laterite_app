-- ============================================================================
-- 0024 — Customer ledger: one customer's loads and payments, merged and paged
-- ----------------------------------------------------------------------------
-- Step 4 of the paged-list work. The customer detail screen used to build its
-- ledger on the phone by merging the in-memory loads and payments lists. This
-- returns the same merged ledger from the server, already ordered, a page at a
-- time, so the screen no longer depends on every load and payment being loaded.
--
-- SHAPE. One row per entry. entry_type is 'load' or 'payment'. Columns that do
-- not apply to a type are null (a payment has no quantity; a load has no
-- method). Two columns carry a type-dependent meaning, on purpose, to keep the
-- row narrow:
--   * challan_number — a load row: the load's own challan. A payment row: the
--     challan of the load it was recorded against (null for a general balance
--     payment).
--   * load_id — payment rows only: the load it was against (null otherwise).
--
-- ORDER. entry_at desc, then type_rank asc, then entry_id desc. That is a total
-- order: entry_at ties are broken by type, and ids are unique within a type, so
-- no two rows can ever compare equal and a page boundary can neither skip nor
-- repeat a row.
--
-- TIE-BREAK BETWEEN TYPES (the one decision in the ordering). A load and a
-- payment can share the exact same instant: create_load stamps the payment it
-- records at the weighbridge with the load's own loaded_at. Newest is on top,
-- so for such a pair to read in the order things really happened (billed, then
-- paid) the PAYMENT has to sit above the LOAD. Alphabetical order would put the
-- load above its own payment, which reads as money arriving before the bill.
-- The rank is therefore explicit rather than derived from the type name:
-- payment = 0, load = 1. It is defined in exactly one place below (the two
-- type_rank literals in the `ledger` CTE) and the running balance uses the very
-- same ordering, so the two cannot drift apart. The Dart side mirrors it as
-- kLedgerTypeRank (lib/core/data/quarry_data_source.dart).
--
-- RUNNING BALANCE. balance_after is the customer's balance immediately after
-- that entry: opening_balance + every entry up to and including it, in time
-- order. It is computed with a window over the WHOLE, UNFILTERED ledger, and
-- only afterwards are the type/date filters and the page applied. So:
--   * it is correct no matter which pages the client has loaded;
--   * filtering changes which rows are listed, never what a row's balance is;
--   * the newest row of an unfiltered ledger has the customer's full balance,
--     which is exactly v_customer_balances.outstanding (same definition:
--     opening + billed - collected, live rows only, all numeric so the two
--     agree to the paisa). The security suite asserts that equality.
-- The cost is one scan and sort of this customer's own history per page, served
-- by loads_customer_idx / payments_customer_idx. That is cheap for hundreds or
-- a few thousand entries; a customer with tens of thousands would call for a
-- stored running total instead.
--
-- FILTERS. p_type ('load' | 'payment' | null = both) and a half-open window
-- [p_from, p_to), the same instants the client computes for every other paged
-- list (SupabaseRowMapper.dayStartUtcIso / dayEndExclusiveUtcIso).
--
-- PAGING. p_limit / p_offset are applied inside the function, after the window.
-- The caller asks for page size + 1 so it can detect the end of the list
-- without a count query. p_limit is clamped to 1..200 so a caller cannot ask
-- for the whole ledger in one request.
--
-- SECURITY INVOKER with an empty search_path, like every other read function
-- here. RLS on customers, loads, payments and products does the tenant scoping:
--   * the function inner-joins the customer, so an unknown id, a soft-deleted
--     customer, another quarry's customer and an admin (who has no quarry and
--     therefore reads no customers) all return zero rows;
--   * both branches filter deleted_at is null explicitly, so a soft-deleted load
--     or payment leaves the list and the balance together.
--
-- product_name is joined from products, not frozen on the load (loads freeze
-- only unit and rate). If a product has since been soft-deleted, RLS hides it
-- and product_name is null; the screen then shows a generic "Load".
-- ============================================================================

create or replace function public.customer_ledger(
  p_customer_id uuid,
  p_type        text        default null,
  p_from        timestamptz default null,
  p_to          timestamptz default null,
  p_limit       integer     default 21,
  p_offset      integer     default 0
)
returns table (
  entry_type     text,
  entry_id       uuid,
  entry_at       timestamptz,
  amount         numeric,
  balance_after  numeric,
  challan_number text,
  load_id        uuid,
  product_name   text,
  quantity       numeric,
  unit           public.measurement_unit,
  rate           numeric,
  payment_status public.payment_status,
  method         public.payment_method,
  reference      text,
  notes          text
)
language sql
stable
security invoker
set search_path = ''
as $$
  with cust as (
    select c.opening_balance
    from public.customers c
    where c.id = p_customer_id
      and c.deleted_at is null
  ),
  ledger as (
    select
      'load'::text                       as entry_type,
      1                                  as type_rank,   -- see TIE-BREAK above
      l.id                               as entry_id,
      l.loaded_at                        as entry_at,
      l.total_amount                     as amount,
      l.total_amount                     as delta,
      l.challan_number                   as challan_number,
      null::uuid                         as load_id,
      pr.name                            as product_name,
      l.quantity                         as quantity,
      l.unit                             as unit,
      l.rate                             as rate,
      l.payment_status                   as payment_status,
      null::public.payment_method        as method,
      null::text                         as reference,
      l.notes                            as notes
    from public.loads l
    left join public.products pr on pr.id = l.product_id
    where l.customer_id = p_customer_id
      and l.deleted_at is null

    union all

    select
      'payment'::text                    as entry_type,
      0                                  as type_rank,   -- see TIE-BREAK above
      p.id                               as entry_id,
      p.paid_at                          as entry_at,
      p.amount                           as amount,
      -p.amount                          as delta,
      lk.challan_number                  as challan_number,
      p.load_id                          as load_id,
      null::text                         as product_name,
      null::numeric                      as quantity,
      null::public.measurement_unit      as unit,
      null::numeric                      as rate,
      null::public.payment_status        as payment_status,
      p.method                           as method,
      p.reference                        as reference,
      p.notes                            as notes
    from public.payments p
    left join public.loads lk
           on lk.id = p.load_id
          and lk.deleted_at is null
    where p.customer_id = p_customer_id
      and p.deleted_at is null
  ),
  running as (
    select
      ledger.*,
      cust.opening_balance
        + sum(ledger.delta) over (
            order by ledger.entry_at desc, ledger.type_rank, ledger.entry_id desc
            rows between current row and unbounded following
          ) as balance_after
    from ledger
    cross join cust
  )
  select
    r.entry_type,
    r.entry_id,
    r.entry_at,
    r.amount,
    r.balance_after,
    r.challan_number,
    r.load_id,
    r.product_name,
    r.quantity,
    r.unit,
    r.rate,
    r.payment_status,
    r.method,
    r.reference,
    r.notes
  from running r
  where (p_type is null or r.entry_type = p_type)
    and (p_from is null or r.entry_at >= p_from)
    and (p_to is null or r.entry_at < p_to)
  order by r.entry_at desc, r.type_rank, r.entry_id desc
  limit least(greatest(coalesce(p_limit, 21), 1), 200)
  offset greatest(coalesce(p_offset, 0), 0)
$$;

comment on function public.customer_ledger(
  uuid, text, timestamptz, timestamptz, integer, integer
) is
  'One customer''s live loads and payments merged newest-first (entry_at desc, '
  'payment before load at the same instant, id desc), a page at a time, each '
  'with the customer''s running balance after it. SECURITY INVOKER - RLS scopes '
  'it to the caller''s quarry; an admin or an unknown customer gets no rows.';

revoke all on function public.customer_ledger(
  uuid, text, timestamptz, timestamptz, integer, integer
) from public;
revoke all on function public.customer_ledger(
  uuid, text, timestamptz, timestamptz, integer, integer
) from anon;
grant execute on function public.customer_ledger(
  uuid, text, timestamptz, timestamptz, integer, integer
) to authenticated;
