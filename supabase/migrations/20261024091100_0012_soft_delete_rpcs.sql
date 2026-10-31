-- ============================================================================
-- 0012 — Soft delete and restore
-- ----------------------------------------------------------------------------
-- "Delete" in this app means "set deleted_at". These sixteen functions are the
-- only way to do it, and the only way to undo it.
--
-- They are SECURITY DEFINER, which is a deliberate departure from the
-- invoker-everywhere rule and needs saying plainly: `deleted_at` and
-- `deleted_by` are in no UPDATE grant, and the UPDATE policies refuse both a
-- live-to-deleted and a deleted-to-live transition. That is what stops a client
-- from faking a delete or quietly resurrecting a row. A soft-delete RPC has to
-- cross exactly that line, so it cannot be an invoker function without first
-- punching the hole it exists to protect.
--
-- The privilege that buys is fenced in every function, identically:
--   * private.require_superuser() first, before anything is read or written.
--     It raises 42501 (-> HTTP 403) for a `user`, for an admin, for a
--     deactivated profile and for a deactivated quarry.
--   * every statement carries `quarry_id = v_quarry`, so the definer rights
--     cannot reach another tenant even with a guessed id.
--   * set search_path = '' and fully-qualified names, so no search_path trick
--     can redirect a call.
--   * EXECUTE revoked from public and anon, granted to authenticated only.
--
-- Restore is limited to the same 30-day window the Recently-deleted screen
-- shows (private.deleted_retention_days()). Because a definer function
-- bypasses RLS, that window is re-checked here in SQL rather than left to the
-- policy.
--
-- Cascades mirror what the offline repository did:
--   load   -> its linked payments        (deleteLoad removed them too)
--   labour -> its salary history
--   expense-> its mirrored salary payment, via the trigger in 0011
-- Children are stamped with the parent's exact deleted_at — now() is the
-- transaction timestamp, so they match to the microsecond. Restore then revives
-- only the children bearing that stamp, leaving anything deleted earlier on its
-- own still deleted.
--
-- Not cascaded: a customer keeps its loads and payments, as before. The
-- customer drops out of lists and out of the outstanding total, and the history
-- stays intact for when they are restored.
-- ============================================================================


-- ── products ────────────────────────────────────────────────────────────────
create or replace function public.soft_delete_product(p_id uuid)
returns public.products
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_row    public.products;
begin
  update public.products x
     set deleted_at = now(),
         deleted_by = (select auth.uid())
   where x.id = p_id
     and x.quarry_id = v_quarry
     and x.deleted_at is null
  returning x.* into v_row;

  if not found then
    raise exception 'Product not found in this quarry, or already deleted'
      using errcode = 'P0002';
  end if;

  return v_row;
end;
$$;

create or replace function public.restore_product(p_id uuid)
returns public.products
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_row    public.products;
begin
  select x.* into v_row
  from public.products x
  where x.id = p_id
    and x.quarry_id = v_quarry;

  if not found or v_row.deleted_at is null then
    raise exception 'Product not found in this quarry, or is not deleted'
      using errcode = 'P0002';
  end if;

  if v_row.deleted_at <= now() - make_interval(days => private.deleted_retention_days()) then
    raise exception 'That record is outside the % day restore window',
      private.deleted_retention_days()
      using errcode = '22023';
  end if;

  update public.products x
     set deleted_at = null,
         deleted_by = null
   where x.id = p_id
     and x.quarry_id = v_quarry
  returning x.* into v_row;

  return v_row;
end;
$$;


-- ── customers ───────────────────────────────────────────────────────────────
create or replace function public.soft_delete_customer(p_id uuid)
returns public.customers
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_row    public.customers;
begin
  update public.customers x
     set deleted_at = now(),
         deleted_by = (select auth.uid())
   where x.id = p_id
     and x.quarry_id = v_quarry
     and x.deleted_at is null
  returning x.* into v_row;

  if not found then
    raise exception 'Customer not found in this quarry, or already deleted'
      using errcode = 'P0002';
  end if;

  return v_row;
end;
$$;

create or replace function public.restore_customer(p_id uuid)
returns public.customers
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_row    public.customers;
begin
  select x.* into v_row
  from public.customers x
  where x.id = p_id
    and x.quarry_id = v_quarry;

  if not found or v_row.deleted_at is null then
    raise exception 'Customer not found in this quarry, or is not deleted'
      using errcode = 'P0002';
  end if;

  if v_row.deleted_at <= now() - make_interval(days => private.deleted_retention_days()) then
    raise exception 'That record is outside the % day restore window',
      private.deleted_retention_days()
      using errcode = '22023';
  end if;

  update public.customers x
     set deleted_at = null,
         deleted_by = null
   where x.id = p_id
     and x.quarry_id = v_quarry
  returning x.* into v_row;

  return v_row;
