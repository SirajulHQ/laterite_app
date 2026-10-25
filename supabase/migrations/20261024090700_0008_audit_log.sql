-- ============================================================================
-- 0008 — Audit log
-- ----------------------------------------------------------------------------
-- Append-only record of every change to every domain table. Written by
-- SECURITY DEFINER triggers, so the app has no say in what gets logged and no
-- way to log something false: actor_id always comes from auth.uid(), never from
-- a column or a parameter the client controls.
--
-- Readable by a superuser, for their own quarry only. `user` and `admin` get
-- nothing: `user` fails the is_superuser() test, `admin` has no quarry_id so
-- the tenant comparison is never true.
--
-- Append-only is enforced three ways: no UPDATE or DELETE policy exists, and
-- 0006-style grants give `authenticated` nothing but SELECT. Not even a
-- superuser can edit or prune their own trail through the API.
-- ============================================================================

create type public.audit_action as enum (
  'insert',
  'update',
  'soft_delete',
  'restore'
);

create table public.audit_log (
  id         bigint generated always as identity primary key,
  quarry_id  uuid not null references public.quarries (id) on delete restrict,

  -- Null when the change came from an Edge Function running as the service
  -- role rather than from a signed-in user.
  actor_id   uuid references auth.users (id) on delete set null,

  -- Denormalised on purpose: the trail has to stay readable after a person is
  -- renamed or their profile is gone.
  actor_name text not null default '',

  action     public.audit_action not null,
  table_name text not null,
  record_id  uuid not null,
  old_data   jsonb,
  new_data   jsonb,
  created_at timestamptz not null default now()
);

comment on table public.audit_log is
  'Append-only change trail. Superuser-readable within their own quarry. Never contains passwords or tokens.';

create index audit_log_quarry_created_idx
  on public.audit_log (quarry_id, created_at desc);
create index audit_log_record_idx
  on public.audit_log (table_name, record_id);


-- ── Privileges ──────────────────────────────────────────────────────────────
revoke all on table public.audit_log from anon;
revoke all on table public.audit_log from authenticated;
grant select on table public.audit_log to authenticated;
grant all on table public.audit_log to service_role;

-- The identity sequence picks up Supabase's default grants too. Nothing but
-- the trigger (and the service role) ever inserts, so take them away.
revoke all on sequence public.audit_log_id_seq from anon;
revoke all on sequence public.audit_log_id_seq from authenticated;


-- ── RLS ─────────────────────────────────────────────────────────────────────
alter table public.audit_log enable row level security;

create policy "audit_log_select_superuser"
  on public.audit_log
  for select
  to authenticated
  using (
    quarry_id = (select private.current_quarry_id())
    and (select private.is_superuser())
  );

-- No INSERT policy: inserts only ever happen inside the SECURITY DEFINER
-- trigger below, which runs as the table owner and is not subject to policies.
-- No UPDATE or DELETE policy, for anyone. That is what append-only means here.


-- ── The trigger ─────────────────────────────────────────────────────────────
-- Fires AFTER, so only changes that actually committed are recorded.
--
-- The action is derived from the deleted_at transition rather than taken on
-- trust, which is what makes soft_delete and restore distinguishable from an
-- ordinary edit:
--     null      -> not null   soft_delete
--     not null  -> null       restore
--     otherwise               update
--
-- There is no DELETE trigger, because there is no hard delete to catch: DELETE
-- is revoked from anon and authenticated and no policy grants it. A DELETE run
-- straight against the database by a project owner would bypass this (and every
-- other) safeguard; that is what the backups in phase 5 are for.
create or replace function private.audit_row_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_action     public.audit_action;
  v_actor_id   uuid := (select auth.uid());
  v_actor_name text;
  v_old        jsonb;
  v_new        jsonb;
begin
  if tg_op = 'INSERT' then
    v_action := 'insert';
    v_new    := to_jsonb(new);
  else
    v_old := to_jsonb(old);
    v_new := to_jsonb(new);

    -- Skip no-op updates so the trail stays worth reading.
    if v_old = v_new then
      return null;
    end if;

    if old.deleted_at is null and new.deleted_at is not null then
      v_action := 'soft_delete';
    elsif old.deleted_at is not null and new.deleted_at is null then
      v_action := 'restore';
    else
      v_action := 'update';
    end if;
  end if;

  select p.name into v_actor_name
  from public.profiles p
  where p.id = v_actor_id;

  insert into public.audit_log (
    quarry_id, actor_id, actor_name, action, table_name, record_id, old_data, new_data
  )
  values (
    new.quarry_id,
    v_actor_id,
    coalesce(
      v_actor_name,
      case when v_actor_id is null then 'System' else 'Unknown' end
    ),
    v_action,
    tg_table_name,
    new.id,
    v_old,
    v_new
  );

  return null;
end;
$$;

comment on function private.audit_row_change() is
  'Audit trigger. actor_id is always auth.uid(); the client cannot influence it.';


-- Attached to all eight domain tables, in a loop so none can be forgotten.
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
    execute format(
      'create trigger %I after insert or update on public.%I
         for each row execute function private.audit_row_change()',
      t || '_audit', t
    );
  end loop;
end;
$$;
