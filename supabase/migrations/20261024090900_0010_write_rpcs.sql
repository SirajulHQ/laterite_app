-- ============================================================================
-- 0010 — Write RPCs: create_load and record_payment
-- ----------------------------------------------------------------------------
-- Both are SECURITY INVOKER. They run with the caller's own privileges, so RLS
-- and the column grants from 0006 still apply underneath — the RPC adds
-- transactional correctness, not extra power. A `user` is turned away by
-- require_superuser() before anything else happens, and would be turned away by
-- the INSERT policy even if that check were removed.
--
-- A function body in Postgres is one transaction. So "insert the load, allocate
-- its challan number, record the money collected at loading, and reconcile the
-- load's payment status" either all happens or none of it does.
-- ============================================================================

-- ── Shared write guard ──────────────────────────────────────────────────────
-- Returns the caller's quarry, or raises. 42501 is insufficient_privilege,
-- which PostgREST turns into HTTP 403 — distinguishable in the app from a 404
-- or a network failure, which phase 3 needs in order to react correctly.
create or replace function private.require_superuser()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_quarry uuid;
  v_role   public.app_role;
begin
  v_role   := private.current_app_role();
  v_quarry := private.current_quarry_id();

  if v_role is null or v_quarry is null then
    raise exception 'Account or quarry is not active'
      using errcode = '42501';
  end if;

  if v_role <> 'superuser' then
    raise exception 'This action requires the superuser role'
      using errcode = '42501';
  end if;

  return v_quarry;
end;
$$;

revoke all on function private.require_superuser() from public;
grant execute on function private.require_superuser() to authenticated;
grant execute on function private.require_superuser() to service_role;


-- ── Keep a load's payment snapshot honest ───────────────────────────────────
-- Recomputes loads.paid_amount / payment_status / payment_method from the
-- payments actually linked to it, mirroring _syncLoadPaymentState in
-- quarry_controller.dart down to the 0.5 rupee tolerance.
--
-- Deliberately a plain invoker function so it adapts to its caller: from
-- create_load / record_payment it runs as the user and passes through RLS; from
-- the SECURITY DEFINER soft-delete RPCs it runs as the owner and bypasses it.
-- That is exactly why `deleted_at is null` is written out explicitly in the sum
-- instead of being left to the SELECT policy — in the definer context there is
-- no policy to rely on, and a soft-deleted payment must stop counting.
create or replace function private.sync_load_payment_state(
  p_quarry_id uuid,
  p_load_id   uuid
)
returns public.loads
language plpgsql
set search_path = ''
as $$
declare
  v_load   public.loads;
  v_paid   numeric;
  v_status public.payment_status;
  v_method public.payment_method;
begin
  -- Nothing to reconcile for a general balance payment.
  if p_load_id is null then
    return null;
  end if;

  select l.* into v_load
  from public.loads l
  where l.id = p_load_id
    and l.quarry_id = p_quarry_id;

  if not found then
    return null;
  end if;

  select coalesce(sum(p.amount), 0) into v_paid
  from public.payments p
  where p.load_id = p_load_id
    and p.quarry_id = p_quarry_id
    and p.deleted_at is null;

  if v_paid >= v_load.total_amount - 0.5 then
    v_status := 'paid';
  elsif v_paid > 0.5 then
    v_status := 'partial';
  else
    v_status := 'credit';
  end if;

  -- Once settled, prefer the method that settled it over a lingering "credit",
  -- so the record reads sensibly.
  v_method := v_load.payment_method;
  if v_status = 'paid' and v_load.payment_method = 'credit' then
    select p.method into v_method
    from public.payments p
    where p.load_id = p_load_id
      and p.quarry_id = p_quarry_id
      and p.deleted_at is null
    order by p.created_at desc, p.paid_at desc
    limit 1;
    v_method := coalesce(v_method, v_load.payment_method);
  end if;

  if v_load.paid_amount = v_paid
     and v_load.payment_status = v_status
     and v_load.payment_method = v_method then
    return v_load;                       -- no change, no audit noise
  end if;

  update public.loads l
     set paid_amount    = v_paid,
         payment_status = v_status,
         payment_method = v_method
   where l.id = p_load_id
     and l.quarry_id = p_quarry_id
  returning l.* into v_load;

  return v_load;
end;
$$;

revoke all on function private.sync_load_payment_state(uuid, uuid) from public;
grant execute on function private.sync_load_payment_state(uuid, uuid) to authenticated;
grant execute on function private.sync_load_payment_state(uuid, uuid) to service_role;


-- ── create_load ─────────────────────────────────────────────────────────────
-- quarry_id is taken from the caller's profile, never from a parameter. There
-- is deliberately no p_quarry_id argument: nothing a client sends can redirect
-- a load into another tenant.
--
-- rate is passed in because the loading form lets the owner override the
-- product's default; unit is frozen from the product unless pinned explicitly.
-- Both are stored on the row, so repricing a product later never rewrites this
-- load.
--
-- challan_number is not an argument and is not settable: the BEFORE INSERT
-- trigger from 0009 overwrites it from the quarry's counter.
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
  v_load   public.loads;
begin
  if p_quantity is null or p_quantity <= 0 then
    raise exception 'Quantity must be greater than zero'
      using errcode = '22023';
  end if;

  -- Validates the product and freezes the unit in one lookup.
  select coalesce(p_unit, pr.unit) into v_unit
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
    customer_id, truck_id, product_id,
    driver_name, driver_phone,
    quantity, unit, rate, total_amount,
    payment_status, payment_method, paid_amount,
    notes, loaded_at
  )
  values (
    coalesce(p_id, gen_random_uuid()), v_quarry,
    p_customer_id, p_truck_id, p_product_id,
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
  'Creates a load inside one transaction: allocates the challan number, freezes rate and unit, records money taken at loading, reconciles payment status.';


-- ── record_payment ──────────────────────────────────────────────────────────
-- Inserts the payment and re-reconciles the linked load's status in the same
-- transaction, so a load can never sit at "credit" with money against it.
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

  -- A payment against a load has to belong to that load's customer, or the
  -- customer ledger and the load's status disagree about who paid.
  if p_load_id is not null then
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

  perform private.sync_load_payment_state(v_quarry, p_load_id);

  return v_payment;
end;
$$;

comment on function public.record_payment is
  'Records money received and keeps the linked load''s payment_status in sync, in one transaction.';


-- ── Who may call them ───────────────────────────────────────────────────────
-- anon is revoked explicitly: a function in `public` with a grant to PUBLIC
-- would otherwise be callable with nothing but the shipped anon key.
revoke all on function public.create_load(
  uuid, uuid, uuid, numeric, numeric, numeric,
  public.payment_status, public.payment_method, numeric,
  public.measurement_unit, text, text, text, timestamptz, uuid
) from public;
grant execute on function public.create_load(
  uuid, uuid, uuid, numeric, numeric, numeric,
  public.payment_status, public.payment_method, numeric,
  public.measurement_unit, text, text, text, timestamptz, uuid
) to authenticated;

revoke all on function public.record_payment(
  uuid, numeric, public.payment_method, uuid, text, text, timestamptz, uuid
) from public;
grant execute on function public.record_payment(
  uuid, numeric, public.payment_method, uuid, text, text, timestamptz, uuid
) to authenticated;