end;
$$;


-- ── trucks ──────────────────────────────────────────────────────────────────
create or replace function public.soft_delete_truck(p_id uuid)
returns public.trucks
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_row    public.trucks;
begin
  update public.trucks x
     set deleted_at = now(),
         deleted_by = (select auth.uid())
   where x.id = p_id
     and x.quarry_id = v_quarry
     and x.deleted_at is null
  returning x.* into v_row;

  if not found then
    raise exception 'Truck not found in this quarry, or already deleted'
      using errcode = 'P0002';
  end if;

  return v_row;
end;
$$;

create or replace function public.restore_truck(p_id uuid)
returns public.trucks
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_row    public.trucks;
begin
  select x.* into v_row
  from public.trucks x
  where x.id = p_id
    and x.quarry_id = v_quarry;

  if not found or v_row.deleted_at is null then
    raise exception 'Truck not found in this quarry, or is not deleted'
      using errcode = 'P0002';
  end if;

  if v_row.deleted_at <= now() - make_interval(days => private.deleted_retention_days()) then
    raise exception 'That record is outside the % day restore window',
      private.deleted_retention_days()
      using errcode = '22023';
  end if;

  update public.trucks x
     set deleted_at = null,
         deleted_by = null
   where x.id = p_id
     and x.quarry_id = v_quarry
  returning x.* into v_row;

  return v_row;
end;
$$;


-- ── expenses ────────────────────────────────────────────────────────────────
-- No mirror handling here. The trigger in 0011 watches expenses.deleted_at and
-- moves the salary_payments row with it, in this same transaction.
create or replace function public.soft_delete_expense(p_id uuid)
returns public.expenses
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_row    public.expenses;
begin
  update public.expenses x
     set deleted_at = now(),
         deleted_by = (select auth.uid())
   where x.id = p_id
     and x.quarry_id = v_quarry
     and x.deleted_at is null
  returning x.* into v_row;

  if not found then
    raise exception 'Expense not found in this quarry, or already deleted'
      using errcode = 'P0002';
  end if;

  return v_row;
end;
$$;

create or replace function public.restore_expense(p_id uuid)
returns public.expenses
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_row    public.expenses;
begin
  select x.* into v_row
  from public.expenses x
  where x.id = p_id
    and x.quarry_id = v_quarry;

  if not found or v_row.deleted_at is null then
    raise exception 'Expense not found in this quarry, or is not deleted'
      using errcode = 'P0002';
  end if;

  if v_row.deleted_at <= now() - make_interval(days => private.deleted_retention_days()) then
    raise exception 'That record is outside the % day restore window',
      private.deleted_retention_days()
      using errcode = '22023';
  end if;

  update public.expenses x
     set deleted_at = null,
         deleted_by = null
   where x.id = p_id
     and x.quarry_id = v_quarry
  returning x.* into v_row;

  return v_row;
end;
$$;


-- ── labour (cascades to its salary history) ─────────────────────────────────
create or replace function public.soft_delete_labour(p_id uuid)
returns public.labour
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid        := private.require_superuser();
  v_actor  uuid        := (select auth.uid());
  v_now    timestamptz := now();
  v_row    public.labour;
begin
  update public.labour x
     set deleted_at = v_now,
         deleted_by = v_actor
   where x.id = p_id
     and x.quarry_id = v_quarry
     and x.deleted_at is null
  returning x.* into v_row;

  if not found then
    raise exception 'Labour not found in this quarry, or already deleted'
      using errcode = 'P0002';
  end if;

  -- Only the live children, stamped with the parent's exact timestamp so
  -- restore_labour knows which ones it owns.
  update public.salary_payments sp
     set deleted_at = v_now,
         deleted_by = v_actor
   where sp.labour_id = p_id
     and sp.quarry_id = v_quarry
     and sp.deleted_at is null;

  return v_row;
end;
$$;

create or replace function public.restore_labour(p_id uuid)
returns public.labour
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry     uuid := private.require_superuser();
  v_deleted_at timestamptz;
  v_row        public.labour;
