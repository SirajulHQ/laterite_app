-- ============================================================================
-- 0049 — Load-linked payments only; retire customer opening balances
-- ----------------------------------------------------------------------------
-- Every customer receivable now comes from a real load, and every received
-- payment belongs to exactly one load. This removes two ambiguous accounting
-- paths:
--
--   * customers.opening_balance can no longer create debt with no challan;
--   * a payment with load_id null can no longer lower the customer's balance
--     without changing any load.
--
-- Existing users are test accounts, so the migration deliberately clears the
-- legacy test data before enforcing the new invariants:
--
--   * every customers.opening_balance is reset to 0;
--   * every payment with load_id null is deleted. Receipt numbers are not
--     reused; the receipt counters intentionally keep their high-water marks.
--
-- Backward-compatible object shapes are retained:
--
--   * opening_balance remains a NOT NULL numeric column with default 0, and
--     v_customer_balances still exposes an opening_balance column (always 0);
--   * record_payment keeps its exact eight-argument signature and the nullable
--     p_load_id parameter, so old named calls still resolve, but a null load is
--     rejected with SQLSTATE 22023;
--   * customer_ledger keeps its signature and result-column order.
--
-- A table CHECK provides defense in depth against direct INSERT. A trigger
-- also validates that the live load belongs to the same quarry and customer,
-- locks it to serialize concurrent payments, and refuses overpayment. The
-- AFTER trigger synchronizes the load for both RPC and direct inserts/restores;
-- the existing explicit RPC synchronization is redundant but harmless.
-- ============================================================================

-- ── Retire the legacy test data ─────────────────────────────────────────────
update public.customers
   set opening_balance = 0
 where opening_balance <> 0;

-- These are test rows, so remove their audit history as well. Disable the
-- generic trigger around the cleanup so the migration does not manufacture a
-- fresh "deleted by unknown" activity entry for every retired test receipt.
alter table public.payments disable trigger payments_audit;

delete from public.audit_log a
using public.payments p
where a.table_name = 'payments'
  and a.record_id = p.id
  and p.load_id is null;

delete from public.payments
 where load_id is null;

alter table public.payments enable trigger payments_audit;

-- ── Stored invariants ───────────────────────────────────────────────────────
alter table public.customers
  add constraint customers_opening_balance_zero_ck
    check (opening_balance = 0);

alter table public.payments
  add constraint payments_load_required_ck
    check (load_id is not null);

comment on column public.customers.opening_balance is
  'Compatibility column retained for older clients. Always 0 since 0049; customer debt comes only from live loads.';
comment on column public.payments.load_id is
  'The load/challan this payment settles. Required by payments_load_required_ck since 0049.';

-- ── Payment validation and synchronization ─────────────────────────────────
create function private.validate_load_payment()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_quarry uuid;
  v_total        numeric;
  v_collected    numeric;
begin
  -- Trigger checks run before RLS. For an authenticated caller, preserve the
  -- existing boundary explicitly so a read-only user's direct INSERT receives
  -- the intended 42501 permission denial instead of a validation message.
  -- Database migrations and service-role maintenance have no auth.uid(); RLS
  -- already treats those privileged contexts separately.
  if (select auth.uid()) is not null then
    v_actor_quarry := private.require_superuser();
    if new.quarry_id <> v_actor_quarry then
      raise exception 'Cannot write outside your quarry'
        using errcode = '42501';
    end if;
  end if;

  if new.deleted_at is not null then
    return new;
  end if;

  if new.load_id is null then
    raise exception 'Choose an unpaid challan'
      using errcode = '22023';
  end if;

  -- Lock the load, so two concurrent payments cannot both observe the same
  -- remaining due and overpay it.
  select l.total_amount
    into v_total
  from public.loads l
  where l.id = new.load_id
    and l.quarry_id = new.quarry_id
    and l.customer_id = new.customer_id
    and l.deleted_at is null
  for update;

  if not found then
    raise exception 'That load does not belong to this customer'
      using errcode = '22023';
  end if;

  select coalesce(sum(p.amount), 0)
    into v_collected
  from public.payments p
  where p.load_id = new.load_id
    and p.quarry_id = new.quarry_id
    and p.deleted_at is null
    and p.id <> new.id;

  if new.amount > greatest(v_total - v_collected, 0) then
    raise exception 'Payment exceeds the challan due'
      using errcode = '22023';
  end if;

  return new;
end;
$$;

comment on function private.validate_load_payment() is
  'Before a live payment insert/restore: requires one live same-customer load, locks it, and refuses an amount above its remaining due.';

revoke all on function private.validate_load_payment() from public;
revoke all on function private.validate_load_payment() from anon;
revoke all on function private.validate_load_payment() from authenticated;

drop trigger if exists payments_validate_load on public.payments;
create trigger payments_validate_load
  before insert or update of deleted_at on public.payments
  for each row execute function private.validate_load_payment();

create function private.sync_payment_insert_or_restore()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.sync_load_payment_state(new.quarry_id, new.load_id);
  return null;
end;
$$;

comment on function private.sync_payment_insert_or_restore() is
  'After a payment insert/restore, reconciles the linked load payment snapshot. Direct inserts and RPC writes behave the same.';

revoke all on function private.sync_payment_insert_or_restore() from public;
revoke all on function private.sync_payment_insert_or_restore() from anon;
revoke all on function private.sync_payment_insert_or_restore() from authenticated;

