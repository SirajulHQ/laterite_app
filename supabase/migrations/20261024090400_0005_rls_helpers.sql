-- ============================================================================
-- 0005 — RLS helper functions (private schema)
-- ----------------------------------------------------------------------------
-- Every policy in 0007 is expressed through these. Three properties matter:
--
-- 1. They read profiles and quarries LIVE, not the JWT. Deactivating a user or
--    a quarry therefore bites on the next statement, rather than whenever the
--    access token happens to expire. A stale-but-valid token buys an attacker
--    nothing.
-- 2. They are SECURITY DEFINER (owner: postgres) so they can see profiles
--    regardless of that table's own policies, and STABLE so Postgres evaluates
--    them once per statement when a policy wraps them in `(select ...)`.
-- 3. They live in `private`, which is not in Supabase's exposed schema list, so
--    they cannot be called as RPCs from the app. `authenticated` is granted
--    EXECUTE only because policy evaluation runs as the calling role.
--
-- Note the split between profile_quarry_id() and current_quarry_id():
-- the first touches only profiles and is what the quarries policy uses, so a
-- policy on quarries can never recurse into a helper that reads quarries.
-- ============================================================================

-- Quarry on the caller's profile, with no quarry-level check. profiles only.
-- Returns null for an admin (no quarry) and for a deactivated profile.
create or replace function private.profile_quarry_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select p.quarry_id
  from public.profiles p
  where p.id = (select auth.uid())
    and p.is_active;
$$;

-- The caller's effective role, or null if the profile is deactivated or the
-- quarry is deactivated. Null means "no access to anything".
--
-- Named current_app_role() rather than current_role(): CURRENT_ROLE is a
-- reserved word in Postgres. A schema-qualified private.current_role() does
-- parse, but any unqualified use would fail in a confusing way, so the clash is
-- avoided outright.
create or replace function private.current_app_role()
returns public.app_role
language sql
stable
security definer
set search_path = ''
as $$
  select p.role
  from public.profiles p
  left join public.quarries q on q.id = p.quarry_id
  where p.id = (select auth.uid())
    and p.is_active
    and (p.quarry_id is null or q.is_active);
$$;

-- The tenant the caller may touch operational data in.
-- Null for an admin, for a deactivated profile, and for a deactivated quarry —
-- which is exactly why an admin ends up with zero rows on every domain table.
create or replace function private.current_quarry_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select p.quarry_id
  from public.profiles p
  join public.quarries q on q.id = p.quarry_id
  where p.id = (select auth.uid())
    and p.role in ('superuser', 'user')
    and p.is_active
    and q.is_active;
$$;

create or replace function private.is_active_user()
returns boolean
language sql
stable
set search_path = ''
as $$
  select private.current_app_role() is not null;
$$;

create or replace function private.is_superuser()
returns boolean
language sql
stable
set search_path = ''
as $$
  select coalesce(private.current_app_role() = 'superuser', false);
$$;

create or replace function private.is_admin()
returns boolean
language sql
stable
set search_path = ''
as $$
  select coalesce(private.current_app_role() = 'admin', false);
$$;

-- Read gate: the row belongs to the caller's (active) quarry.
-- True for superuser and user alike; never true for an admin.
create or replace function private.can_read_quarry(p_quarry_id uuid)
returns boolean
language sql
stable
set search_path = ''
as $$
  select p_quarry_id is not null
     and p_quarry_id = private.current_quarry_id();
$$;

-- Write gate: same quarry AND role = superuser.
create or replace function private.can_write_quarry(p_quarry_id uuid)
returns boolean
language sql
stable
set search_path = ''
as $$
  select coalesce(
    p_quarry_id is not null
      and p_quarry_id = private.current_quarry_id()
      and private.is_superuser(),
    false
  );
$$;

-- How far back the "Recently deleted" screen reaches. One definition, used by
-- every soft-delete read policy in 0007.
create or replace function private.deleted_retention_days()
returns integer
language sql
immutable
set search_path = ''
as $$
  select 30;
$$;


-- ── Who may call these ──────────────────────────────────────────────────────
-- Schema USAGE is already withheld from public in 0001; revoking EXECUTE too,
-- because new functions are granted to PUBLIC by default.
revoke all on all functions in schema private from public;

grant execute on all functions in schema private to authenticated;
grant execute on all functions in schema private to service_role;

-- anon is never granted anything. An unauthenticated caller has no profile row,
-- so even if it could call these it would get null back.
