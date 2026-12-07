-- ============================================================================
-- 0029 — sync_load_payment_state runs as its owner
-- ----------------------------------------------------------------------------
-- private.sync_load_payment_state is the ONLY SQL that writes
-- loads.payment_status, paid_amount and payment_method. 0010 made it a plain
-- invoker function, so when create_load or record_payment (both invoker) called
-- it, the UPDATE ran as `authenticated` and needed UPDATE on those three
-- columns. That is the grant the next migration takes away, together with rate
-- and unit, so that no client can edit payment state directly. Revoked while
-- sync stays invoker, record_payment would fail on every payment against a load.
--
-- So sync becomes SECURITY DEFINER with an empty search_path, like the
-- soft-delete RPCs that already call it (those have always run it as the owner;
-- this makes the other two callers agree with them). Having stopped relying on
-- the caller's own rights, it has to check them itself:
--
--   * An authenticated caller (auth.uid() is not null) must pass
--     private.can_write_quarry(p_quarry_id): the quarry is the one they belong
--     to AND they are a superuser. Those helpers read profiles live, so a
--     deactivated user or quarry, an admin, a read-only `user` and a superuser
--     of another quarry all fail it. Every real caller is a superuser acting on
--     their own quarry (create_load, record_payment and the restore and
--     soft-delete RPCs all begin with require_superuser(), and the edit trigger
--     in 0030 fires only for an UPDATE the superuser-only UPDATE policy let
--     through), so nothing that works today stops working.
--   * A caller with no auth.uid() is a trusted backend: service_role, or an
--     operator in SQL. anon has no EXECUTE and no USAGE on `private`, so it
--     cannot get here at all.
--   * The load is still looked up with `quarry_id = p_quarry_id`, so naming a
--     load from another quarry finds nothing and changes nothing.
--
-- It stays out of reach of the API: `private` is not an exposed schema
-- (config.toml), so PostgREST cannot route to it, and anon and PUBLIC have no
-- EXECUTE. authenticated keeps EXECUTE only because the invoker callers
-- create_load and record_payment need it to call it.
--
-- Behaviour is otherwise byte for byte 0010: same arithmetic (0.5 rupee
-- tolerance), same method rule, same no-op short circuit that keeps the audit
-- log quiet. One thing differs by design: the load is no longer filtered by
-- the loads SELECT/UPDATE policies, so it can be found and updated while
-- soft-deleted. No caller does that: record_payment demands a live load, and
-- restore_load calls it after un-deleting. (The DEFINER soft-delete callers
-- already saw it that way.)
-- ============================================================================

create or replace function private.sync_load_payment_state(
  p_quarry_id uuid,
  p_load_id   uuid
)
returns public.loads
language plpgsql
security definer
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

  -- Authorization, before anything is read or written.
  if (select auth.uid()) is not null
     and not private.can_write_quarry(p_quarry_id) then
    raise exception 'Not allowed to reconcile loads in this quarry'
      using errcode = '42501';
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

comment on function private.sync_load_payment_state(uuid, uuid) is
  'Recomputes a load''s paid_amount, payment_status and payment_method from its live payments. SECURITY DEFINER: the only writer of those columns. An authenticated caller must be a superuser of p_quarry_id.';

-- Same grants as 0010, restated so the intent is next to the definition.
revoke all on function private.sync_load_payment_state(uuid, uuid) from public;
revoke all on function private.sync_load_payment_state(uuid, uuid) from anon;
grant execute on function private.sync_load_payment_state(uuid, uuid) to authenticated;
grant execute on function private.sync_load_payment_state(uuid, uuid) to service_role;