begin
  select x.* into v_row
  from public.labour x
  where x.id = p_id
    and x.quarry_id = v_quarry;

  if not found or v_row.deleted_at is null then
    raise exception 'Labour not found in this quarry, or is not deleted'
      using errcode = 'P0002';
  end if;

  if v_row.deleted_at <= now() - make_interval(days => private.deleted_retention_days()) then
    raise exception 'That record is outside the % day restore window',
      private.deleted_retention_days()
      using errcode = '22023';
  end if;

  v_deleted_at := v_row.deleted_at;

  update public.labour x
     set deleted_at = null,
         deleted_by = null
   where x.id = p_id
     and x.quarry_id = v_quarry
  returning x.* into v_row;

  -- Exactly the children that went down with this labour. Salary payments
  -- deleted separately, before or after, stay deleted.
  update public.salary_payments sp
     set deleted_at = null,
         deleted_by = null
   where sp.labour_id = p_id
     and sp.quarry_id = v_quarry
     and sp.deleted_at = v_deleted_at;

  return v_row;
end;
$$;


-- ── loads (cascades to its payments) ────────────────────────────────────────
create or replace function public.soft_delete_load(p_id uuid)
returns public.loads
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid        := private.require_superuser();
  v_actor  uuid        := (select auth.uid());
  v_now    timestamptz := now();
  v_row    public.loads;
begin
  update public.loads x
     set deleted_at = v_now,
         deleted_by = v_actor
   where x.id = p_id
     and x.quarry_id = v_quarry
     and x.deleted_at is null
  returning x.* into v_row;

  if not found then
    raise exception 'Load not found in this quarry, or already deleted'
      using errcode = 'P0002';
  end if;

  -- Money recorded against this load goes with it, so the customer's collected
  -- total and the day's collections both drop by the right amount.
  update public.payments p
     set deleted_at = v_now,
         deleted_by = v_actor
   where p.load_id = p_id
     and p.quarry_id = v_quarry
     and p.deleted_at is null;

  -- The challan number stays on the row and stays claimed. It is never
  -- reissued, deleted or not.
  return v_row;
end;
$$;

create or replace function public.restore_load(p_id uuid)
returns public.loads
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry     uuid := private.require_superuser();
  v_deleted_at timestamptz;
  v_row        public.loads;
begin
  select x.* into v_row
  from public.loads x
  where x.id = p_id
    and x.quarry_id = v_quarry;

  if not found or v_row.deleted_at is null then
    raise exception 'Load not found in this quarry, or is not deleted'
      using errcode = 'P0002';
  end if;

  if v_row.deleted_at <= now() - make_interval(days => private.deleted_retention_days()) then
    raise exception 'That record is outside the % day restore window',
      private.deleted_retention_days()
      using errcode = '22023';
  end if;

  v_deleted_at := v_row.deleted_at;

  update public.loads x
     set deleted_at = null,
         deleted_by = null
   where x.id = p_id
     and x.quarry_id = v_quarry
  returning x.* into v_row;

  update public.payments p
     set deleted_at = null,
         deleted_by = null
   where p.load_id = p_id
     and p.quarry_id = v_quarry
     and p.deleted_at = v_deleted_at;

  -- The payments are back, so the load's snapshot has to be recomputed. This is
  -- what makes a restore land on "paid"/"partial" again instead of "credit".
  perform private.sync_load_payment_state(v_quarry, p_id);

  select x.* into v_row
  from public.loads x
  where x.id = p_id;

  return v_row;
end;
$$;


-- ── payments ────────────────────────────────────────────────────────────────
create or replace function public.soft_delete_payment(p_id uuid)
returns public.payments
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_row    public.payments;
begin
  update public.payments x
     set deleted_at = now(),
         deleted_by = (select auth.uid())
   where x.id = p_id
     and x.quarry_id = v_quarry
     and x.deleted_at is null
  returning x.* into v_row;

  if not found then
    raise exception 'Payment not found in this quarry, or already deleted'
      using errcode = 'P0002';
  end if;

  -- Same transaction: taking money off a load moves it back towards credit.
  perform private.sync_load_payment_state(v_quarry, v_row.load_id);

  return v_row;
end;
$$;