drop trigger if exists payments_sync_insert_or_restore on public.payments;
create trigger payments_sync_insert_or_restore
  after insert or update of deleted_at on public.payments
  for each row
  when (new.deleted_at is null)
  execute function private.sync_payment_insert_or_restore();

-- ── record_payment: same signature, load now mandatory ──────────────────────
create or replace function public.record_payment(
  p_customer_id uuid,
  p_amount      numeric,
  p_method      public.payment_method default 'cash',
  p_load_id     uuid default null,
  p_reference   text default '',
  p_notes       text default '',
  p_paid_at     timestamptz default now(),
  p_id          uuid default null
)
returns public.payments
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_quarry  uuid := private.require_superuser();
  v_payment public.payments;
begin
  if p_amount is null or p_amount <= 0 then
    raise exception 'Payment amount must be greater than zero'
      using errcode = '22023';
  end if;

  if p_load_id is null then
    raise exception 'Choose an unpaid challan'
      using errcode = '22023';
  end if;

  -- The BEFORE trigger repeats this ownership check and also enforces the
  -- remaining due. Keeping the explicit message here preserves the RPC's
  -- contract for old callers.
  if not exists (
    select 1
    from public.loads l
    where l.id = p_load_id
      and l.quarry_id = v_quarry
      and l.customer_id = p_customer_id
      and l.deleted_at is null
  ) then
    raise exception 'That load does not belong to this customer'
      using errcode = '22023';
  end if;

  insert into public.payments (
    id, quarry_id, customer_id, load_id, amount, method, reference, notes, paid_at
  )
  values (
    coalesce(p_id, gen_random_uuid()), v_quarry, p_customer_id, p_load_id,
    p_amount, p_method, coalesce(p_reference, ''), coalesce(p_notes, ''),
    coalesce(p_paid_at, now())
  )
  returning * into v_payment;

  -- The AFTER trigger already did this. Keep the call so the function remains
  -- self-evidently transactional and compatible if the trigger is inspected
  -- or replaced independently later.
  perform private.sync_load_payment_state(v_quarry, p_load_id);

  return v_payment;
end;
$$;

comment on function public.record_payment is
  'Records money against one unpaid challan, refuses overpayment, and keeps that load''s payment snapshot in sync. p_load_id is retained as a nullable argument for old-call compatibility but null is rejected.';

-- Signature and grants are unchanged, but pin the intended access explicitly.
revoke all on function public.record_payment(
  uuid, numeric, public.payment_method, uuid, text, text, timestamptz, uuid
) from public;
revoke all on function public.record_payment(
  uuid, numeric, public.payment_method, uuid, text, text, timestamptz, uuid
) from anon;
grant execute on function public.record_payment(
  uuid, numeric, public.payment_method, uuid, text, text, timestamptz, uuid
) to authenticated;

-- ── Customer balance: billed live loads - payments on those live loads ──────
create or replace view public.v_customer_balances
with (security_invoker = true) as
select
  c.quarry_id,
  c.id   as customer_id,
  c.name,
  c.phone,
  0::numeric(14,2)                 as opening_balance,
  coalesce(b.total_billed, 0)      as total_billed,
  coalesce(p.total_collected, 0)   as total_collected,
  coalesce(b.total_billed, 0)
    - coalesce(p.total_collected, 0) as outstanding
from public.customers c
left join (
  select l.quarry_id, l.customer_id, sum(l.total_amount) as total_billed
  from public.loads l
  where l.deleted_at is null
  group by l.quarry_id, l.customer_id
) b on b.quarry_id = c.quarry_id and b.customer_id = c.id
left join (
  select l.quarry_id, l.customer_id, sum(pm.amount) as total_collected
  from public.payments pm
  join public.loads l
    on l.id = pm.load_id
   and l.quarry_id = pm.quarry_id
   and l.deleted_at is null
  where pm.deleted_at is null
  group by l.quarry_id, l.customer_id
) p on p.quarry_id = c.quarry_id and p.customer_id = c.id
where c.deleted_at is null;

comment on view public.v_customer_balances is
  'Derived customer debt: live load totals minus live payments linked to those live loads. opening_balance is a compatibility column fixed at 0 since 0049.';

-- ── Customer ledger: same shape, no opening balance or unlinked payments ────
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
    select c.id
    from public.customers c
    where c.id = p_customer_id
      and c.deleted_at is null
  ),
  ledger as (
    select
      'load'::text                       as entry_type,
      1                                  as type_rank,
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
      0                                  as type_rank,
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
    join public.loads lk
      on lk.id = p.load_id
     and lk.quarry_id = p.quarry_id
     and lk.customer_id = p_customer_id
     and lk.deleted_at is null
    where p.customer_id = p_customer_id
      and p.deleted_at is null
  ),
  running as (
    select
      ledger.*,
      sum(ledger.delta) over (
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
  'One customer''s live loads and their linked payments merged newest-first, a page at a time, with running debt from zero. Same result shape as before; opening balance and unlinked payments were retired in 0049. SECURITY INVOKER: RLS scopes it to the caller quarry.';

revoke all on function public.customer_ledger(
  uuid, text, timestamptz, timestamptz, integer, integer
) from public;
revoke all on function public.customer_ledger(
  uuid, text, timestamptz, timestamptz, integer, integer
) from anon;
grant execute on function public.customer_ledger(
  uuid, text, timestamptz, timestamptz, integer, integer
) to authenticated;
