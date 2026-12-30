-- ============================================================================
-- 0057 — A user can belong to several quarries, with a role in each
-- ----------------------------------------------------------------------------
-- Until now profiles.quarry_id / profiles.role was the one quarry a user could
-- touch. Some people (an owner with two pits, an accountant shared between
-- them) need several. This migration:
--
--   * adds public.quarry_members (user, quarry, role). Every non-admin profile
--     is backfilled with its current quarry and role, so nobody loses access;
--   * keeps profiles.quarry_id / profiles.role as the user's "home" membership.
--     A trigger mirrors it into quarry_members, so code that only knows about
--     the profile (the create-user Edge Function, the JWT hook, older test
--     fixtures) keeps working unchanged;
--   * lets the app pick which membership a request acts in with an
--     `x-quarry-id` request header. PostgREST exposes request headers as
--     `request.headers`. private.current_quarry_id() and current_app_role()
--     now resolve "the requested quarry, or the home quarry if none was sent",
--     and only if the caller is a member of it. Every RLS policy, RPC and
--     report already goes through those two helpers, so they all follow the
--     selected quarry with no other change. A header naming a quarry the
--     caller is not a member of resolves to null: no access at all, and no
--     fallback to the home quarry;
--   * the quarries policy now shows every active quarry the caller belongs to
--     (the app's quarry switcher needs their names);
--   * the bill-images storage policies check membership of the quarry in the
--     object path directly, so they never depend on the header reaching the
--     Storage API;
--   * v_admin_quarry_overview counts members, admin_delete_quarry keeps people
--     who still belong to another quarry, and admin_set_user_quarries replaces
--     a user's memberships in one transaction.
--
-- Deactivation stays account-wide (profiles.is_active) and quarry-wide
-- (quarries.is_active). A membership has no active flag of its own.
-- ============================================================================


-- ── Table ───────────────────────────────────────────────────────────────────
create table public.quarry_members (
  user_id    uuid not null references public.profiles (id) on delete cascade,
  quarry_id  uuid not null references public.quarries (id) on delete cascade,
  role       public.app_role not null
               constraint quarry_members_role_ck check (role in ('superuser', 'user')),
  created_at timestamptz not null default now(),
  primary key (user_id, quarry_id)
);

comment on table public.quarry_members is
  'Which quarries a user belongs to and their role in each. The home membership '
  'mirrors profiles.quarry_id/role. No client writes; admin-managed through Edge Functions.';

create index quarry_members_quarry_id_idx on public.quarry_members (quarry_id);

insert into public.quarry_members (user_id, quarry_id, role, created_at)
select p.id, p.quarry_id, p.role, p.created_at
from public.profiles p
where p.role <> 'admin' and p.quarry_id is not null
on conflict (user_id, quarry_id) do nothing;

alter table public.quarry_members enable row level security;

-- Own memberships only. The app reads them to build the quarry switcher.
create policy "quarry_members_select_self"
  on public.quarry_members
  for select
  to authenticated
  using (user_id = (select auth.uid()));

revoke all on table public.quarry_members from anon;
revoke all on table public.quarry_members from authenticated;
grant select on table public.quarry_members to authenticated;
grant all on table public.quarry_members to service_role;


-- ── Home membership mirror ──────────────────────────────────────────────────
-- profiles.quarry_id/role is the home membership. Whenever it is written, the
-- matching quarry_members row is upserted, and moving the home quarry drops
-- the old home membership (it was the user's only quarry under the old model;
-- admin_set_user_quarries re-adds it straight afterwards when it is kept).
create function private.sync_home_membership()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.role = 'admin' or new.quarry_id is null then
    delete from public.quarry_members where user_id = new.id;
    return null;
  end if;

  if tg_op = 'UPDATE'
     and old.quarry_id is not null
     and old.quarry_id is distinct from new.quarry_id then
    delete from public.quarry_members
    where user_id = new.id and quarry_id = old.quarry_id;
  end if;

  insert into public.quarry_members (user_id, quarry_id, role)
  values (new.id, new.quarry_id, new.role)
  on conflict (user_id, quarry_id) do update set role = excluded.role;

  return null;
end;
$$;

revoke all on function private.sync_home_membership() from public;
revoke all on function private.sync_home_membership() from anon;
revoke all on function private.sync_home_membership() from authenticated;

create trigger profiles_sync_home_membership
  after insert or update of quarry_id, role on public.profiles
  for each row execute function private.sync_home_membership();


-- ── Helpers ─────────────────────────────────────────────────────────────────

-- The quarry the request asked to act in (x-quarry-id header), or null when
-- the header is missing or is not a uuid. Never trusted on its own: the
-- callers below only accept it if the caller is a member of that quarry.
create function private.requested_quarry_id()
returns uuid
language plpgsql
stable
set search_path = ''
as $$
declare
  v_headers text := nullif(current_setting('request.headers', true), '');
  v_id      text;
begin
  if v_headers is null then
    return null;
  end if;
  v_id := btrim(coalesce(v_headers::json ->> 'x-quarry-id', ''));
  if v_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return null;
  end if;
  return v_id::uuid;
exception
  when others then
    return null;
end;
$$;

-- Active quarries the caller belongs to. Reads profiles and quarry_members
-- only, so the quarries policy below can use it without recursing.
create function private.member_quarry_ids()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select m.quarry_id
  from public.quarry_members m
  join public.profiles p on p.id = m.user_id
  where p.id = (select auth.uid())
    and p.is_active;
$$;

-- The caller's role in one quarry, given as text (a storage folder name), or
-- null when the text is not a uuid, the caller is not a member, or the
-- account or quarry is deactivated.
create function private.member_role(p_quarry_id text)
returns public.app_role
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_quarry uuid;
begin
  if p_quarry_id is null
     or p_quarry_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return null;
  end if;
  v_quarry := p_quarry_id::uuid;

  return (
    select m.role
    from public.quarry_members m
    join public.profiles p on p.id = m.user_id
    join public.quarries q on q.id = m.quarry_id
    where m.user_id = (select auth.uid())
      and m.quarry_id = v_quarry
      and p.is_active
      and q.is_active
  );
end;
$$;

-- The caller's effective role, or null if the profile is deactivated, or the
-- selected quarry is deactivated or not one of theirs. An admin has no quarry
-- and is always 'admin' while active.
create or replace function private.current_app_role()
returns public.app_role
language sql
stable
security definer
set search_path = ''
as $$
  select case
           when p.role = 'admin' then p.role
           else (
             select m.role
             from public.quarry_members m
             join public.quarries q on q.id = m.quarry_id
             where m.user_id = p.id
               and m.quarry_id = coalesce(private.requested_quarry_id(), p.quarry_id)
               and q.is_active
           )
         end
  from public.profiles p
  where p.id = (select auth.uid())
    and p.is_active;
$$;

-- The tenant the caller may touch operational data in: the selected quarry
-- (header) or the home quarry, provided the caller is a member of it and both
-- the profile and the quarry are active. Null for an admin.
create or replace function private.current_quarry_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select m.quarry_id
  from public.profiles p
  join public.quarry_members m on m.user_id = p.id
  join public.quarries q on q.id = m.quarry_id
  where p.id = (select auth.uid())
    and p.role in ('superuser', 'user')
    and p.is_active
    and q.is_active
    and m.quarry_id = coalesce(private.requested_quarry_id(), p.quarry_id);
$$;

revoke all on function private.requested_quarry_id() from public;
revoke all on function private.member_quarry_ids() from public;
revoke all on function private.member_role(text) from public;
grant execute on function private.requested_quarry_id() to authenticated, service_role;
grant execute on function private.member_quarry_ids() to authenticated, service_role;
grant execute on function private.member_role(text) to authenticated, service_role;


-- ── quarries: every active quarry I belong to ───────────────────────────────
drop policy "quarries_select_own" on public.quarries;

create policy "quarries_select_member"
  on public.quarries
  for select
  to authenticated
  using (
    is_active
    and id in (select private.member_quarry_ids())
  );


-- ── Bill photos: membership of the quarry in the path ───────────────────────
drop policy "bill_images_select_member" on storage.objects;
drop policy "bill_images_insert_superuser" on storage.objects;
drop policy "bill_images_delete_superuser" on storage.objects;

create policy "bill_images_select_member"
  on storage.objects
  for select
  to authenticated
  using (
    bucket_id = 'bill-images'
    and private.member_role((storage.foldername(name))[1]) is not null
  );

create policy "bill_images_insert_superuser"
  on storage.objects
  for insert
  to authenticated
  with check (
    bucket_id = 'bill-images'
    and private.member_role((storage.foldername(name))[1]) = 'superuser'
  );

create policy "bill_images_delete_superuser"
  on storage.objects
  for delete
  to authenticated
  using (
    bucket_id = 'bill-images'
    and private.member_role((storage.foldername(name))[1]) = 'superuser'
  );


-- ── Admin overview: count members, not home profiles ────────────────────────
-- Same columns in the same order as 0054.
create or replace view public.v_admin_quarry_overview
with (security_invoker = true) as
select
  q.id,
  q.name,
  q.address,
  q.phone,
  q.challan_prefix,
  q.is_active,
  q.created_at,
  count(p.id) as user_count,
  count(p.id) filter (where p.is_active) as active_user_count,
  count(p.id) filter (where m.role = 'superuser') as superuser_count,
  q.gstin,
  (
    select count(*)
    from public.audit_log a
    where a.quarry_id = q.id
      and a.created_at >= (date_trunc('day', now() at time zone private.app_timezone())
                           at time zone private.app_timezone())
  ) as today_log_count,
  (
    select coalesce(sum(l.total_amount), 0)
    from public.loads l
    where l.quarry_id = q.id
      and l.deleted_at is null
      and l.loaded_at >= (date_trunc('day', now() at time zone private.app_timezone())
                          at time zone private.app_timezone())
  ) as today_sales,
  q.owner_name,
  (
    select coalesce(sum(l.total_amount), 0)
    from public.loads l
    where l.quarry_id = q.id
      and l.deleted_at is null
      and l.loaded_at >= (date_trunc('month', now() at time zone private.app_timezone())
                          at time zone private.app_timezone())
  ) as month_sales,
  (
    select count(*)
    from public.loads l
    where l.quarry_id = q.id
      and l.deleted_at is null
      and l.loaded_at >= (date_trunc('month', now() at time zone private.app_timezone())
                          at time zone private.app_timezone())
  ) as month_load_count,
  (
    select coalesce(sum(e.amount), 0)
    from public.expenses e
    where e.quarry_id = q.id
      and e.deleted_at is null
      and e.spent_at >= (date_trunc('month', now() at time zone private.app_timezone())
                         at time zone private.app_timezone())
  ) as month_expenses,
  (
    select coalesce(array_agg(s.category order by s.total desc), '{}')
    from (
      select e.category::text as category, sum(e.amount) as total
      from public.expenses e
      where e.quarry_id = q.id
        and e.deleted_at is null
        and e.spent_at >= (date_trunc('month', now() at time zone private.app_timezone())
                           at time zone private.app_timezone())
      group by e.category
      order by sum(e.amount) desc
      limit 3
    ) s
  ) as month_expense_categories
from public.quarries q
left join public.quarry_members m on m.quarry_id = q.id
left join public.profiles p on p.id = m.user_id
group by q.id;

revoke all on public.v_admin_quarry_overview from anon;
revoke all on public.v_admin_quarry_overview from authenticated;
grant select on public.v_admin_quarry_overview to service_role;


-- ── Deleting a quarry keeps people who belong elsewhere ─────────────────────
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

  -- People whose only quarry this is: deleting the auth user removes the
  -- profile (cascade), every session and every identity.
  delete from auth.users u
  using public.profiles p
  where p.id = u.id
    and p.role <> 'admin'
    and (
      p.quarry_id = p_quarry_id
      or exists (select 1 from public.quarry_members m
                 where m.user_id = p.id and m.quarry_id = p_quarry_id)
    )
    and not exists (select 1 from public.quarry_members m
                    where m.user_id = p.id and m.quarry_id <> p_quarry_id);
  get diagnostics v_n = row_count; v_counts := v_counts || jsonb_build_object('users', v_n);

  -- People who also belong to another quarry keep their account; a home
  -- quarry pointing here moves to their oldest other membership.
  -- (Everyone still homed here has another membership: the rest were
  -- deleted just above.)
  update public.profiles p
     set (quarry_id, role) = (
       select m.quarry_id, m.role
       from public.quarry_members m
       where m.user_id = p.id and m.quarry_id <> p_quarry_id
       order by m.created_at, m.quarry_id
       limit 1
     )
   where p.quarry_id = p_quarry_id;
  get diagnostics v_n = row_count; v_counts := v_counts || jsonb_build_object('reassigned_users', v_n);

  -- Remaining memberships here go with the quarry (on delete cascade).
  delete from public.quarries where id = p_quarry_id;

  return v_counts;
end;
$$;

comment on function public.admin_delete_quarry(uuid) is
  'Deletes a quarry, all of its data and its audit trail in one transaction. Accounts that belong only to it are deleted; '
  'members of other quarries are kept and re-homed. service_role only; reached through delete-quarry.';

revoke all on function public.admin_delete_quarry(uuid) from public;
revoke all on function public.admin_delete_quarry(uuid) from anon;
revoke all on function public.admin_delete_quarry(uuid) from authenticated;
grant execute on function public.admin_delete_quarry(uuid) to service_role;


-- ── Replace a user's memberships ────────────────────────────────────────────
-- p_memberships: [{"quarry_id": "<uuid>", "role": "superuser" | "user"}, ...]
-- The home quarry stays where it is if it is still in the list, otherwise it
-- moves to the first entry. One transaction: all or nothing.
create function public.admin_set_user_quarries(p_user_id uuid, p_memberships jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile   public.profiles%rowtype;
  v_ids       uuid[];
  v_found     integer;
  v_home      uuid;
  v_home_role public.app_role;
begin
  select * into v_profile from public.profiles where id = p_user_id for update;
  if not found then
    raise exception 'That user no longer exists' using errcode = 'P0002';
  end if;
  if v_profile.role = 'admin' then
    raise exception 'An admin is not assigned to quarries' using errcode = '22023';
  end if;

  if p_memberships is null
     or jsonb_typeof(p_memberships) <> 'array'
     or jsonb_array_length(p_memberships) = 0 then
    raise exception 'Choose at least one quarry' using errcode = '22023';
  end if;
  if jsonb_array_length(p_memberships) > 100 then
    raise exception 'Too many quarries' using errcode = '22023';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_memberships) e
    where jsonb_typeof(e) <> 'object'
       or coalesce(e ->> 'quarry_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       or coalesce(e ->> 'role', '') not in ('superuser', 'user')
  ) then
    raise exception 'Each quarry needs a valid id and a role of superuser or user'
      using errcode = '22023';
  end if;

  select array_agg((e ->> 'quarry_id')::uuid order by o)
    into v_ids
  from jsonb_array_elements(p_memberships) with ordinality as t(e, o);

  if cardinality(v_ids) <> (select count(distinct x) from unnest(v_ids) x) then
    raise exception 'A quarry is listed twice' using errcode = '22023';
  end if;

  -- Hold the quarries so none is deleted half-way through.
  perform 1 from public.quarries where id = any (v_ids) for share;
  select count(*) into v_found from public.quarries where id = any (v_ids);
  if v_found <> cardinality(v_ids) then
    raise exception 'One of those quarries no longer exists' using errcode = 'P0002';
  end if;

  select (e ->> 'quarry_id')::uuid, (e ->> 'role')::public.app_role
    into v_home, v_home_role
  from jsonb_array_elements(p_memberships) with ordinality as t(e, o)
  order by ((e ->> 'quarry_id')::uuid = v_profile.quarry_id) desc, o
  limit 1;

  update public.profiles
     set quarry_id = v_home,
         role      = v_home_role
   where id = p_user_id;

  delete from public.quarry_members
   where user_id = p_user_id
     and quarry_id <> all (v_ids);

  insert into public.quarry_members (user_id, quarry_id, role)
  select p_user_id, (e ->> 'quarry_id')::uuid, (e ->> 'role')::public.app_role
  from jsonb_array_elements(p_memberships) e
  on conflict (user_id, quarry_id) do update set role = excluded.role;

  return jsonb_build_object(
    'home_quarry_id', v_home,
    'home_role', v_home_role,
    'quarry_count', cardinality(v_ids)
  );
end;
$$;

comment on function public.admin_set_user_quarries(uuid, jsonb) is
  'Replaces a user''s quarry memberships and roles in one transaction. service_role only; reached through create-user and update-user.';

revoke all on function public.admin_set_user_quarries(uuid, jsonb) from public;
revoke all on function public.admin_set_user_quarries(uuid, jsonb) from anon;
revoke all on function public.admin_set_user_quarries(uuid, jsonb) from authenticated;
grant execute on function public.admin_set_user_quarries(uuid, jsonb) to service_role;
