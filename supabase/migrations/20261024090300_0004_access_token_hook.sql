-- ============================================================================
-- 0004 — Custom Access Token Hook
-- ----------------------------------------------------------------------------
-- Adds `user_role` and `quarry_id` to the access-token JWT, read from the
-- profiles table. This is the only place those two values enter the token.
-- They are never taken from user_metadata (the user can edit that) and never
-- from a request body.
--
-- The claims are used by:
--   * the Flutter app, for splash routing and for hiding write controls;
--   * the admin Edge Functions, to check `user_role = 'admin'` (phase 1.6).
-- They are NOT the basis of RLS. The policies in 0007 go through the helpers in
-- 0005, which re-read profiles live on every statement, so deactivating a user
-- or a quarry takes effect on their very next request instead of waiting out
-- the token's lifetime.
--
-- The hook never raises. If it did, a bad profile row could lock everyone out
-- of the project, including the admin. A user with no profile simply gets null
-- claims, which no policy will ever match. Deactivated accounts are stopped two
-- other ways: set-user-active bans the auth user (login fails at the Auth
-- layer), and the RLS helpers return null (every query comes back empty).
--
-- After applying this migration the hook must be switched on:
--   Hosted : Dashboard > Authentication > Hooks > Customize Access Token (JWT)
--            Claims  ->  select public.custom_access_token_hook
--   Local  : already wired in supabase/config.toml ([auth.hook.custom_access_token])
-- Until it is enabled the claims are absent. Data access still works (RLS does
-- not depend on the claims), but admin routing and the Edge Functions do not.
-- ============================================================================

create or replace function public.custom_access_token_hook(event jsonb)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_claims    jsonb;
  v_role      public.app_role;
  v_quarry_id uuid;
begin
  select p.role, p.quarry_id
    into v_role, v_quarry_id
  from public.profiles p
  where p.id = (event ->> 'user_id')::uuid;

  v_claims := coalesce(event -> 'claims', '{}'::jsonb);

  v_claims := jsonb_set(
    v_claims,
    '{user_role}',
    case when v_role is null then 'null'::jsonb else to_jsonb(v_role::text) end,
    true
  );

  v_claims := jsonb_set(
    v_claims,
    '{quarry_id}',
    case when v_quarry_id is null then 'null'::jsonb else to_jsonb(v_quarry_id::text) end,
    true
  );

  return jsonb_set(event, '{claims}', v_claims, true);
end;
$$;

comment on function public.custom_access_token_hook(jsonb) is
  'Supabase auth hook. Copies profiles.role and profiles.quarry_id into the JWT as user_role / quarry_id.';

-- Only the Auth service may run the hook, and nothing else may.
grant usage on schema public to supabase_auth_admin;
grant execute on function public.custom_access_token_hook(jsonb) to supabase_auth_admin;

revoke execute on function public.custom_access_token_hook(jsonb) from authenticated;
revoke execute on function public.custom_access_token_hook(jsonb) from anon;
revoke execute on function public.custom_access_token_hook(jsonb) from public;

-- The hook runs as supabase_auth_admin, so that role needs to read profiles.
-- Read only: the Auth service must never be able to change a role or a quarry.
grant select on table public.profiles to supabase_auth_admin;

-- RLS is switched on for profiles in 0007; this policy is what lets the hook
-- through once it is. Every other policy lives in 0007.
create policy "profiles_select_auth_admin"
  on public.profiles
  as permissive
  for select
  to supabase_auth_admin
  using (true);