create or replace function public.restore_payment(p_id uuid)
returns public.payments
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_row    public.payments;
begin
  select x.* into v_row
  from public.payments x
  where x.id = p_id
    and x.quarry_id = v_quarry;

  if not found or v_row.deleted_at is null then
    raise exception 'Payment not found in this quarry, or is not deleted'
      using errcode = 'P0002';
  end if;

  if v_row.deleted_at <= now() - make_interval(days => private.deleted_retention_days()) then
    raise exception 'That record is outside the % day restore window',
      private.deleted_retention_days()
      using errcode = '22023';
  end if;

  -- A payment cannot come back to a load that is still deleted; the load's
  -- status would then be computed from money attached to a row nobody can see.
  if v_row.load_id is not null and exists (
    select 1
    from public.loads l
    where l.id = v_row.load_id
      and l.quarry_id = v_quarry
      and l.deleted_at is not null
  ) then
    raise exception 'Restore the load first — this payment belongs to a deleted load'
      using errcode = '22023';
  end if;

  update public.payments x
     set deleted_at = null,
         deleted_by = null
   where x.id = p_id
     and x.quarry_id = v_quarry
  returning x.* into v_row;

  perform private.sync_load_payment_state(v_quarry, v_row.load_id);

  return v_row;
end;
$$;


-- ── salary payments ─────────────────────────────────────────────────────────
-- A mirrored row (one whose id matches an expense) is not deletable or
-- restorable on its own: the expense owns it. Allowing it would leave the
-- salary history and the expense ledger disagreeing about whether a wage was
-- paid, with nothing to show which one is right.
create or replace function public.soft_delete_salary_payment(p_id uuid)
returns public.salary_payments
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_row    public.salary_payments;
begin
  if exists (select 1 from public.expenses e where e.id = p_id) then
    raise exception 'This salary payment comes from a salary expense. Delete the expense instead.'
      using errcode = '42501';
  end if;

  update public.salary_payments x
     set deleted_at = now(),
         deleted_by = (select auth.uid())
   where x.id = p_id
     and x.quarry_id = v_quarry
     and x.deleted_at is null
  returning x.* into v_row;

  if not found then
    raise exception 'Salary payment not found in this quarry, or already deleted'
      using errcode = 'P0002';
  end if;

  return v_row;
end;
$$;

create or replace function public.restore_salary_payment(p_id uuid)
returns public.salary_payments
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quarry uuid := private.require_superuser();
  v_row    public.salary_payments;
begin
  if exists (select 1 from public.expenses e where e.id = p_id) then
    raise exception 'This salary payment comes from a salary expense. Restore the expense instead.'
      using errcode = '42501';
  end if;

  select x.* into v_row
  from public.salary_payments x
  where x.id = p_id
    and x.quarry_id = v_quarry;

  if not found or v_row.deleted_at is null then
    raise exception 'Salary payment not found in this quarry, or is not deleted'
      using errcode = 'P0002';
  end if;

  if v_row.deleted_at <= now() - make_interval(days => private.deleted_retention_days()) then
    raise exception 'That record is outside the % day restore window',
      private.deleted_retention_days()
      using errcode = '22023';
  end if;

  update public.salary_payments x
     set deleted_at = null,
         deleted_by = null
   where x.id = p_id
     and x.quarry_id = v_quarry
  returning x.* into v_row;

  return v_row;
end;
$$;


-- ── A mirrored salary payment is not directly editable either ───────────────
-- Replaces the generic UPDATE policy from 0007 on this one table. The mirror
-- trigger in 0011 is unaffected: it runs SECURITY DEFINER as the table owner,
-- which RLS does not apply to.
drop policy "salary_payments_update_superuser" on public.salary_payments;

create policy "salary_payments_update_superuser"
  on public.salary_payments
  for update
  to authenticated
  using (
    deleted_at is null
    and quarry_id = (select private.current_quarry_id())
    and (select private.is_superuser())
    and not exists (
      select 1 from public.expenses e where e.id = salary_payments.id
    )
  )
  with check (
    deleted_at is null
    and deleted_by is null
    and quarry_id = (select private.current_quarry_id())
    and (select private.is_superuser())
    and not exists (
      select 1 from public.expenses e where e.id = salary_payments.id
    )
  );


-- ── Who may call these ──────────────────────────────────────────────────────
-- Generated so no function can be missed. SECURITY DEFINER functions reachable
-- by anon would be a hole big enough to drive a tipper through, so anon and
-- PUBLIC are revoked and only `authenticated` is granted. require_superuser()
-- inside each one does the rest.
do $do$
declare
  fn text;
  entities text[] := array[
    'product', 'customer', 'truck', 'expense',
    'labour', 'load', 'payment', 'salary_payment'
  ];
  e text;
begin
  foreach e in array entities loop
    foreach fn in array array['soft_delete_' || e, 'restore_' || e] loop
      execute format('revoke all on function public.%I(uuid) from public', fn);
      execute format('revoke all on function public.%I(uuid) from anon', fn);
      execute format('grant execute on function public.%I(uuid) to authenticated', fn);
    end loop;
  end loop;
end;
$do$;
