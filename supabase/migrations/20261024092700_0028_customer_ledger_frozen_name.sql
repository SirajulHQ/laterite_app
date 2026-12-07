-- ============================================================================
-- 0028 — Customer ledger reads the frozen product name
-- ----------------------------------------------------------------------------
-- 0024 joined products for the name, so a renamed product renamed every old row
-- in the ledger, and a soft-deleted product (hidden by RLS) turned its name into
-- null, which the screen shows as a generic "Load". Since 0027 the name lives on
-- the load itself.
--
-- Everything else is exactly as 0024: same signature, same result columns in
-- the same order and types, same ordering, running balance, filters and paging,
-- SECURITY INVOKER with an empty search_path. The only changes are
-- `pr.name` -> `l.product_name` and dropping the now-unused left join on
-- products (which also removes a join from every page). CREATE OR REPLACE keeps
-- the grants from 0024 (authenticated yes, anon no).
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
      1                                  as type_rank,   -- see TIE-BREAK in 0024
      l.id                               as entry_id,
      l.loaded_at                        as entry_at,
      l.total_amount                     as amount,
      l.total_amount                     as delta,
      l.challan_number                   as challan_number,
      null::uuid                         as load_id,
      l.product_name                     as product_name,
      l.quantity                         as quantity,
      l.unit                             as unit,
      l.rate                             as rate,
      l.payment_status                   as payment_status,
      null::public.payment_method        as method,
      null::text                         as reference,
      l.notes                            as notes
    from public.loads l
    where l.customer_id = p_customer_id
      and l.deleted_at is null

    union all

    select
      'payment'::text                    as entry_type,
      0                                  as type_rank,   -- see TIE-BREAK in 0024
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
  'with the customer''s running balance after it. A load row carries the product '
  'name frozen on the load (loads.product_name). SECURITY INVOKER - RLS scopes '
  'it to the caller''s quarry; an admin or an unknown customer gets no rows.';
