-- ============================================================================
-- 0007 — Row Level Security
-- ----------------------------------------------------------------------------
-- RLS is enabled on every table in `public`. Tables with no policy at all
-- (quarry_counters) are therefore unreachable for anon and authenticated.
--
-- Policies are written as `quarry_id = (select private.current_quarry_id())`
-- rather than `private.can_read_quarry(quarry_id)` on purpose. The helper takes
-- no arguments, so wrapping it in a subselect lets Postgres evaluate it once
-- per statement as an InitPlan and then compare the result against the indexed
-- quarry_id column. Passing the column into a helper would call the function
-- once per row and defeat the index. The can_read_quarry / can_write_quarry
-- helpers stay for the RPCs in phase 1.4, where they run once per call.
--
-- How each role lands:
--   admin     -> current_quarry_id() is null, and `quarry_id = null` is never
--                true, so an admin reads and writes nothing on any domain
--                table. There is no admin policy to find because there is none
--                to write.
--   superuser -> reads live rows of its own quarry, plus its own quarry's
--                recently-deleted rows; inserts and updates live rows there.
--   user      -> reads live rows of its own quarry. Nothing else. No insert, no
--                update, no sight of deleted rows.
--   anon      -> no grants (0006) and no policy names it. Nothing.
--
-- Deactivation is immediate for both a user and a whole quarry, because
-- current_quarry_id() joins profiles to quarries and checks is_active on both
-- every time it runs.
-- ============================================================================


-- ── quarries ────────────────────────────────────────────────────────────────
-- A user sees exactly one quarry: their own, and only while it is active.
-- No client writes. Admin reads the full list through the list-quarries Edge
-- Function, which uses the service role.
alter table public.quarries enable row level security;

create policy "quarries_select_own"
  on public.quarries
  for select
  to authenticated
  using (
    is_active
    and id = (select private.profile_quarry_id())
  );


-- ── profiles ────────────────────────────────────────────────────────────────
-- Own row only. A superuser cannot enumerate their quarry's staff from the app;
-- that is admin territory, through Edge Functions.
--
-- This policy deliberately omits any is_active check. The app needs to be able
-- to read its own profile and discover `is_active = false`, so it can say
-- "your account has been disabled" and log the session out, instead of showing
-- empty lists with no explanation.
--
-- No INSERT, UPDATE or DELETE policy exists: role and quarry can only ever be
-- changed by an Edge Function. That is what makes privilege escalation from the
-- client impossible.
--
-- (The supabase_auth_admin read policy for the access-token hook is in 0004.)
alter table public.profiles enable row level security;

create policy "profiles_select_self"
  on public.profiles
  for select
  to authenticated
  using (id = (select auth.uid()));


-- ── quarry_counters ─────────────────────────────────────────────────────────
-- RLS on, no policies, no grants. Unreachable from the API by construction.
-- Only the SECURITY DEFINER create_load RPC touches it.
alter table public.quarry_counters enable row level security;


-- ── Domain tables ───────────────────────────────────────────────────────────
-- Generated in a loop so all eight tables are provably identical. The template
-- for a table X is:
--
--   alter table public.X enable row level security;
--
--   -- read: live rows in my quarry            (superuser + user)
--   create policy "X_select_live" on public.X
--     for select to authenticated
--     using (deleted_at is null
--            and quarry_id = (select private.current_quarry_id()));
--
--   -- read: recently deleted rows in my quarry  (superuser only)
--   create policy "X_select_recently_deleted" on public.X
--     for select to authenticated
--     using (deleted_at is not null
--            and deleted_at > now() - make_interval(days => private.deleted_retention_days())
--            and quarry_id = (select private.current_quarry_id())
--            and (select private.is_superuser()));
--
--   -- write: my quarry, superuser, live rows only
--   create policy "X_insert_superuser" on public.X
--     for insert to authenticated
--     with check (quarry_id = (select private.current_quarry_id())
--                 and (select private.is_superuser())
--                 and deleted_at is null and deleted_by is null);
--
--   create policy "X_update_superuser" on public.X
--     for update to authenticated
--     using (deleted_at is null
--            and quarry_id = (select private.current_quarry_id())
--            and (select private.is_superuser()))
--     with check (deleted_at is null and deleted_by is null
--                 and quarry_id = (select private.current_quarry_id())
--                 and (select private.is_superuser()));
--
--   -- no DELETE policy, on any table, for any role
--
-- Two details in the UPDATE policy carry weight. USING requires
-- `deleted_at is null`, so a deleted row cannot be edited at all. WITH CHECK
-- requires the row to still be live afterwards, so a direct UPDATE can neither
-- soft-delete a row nor resurrect one. Combined with the column grants in 0006
-- that leave deleted_at out entirely, that is two independent reasons the
-- client cannot fake a delete or a restore.
do $$
declare
  t text;
  tables text[] := array[
    'products',
    'customers',
    'trucks',
    'labour',
    'loads',
    'payments',
    'expenses',
    'salary_payments'
  ];
begin
  foreach t in array tables loop
    execute format('alter table public.%I enable row level security', t);

    execute format($f$
      create policy %I on public.%I
        for select
        to authenticated
        using (
          deleted_at is null
          and quarry_id = (select private.current_quarry_id())
        )
    $f$, t || '_select_live', t);

    execute format($f$
      create policy %I on public.%I
        for select
        to authenticated
        using (
          deleted_at is not null
          and deleted_at > now() - make_interval(days => private.deleted_retention_days())
          and quarry_id = (select private.current_quarry_id())
          and (select private.is_superuser())
        )
    $f$, t || '_select_recently_deleted', t);

    execute format($f$
      create policy %I on public.%I
        for insert
        to authenticated
        with check (
          quarry_id = (select private.current_quarry_id())
          and (select private.is_superuser())
          and deleted_at is null
          and deleted_by is null
        )
    $f$, t || '_insert_superuser', t);

    execute format($f$
      create policy %I on public.%I
        for update
        to authenticated
        using (
          deleted_at is null
          and quarry_id = (select private.current_quarry_id())
          and (select private.is_superuser())
        )
        with check (
          deleted_at is null
          and deleted_by is null
          and quarry_id = (select private.current_quarry_id())
          and (select private.is_superuser())
        )
    $f$, t || '_update_superuser', t);
  end loop;
end;
$$;
