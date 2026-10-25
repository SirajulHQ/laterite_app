-- ============================================================================
-- 0015 — Recently deleted becomes an explicit read, not an extra policy
-- ----------------------------------------------------------------------------
-- 0007 gave each domain table two SELECT policies: one for live rows, and a
-- superuser-only one for rows deleted in the last 30 days. That was wrong, and
-- the security suite caught it.
--
-- Permissive RLS policies are OR-ed together. So for a superuser — and only for
-- a superuser — a plain `select * from loads` returned soft-deleted rows along
-- with live ones. Deleted loads showed up in lists. The dashboard and report
-- views were fine, because they spell out `deleted_at is null` themselves, but
-- every raw table read was wrong, and worse, wrong *inconsistently*: a `user`
-- saw the correct thing and the owner did not.
--
-- The fix could have been "add deleted_at=is.null to every query in the app".
-- That is the kind of rule that holds until the first screen someone forgets,
-- and the failure is silent — a deleted load quietly back in a list, counted in
-- a total the owner reads out to a driver. The default has to be safe.
--
-- So: the per-table SELECT policy is now unconditionally live-rows-only, for
-- everyone, and there is no way to see a deleted row through the tables at all.
-- Reading them requires calling a different thing on purpose — recently_deleted()
-- below, which sits in the same privileged category as the soft_delete_* and
-- restore_* RPCs and is gated the same way.
-- ============================================================================

-- ── Remove the OR-ed policy ─────────────────────────────────────────────────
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
      'drop policy if exists %I on public.%I',
      t || '_select_recently_deleted', t
    );
  end loop;
end;
$$;

-- What remains on each of the eight tables:
--   <t>_select_live        deleted_at is null and quarry_id = current_quarry_id()
--   <t>_insert_superuser
--   <t>_update_superuser
-- and still no DELETE policy, for anyone.


-- ── The Recently deleted screen ─────────────────────────────────────────────
-- One call returns everything the screen needs, across all eight entities,
-- newest first. `entity` is the suffix of the matching restore function, so the
-- UI can go straight from a row to restore_<entity>(record_id) without a lookup
-- table of its own.
--
-- SECURITY DEFINER for the same reason the restore RPCs are: the rows it
-- returns are invisible to the caller's own privileges by design. Fenced
-- identically — require_superuser() before anything is read, every branch
-- filtered on the caller's quarry, search_path empty, EXECUTE revoked from
-- public and anon.
--
-- deleted_by_name is resolved here rather than in the app, because profiles
-- only ever exposes the caller's own row, so the client cannot turn a
-- deleted_by uuid into a person.
create or replace function public.recently_deleted()
returns table (
  entity          text,
  tbl             text,
  record_id       uuid,
  label           text,
  detail          text,
  deleted_at      timestamptz,
  deleted_by      uuid,
  deleted_by_name text
)
language plpgsql
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_quarry uuid := private.require_superuser();
  v_cutoff timestamptz :=
    now() - make_interval(days => private.deleted_retention_days());
begin
  return query
    select 'product'::text, 'products'::text, x.id,
           x.name::text,
           (x.unit::text || ' @ ' || x.default_rate::text),
           x.deleted_at, x.deleted_by, who.name::text
    from public.products x
    left join public.profiles who on who.id = x.deleted_by
    where x.quarry_id = v_quarry and x.deleted_at is not null and x.deleted_at > v_cutoff

  union all
    select 'customer'::text, 'customers'::text, x.id,
           x.name::text,
           nullif(x.phone, '')::text,
           x.deleted_at, x.deleted_by, who.name::text
    from public.customers x
    left join public.profiles who on who.id = x.deleted_by
    where x.quarry_id = v_quarry and x.deleted_at is not null and x.deleted_at > v_cutoff

  union all
    select 'truck'::text, 'trucks'::text, x.id,
           x.number::text,
           nullif(x.driver_name, '')::text,
           x.deleted_at, x.deleted_by, who.name::text
    from public.trucks x
    left join public.profiles who on who.id = x.deleted_by
    where x.quarry_id = v_quarry and x.deleted_at is not null and x.deleted_at > v_cutoff

  union all
    select 'labour'::text, 'labour'::text, x.id,
           x.name::text,
           nullif(x.phone, '')::text,
           x.deleted_at, x.deleted_by, who.name::text
    from public.labour x
    left join public.profiles who on who.id = x.deleted_by
    where x.quarry_id = v_quarry and x.deleted_at is not null and x.deleted_at > v_cutoff

  union all
    select 'load'::text, 'loads'::text, x.id,
           x.challan_number::text,
           (coalesce(c.name, 'Customer') || ' · ' || x.total_amount::text),
           x.deleted_at, x.deleted_by, who.name::text
    from public.loads x
    left join public.customers c on c.quarry_id = x.quarry_id and c.id = x.customer_id
    left join public.profiles who on who.id = x.deleted_by
    where x.quarry_id = v_quarry and x.deleted_at is not null and x.deleted_at > v_cutoff

  union all
    select 'payment'::text, 'payments'::text, x.id,
           x.amount::text,
           (coalesce(c.name, 'Customer') || ' · ' || x.method::text),
           x.deleted_at, x.deleted_by, who.name::text
    from public.payments x
    left join public.customers c on c.quarry_id = x.quarry_id and c.id = x.customer_id
    left join public.profiles who on who.id = x.deleted_by
    where x.quarry_id = v_quarry and x.deleted_at is not null and x.deleted_at > v_cutoff

  union all
    select 'expense'::text, 'expenses'::text, x.id,
           coalesce(nullif(x.title, ''), x.category::text),
           (x.category::text || ' · ' || x.amount::text),
           x.deleted_at, x.deleted_by, who.name::text
    from public.expenses x
    left join public.profiles who on who.id = x.deleted_by
    where x.quarry_id = v_quarry and x.deleted_at is not null and x.deleted_at > v_cutoff

  union all
    select 'salary_payment'::text, 'salary_payments'::text, x.id,
           coalesce(l.name, 'Labour')::text,
           x.amount::text,
           x.deleted_at, x.deleted_by, who.name::text
    from public.salary_payments x
    left join public.labour l on l.quarry_id = x.quarry_id and l.id = x.labour_id
    left join public.profiles who on who.id = x.deleted_by
    where x.quarry_id = v_quarry and x.deleted_at is not null and x.deleted_at > v_cutoff

  order by 6 desc;
end;
$$;

comment on function public.recently_deleted() is
  'Superuser-only. Rows soft-deleted in the caller''s quarry within the retention window, across all eight entities. `entity` matches the restore_<entity> function name.';

revoke all on function public.recently_deleted() from public;
revoke all on function public.recently_deleted() from anon;
grant execute on function public.recently_deleted() to authenticated;
