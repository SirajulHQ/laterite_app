-- ============================================================================
-- 0041 — Payment receipt numbers
-- ----------------------------------------------------------------------------
-- Payments now carry a human receipt number, the same way loads carry a challan
-- number (0009). The number looks like `LQ-2026-R0001`: the quarry's prefix,
-- the year, an `R` marker (so it never collides with a challan), and a
-- per-quarry, per-year sequence padded to four digits.
--
-- As with challans, the sequence lives in a counter table with no grants and no
-- policies, so the only way to get a number is through the SECURITY DEFINER
-- allocator below, and a BEFORE INSERT trigger on payments *always* overwrites
-- whatever the client sent. Both payment insert paths — record_payment and the
-- "Collected at loading" row minted inside create_load — go through the trigger,
-- so every payment is numbered with no change to those RPCs.
--
-- Existing rows are backfilled deterministically (per quarry, per paid-year, in
-- time order) and the counters are seeded to continue from there, before the
-- column is made NOT NULL and unique.
-- ============================================================================

-- 1. The column, nullable until the backfill fills it.
alter table public.payments
  add column if not exists receipt_number text;

-- 2. The per-quarry, per-year counter. No grants, RLS on, no policies — exactly
--    like quarry_counters, so it is unreachable from the API.
create table if not exists public.quarry_receipt_counters (
  quarry_id   uuid not null references public.quarries (id) on delete cascade,
  year        smallint not null check (year between 2000 and 2999),
  last_number integer not null default 0,
  primary key (quarry_id, year)
);

comment on table public.quarry_receipt_counters is
  'Per-quarry, per-year payment receipt sequence. Server-side only; '
  'unreachable from the API.';

alter table public.quarry_receipt_counters enable row level security;

-- 3. Backfill existing payments: number them per (quarry, paid-year) in time
--    order, using the quarry prefix. Done before NOT NULL so every row is set.
update public.payments p
   set receipt_number = n.prefix || '-' || n.yr::text || '-R'
                        || lpad(n.rn::text, 4, '0')
from (
  select
    pm.id,
    q.challan_prefix as prefix,
    extract(
      year from (pm.paid_at at time zone private.app_timezone())
    )::int as yr,
    row_number() over (
      partition by
        pm.quarry_id,
        extract(year from (pm.paid_at at time zone private.app_timezone()))
      order by pm.paid_at, pm.created_at, pm.id
    ) as rn
  from public.payments pm
  join public.quarries q on q.id = pm.quarry_id
) n
where p.id = n.id;

-- 4. Seed the counters so new receipts continue after the backfilled ones.
insert into public.quarry_receipt_counters (quarry_id, year, last_number)
select
  pm.quarry_id,
  extract(year from (pm.paid_at at time zone private.app_timezone()))::int,
  count(*)
from public.payments pm
group by
  pm.quarry_id,
  extract(year from (pm.paid_at at time zone private.app_timezone()))
on conflict (quarry_id, year)
  do update set last_number = excluded.last_number;

-- 5. Now the column can be required and unique within a quarry.
alter table public.payments
  alter column receipt_number set not null;

alter table public.payments
  add constraint payments_receipt_number_ck
    check (length(btrim(receipt_number)) > 0);

alter table public.payments
  add constraint payments_receipt_uq unique (quarry_id, receipt_number);

-- 6. Allocator: atomically bumps the counter and returns the next number.
create or replace function private.next_receipt_number(p_quarry_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_prefix text;
  v_year   integer;
  v_seq    integer;
begin
  select q.challan_prefix
    into v_prefix
  from public.quarries q
  where q.id = p_quarry_id
    and q.is_active;

  if v_prefix is null then
    raise exception 'Quarry % is not available', p_quarry_id
      using errcode = 'P0002';
  end if;

  v_year := extract(
    year from (now() at time zone private.app_timezone())
  )::integer;

  insert into public.quarry_receipt_counters as qc (quarry_id, year, last_number)
  values (p_quarry_id, v_year, 1)
  on conflict (quarry_id, year)
    do update set last_number = qc.last_number + 1
  returning qc.last_number into v_seq;

  return v_prefix || '-' || v_year::text || '-R' || lpad(v_seq::text, 4, '0');
end;
$$;

comment on function private.next_receipt_number(uuid) is
  'Atomically allocates the next payment receipt number for a quarry. Numbers '
  'are never reused, including after a soft delete.';

-- 7. Trigger: unconditional, like the challan trigger. Anything the client put
--    in receipt_number is discarded.
create or replace function private.assign_receipt_number()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.receipt_number := private.next_receipt_number(new.quarry_id);
  return new;
end;
$$;

drop trigger if exists payments_assign_receipt_number on public.payments;
create trigger payments_assign_receipt_number
  before insert on public.payments
  for each row execute function private.assign_receipt_number();

-- Only ever called by the trigger.
revoke all on function private.next_receipt_number(uuid) from public;
revoke all on function private.next_receipt_number(uuid) from anon;
revoke all on function private.next_receipt_number(uuid) from authenticated;

-- 8. Surface the receipt number on payment rows of the customer ledger. This
--    recreates customer_ledger exactly as 0040 (with truck_number) and adds a
--    receipt_number column — null for loads, p.receipt_number for payments.
drop function if exists public.customer_ledger(
  uuid, text, timestamptz, timestamptz, integer, integer
);

create function public.customer_ledger(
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
  truck_number   text,
  receipt_number text,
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
      t.number                           as truck_number,
      null::text                         as receipt_number,
      l.product_name                     as product_name,
      l.quantity                         as quantity,
      l.unit                             as unit,
      l.rate                             as rate,
      l.payment_status                   as payment_status,
      null::public.payment_method        as method,
      null::text                         as reference,
      l.notes                            as notes
    from public.loads l
    left join public.trucks t
           on t.id = l.truck_id
          and t.deleted_at is null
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
      null::text                         as truck_number,
      p.receipt_number                   as receipt_number,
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
    r.truck_number,
    r.receipt_number,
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
  'with the customer''s running balance after it. Load rows carry the frozen '
  'product name and live truck number; payment rows carry the receipt number. '
  'SECURITY INVOKER - RLS scopes it to the caller''s quarry.';

revoke all on function public.customer_ledger(
  uuid, text, timestamptz, timestamptz, integer, integer
) from public;
revoke all on function public.customer_ledger(
  uuid, text, timestamptz, timestamptz, integer, integer
) from anon;
grant execute on function public.customer_ledger(
  uuid, text, timestamptz, timestamptz, integer, integer
) to authenticated;
