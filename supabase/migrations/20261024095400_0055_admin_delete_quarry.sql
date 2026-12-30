-- 0055 — Permanently delete a quarry and everything in it
--
-- Backs the admin "Delete Quarry" action. One function, one transaction: either
-- the quarry and all of its data are gone, or nothing changed.
--
-- This is the one deliberate exception to "audit_log is append-only": the
-- quarry's own trail is removed with it, because audit_log.quarry_id is ON
-- DELETE RESTRICT and a trail pointing at a quarry that no longer exists has
-- no owner who could read it. Other quarries' trails are never touched.
--
-- Order follows the foreign keys (all ON DELETE RESTRICT inside a tenant):
--   payments -> loads, customers
--   salary_payments, labour_* , expenses -> labour (expenses also -> trucks)
--   loads -> customers, trucks, products
-- then the quarry's members (auth.users, which cascades to profiles, sessions
-- and identities), then the quarry itself (its challan and receipt counters
-- cascade). No business table has a delete trigger, so nothing re-fires.
--
-- service_role only, reached through the delete-quarry Edge Function, which
-- checks the caller is an active admin first.

create or replace function public.admin_delete_quarry(p_quarry_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_counts jsonb := '{}'::jsonb;
  v_n      integer;
begin
  -- Lock the quarry row so nothing is added to it while it is being emptied.
  perform 1 from public.quarries where id = p_quarry_id for update;
  if not found then
    raise exception 'That quarry no longer exists' using errcode = 'P0002';
  end if;

  delete from public.payments where quarry_id = p_quarry_id;
  get diagnostics v_n = row_count; v_counts := v_counts || jsonb_build_object('payments', v_n);

  delete from public.salary_payments where quarry_id = p_quarry_id;
  get diagnostics v_n = row_count; v_counts := v_counts || jsonb_build_object('salary_payments', v_n);

  delete from public.labour_advances where quarry_id = p_quarry_id;
  get diagnostics v_n = row_count; v_counts := v_counts || jsonb_build_object('labour_advances', v_n);

  delete from public.labour_overtime_entries where quarry_id = p_quarry_id;
  get diagnostics v_n = row_count; v_counts := v_counts || jsonb_build_object('labour_overtime_entries', v_n);

  delete from public.labour_attendance where quarry_id = p_quarry_id;
  get diagnostics v_n = row_count; v_counts := v_counts || jsonb_build_object('labour_attendance', v_n);

  delete from public.expenses where quarry_id = p_quarry_id;
  get diagnostics v_n = row_count; v_counts := v_counts || jsonb_build_object('expenses', v_n);

  delete from public.loads where quarry_id = p_quarry_id;
  get diagnostics v_n = row_count; v_counts := v_counts || jsonb_build_object('loads', v_n);

  delete from public.customers where quarry_id = p_quarry_id;
  get diagnostics v_n = row_count; v_counts := v_counts || jsonb_build_object('customers', v_n);

  delete from public.trucks where quarry_id = p_quarry_id;
  get diagnostics v_n = row_count; v_counts := v_counts || jsonb_build_object('trucks', v_n);

  delete from public.products where quarry_id = p_quarry_id;
  get diagnostics v_n = row_count; v_counts := v_counts || jsonb_build_object('products', v_n);

  delete from public.labour where quarry_id = p_quarry_id;
  get diagnostics v_n = row_count; v_counts := v_counts || jsonb_build_object('labour', v_n);

  delete from public.audit_log where quarry_id = p_quarry_id;
  get diagnostics v_n = row_count; v_counts := v_counts || jsonb_build_object('audit_log', v_n);

  -- Members: deleting the auth user removes the profile (cascade), every
  -- session and every identity, so nobody can sign in to a deleted quarry.
  delete from auth.users u
  using public.profiles p
  where p.id = u.id and p.quarry_id = p_quarry_id;
  get diagnostics v_n = row_count; v_counts := v_counts || jsonb_build_object('users', v_n);

  delete from public.quarries where id = p_quarry_id;

  return v_counts;
end;
$$;

comment on function public.admin_delete_quarry(uuid) is
  'Deletes a quarry, all of its data, its audit trail and its user accounts in one transaction. service_role only; reached through delete-quarry.';

revoke all on function public.admin_delete_quarry(uuid) from public;
revoke all on function public.admin_delete_quarry(uuid) from anon;
revoke all on function public.admin_delete_quarry(uuid) from authenticated;
grant execute on function public.admin_delete_quarry(uuid) to service_role;
