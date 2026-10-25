-- ============================================================================
-- 0009 — Challan numbering
-- ----------------------------------------------------------------------------
-- Challan numbers look like `LQ-2026-0042`: the quarry's prefix, the year, and
-- a per-quarry, per-year sequence padded to four digits. Same shape the app
-- produced offline.
--
-- The sequence lives in quarry_counters, which has no grants and no policies,
-- so the only way to get a number is through the SECURITY DEFINER function
-- below. A BEFORE INSERT trigger on loads then *always* overwrites whatever
-- challan_number the client sent. Put together, a superuser cannot mint their
-- own number even though they can insert loads directly, and the counter can
-- never be read or edited from the API.
--
-- Concurrency: the INSERT ... ON CONFLICT DO UPDATE ... RETURNING is a single
-- statement. The first writer for a (quarry, year) inserts; everyone else
-- conflicts, blocks on that row's lock, and increments once the first commits.
-- Two simultaneous loads therefore get n and n+1, never the same number. The
-- unique constraint on (quarry_id, challan_number) is the backstop.
--
-- Restoring a dump: this trigger would renumber every load on the way back in.
-- Restores must run with `set session_replication_role = replica;` which
-- disables normal triggers for the session. docs/restore.md spells this out.
-- ============================================================================

-- One definition of "local time" for the whole schema. Kerala is IST, and the
-- difference matters: a load entered at 00:30 IST on 1 January is still
-- 18:00 UTC on 31 December, so bucketing by UTC would file it under the wrong
-- year (and the wrong day on every dashboard).
create or replace function private.app_timezone()
returns text
language sql
immutable
set search_path = ''
as $$
  select 'Asia/Kolkata';
$$;


create or replace function private.next_challan_number(p_quarry_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_prefix text;
  v_year   integer;
  v_seq    integer;
begin
  select q.challan_prefix
    into v_prefix
  from public.quarries q
  where q.id = p_quarry_id
    and q.is_active;

  if v_prefix is null then
    raise exception 'Quarry % is not available', p_quarry_id
      using errcode = 'P0002';
  end if;

  -- Issued against today's date in local time, matching the app's previous
  -- DateTime.now().year. Backdating loaded_at does not move the number into an
  -- earlier year's sequence.
  v_year := extract(year from (now() at time zone private.app_timezone()))::integer;

  insert into public.quarry_counters as qc (quarry_id, year, last_number)
  values (p_quarry_id, v_year, 1)
  on conflict (quarry_id, year)
    do update set last_number = qc.last_number + 1
  returning qc.last_number into v_seq;

  return v_prefix || '-' || v_year::text || '-' || lpad(v_seq::text, 4, '0');
end;
$$;

comment on function private.next_challan_number(uuid) is
  'Atomically allocates the next challan number for a quarry. Numbers are never reused, including after a soft delete.';


create or replace function private.assign_challan_number()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Unconditional. Anything the client sent in this column is discarded.
  new.challan_number := private.next_challan_number(new.quarry_id);
  return new;
end;
$$;

create trigger loads_assign_challan_number
  before insert on public.loads
  for each row execute function private.assign_challan_number();


-- Only ever called by the trigger. Nothing should be able to burn numbers by
-- calling it in a loop.
revoke all on function private.next_challan_number(uuid) from public;
revoke all on function private.next_challan_number(uuid) from anon;
revoke all on function private.next_challan_number(uuid) from authenticated;

revoke all on function private.app_timezone() from public;
grant execute on function private.app_timezone() to authenticated;
grant execute on function private.app_timezone() to service_role;


-- Called by the create-quarry Edge Function so a brand new quarry starts with a
-- counter row and its first load does not race on an INSERT. The upsert above
-- copes either way; this is belt and braces.
--
-- It lives in `public` rather than `private` only because PostgREST can only
-- reach the exposed schemas, and an Edge Function has no other way in. Access
-- is service_role only: anon, authenticated and PUBLIC are all revoked, so the
-- app cannot call it even though it sits in an exposed schema.
--
-- Keeping the "which year is it in IST" rule here rather than in TypeScript
-- means there is one definition of it, shared with next_challan_number above.
create or replace function public.ensure_quarry_counter(p_quarry_id uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.quarry_counters (quarry_id, year, last_number)
  values (
    p_quarry_id,
    extract(year from (now() at time zone private.app_timezone()))::integer,
    0
  )
  on conflict (quarry_id, year) do nothing;
$$;

revoke all on function public.ensure_quarry_counter(uuid) from public;
revoke all on function public.ensure_quarry_counter(uuid) from anon;
revoke all on function public.ensure_quarry_counter(uuid) from authenticated;
grant execute on function public.ensure_quarry_counter(uuid) to service_role;
