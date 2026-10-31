-- ============================================================================
-- 0014 — Admin-only SQL surface
-- ----------------------------------------------------------------------------
-- Two things the admin Edge Functions need that the app must never have. Both
-- are reachable only with the service-role key, which lives in Edge Function
-- secrets and nowhere else.
-- ============================================================================


-- ── Quarry list with user counts ────────────────────────────────────────────
-- Backs the admin home screen: every quarry, its status, how many users.
--
-- Declared `security_invoker = true` even though only the service role will
-- query it. The service role has BYPASSRLS, so it still sees every quarry —
-- but if this view is ever granted to `authenticated` by accident, RLS on the
-- underlying tables kicks in and a quarry owner sees only their own row
-- instead of a list of every customer of the product. An owner-rights view
-- here would be a silent tenant leak; this way the grant is not the only thing
-- standing between tenants.
create view public.v_admin_quarry_overview
with (security_invoker = true) as
select
  q.id,
  q.name,
  q.address,
  q.phone,
  q.challan_prefix,
  q.is_active,
  q.created_at,
  count(p.id)                                  as user_count,
  count(p.id) filter (where p.is_active)       as active_user_count,
  count(p.id) filter (where p.role = 'superuser') as superuser_count
from public.quarries q
left join public.profiles p on p.quarry_id = q.id
group by q.id;

comment on view public.v_admin_quarry_overview is
  'Admin home screen data. Granted to service_role only; reached through the list-quarries Edge Function.';

revoke all on public.v_admin_quarry_overview from anon;
revoke all on public.v_admin_quarry_overview from authenticated;
grant select on public.v_admin_quarry_overview to service_role;


-- ── Terminate a user's sessions ─────────────────────────────────────────────
-- Deactivating an account has to end the sessions it already has, not just
-- block the next login. Three things happen when an admin deactivates someone,
-- and they cover different windows:
--
--   profiles.is_active = false  -> every query returns empty *immediately*,
--                                  because the RLS helpers re-read it live
--   ban the auth user           -> no new login, and refresh stops working
--   this function               -> existing refresh tokens are gone now,
--                                  rather than at the end of the access
--                                  token's 30 minutes
--
-- This is the one place anything here touches a GoTrue-internal table.
-- Deleting from auth.sessions is the only way to revoke a session by user id;
-- the admin API can only sign out a session given its JWT, which an admin
-- acting on someone else's account does not have. Called best-effort: if it
-- ever breaks against a future GoTrue schema, deactivation still works through
-- the other two mechanisms, and the caller reports how many sessions it killed.
create or replace function public.admin_revoke_user_sessions(p_user_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from auth.sessions s where s.user_id = p_user_id;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

comment on function public.admin_revoke_user_sessions(uuid) is
  'Deletes a user''s auth sessions. service_role only. The single place this schema touches GoTrue internals.';

revoke all on function public.admin_revoke_user_sessions(uuid) from public;
revoke all on function public.admin_revoke_user_sessions(uuid) from anon;
revoke all on function public.admin_revoke_user_sessions(uuid) from authenticated;
grant execute on function public.admin_revoke_user_sessions(uuid) to service_role;
