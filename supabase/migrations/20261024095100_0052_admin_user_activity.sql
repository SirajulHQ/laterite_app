-- 0052 — Per-user activity for the admin Users screens
--
-- The admin user detail shows how many loads and expenses each person entered
-- this month. That count comes from the audit trail (an insert on loads or
-- expenses, attributed to auth.uid() by the trigger, so it cannot be faked by
-- the client). Admins have no direct audit_log access (its RLS policy is
-- superuser-only), so this is read by the list-users Edge Function with the
-- service role, exactly like v_admin_quarry_overview.
--
-- [p_from, p_to) is a half-open window of instants; the function caller
-- passes the IST month boundaries.

create index if not exists audit_log_created_idx
  on public.audit_log (created_at);

create or replace function public.admin_user_activity(
  p_from timestamptz,
  p_to   timestamptz
)
returns table (actor_id uuid, entry_count bigint)
language sql
stable
security invoker
set search_path = ''
as $$
  select a.actor_id, count(*) as entry_count
  from public.audit_log a
  where a.action = 'insert'
    and a.table_name in ('loads', 'expenses')
    and a.actor_id is not null
    and a.created_at >= p_from
    and a.created_at <  p_to
  group by a.actor_id;
$$;

comment on function public.admin_user_activity(timestamptz, timestamptz) is
  'Loads + expenses entered per user in a window. service_role only; reached through the list-users Edge Function.';

revoke all on function public.admin_user_activity(timestamptz, timestamptz) from public;
revoke all on function public.admin_user_activity(timestamptz, timestamptz) from anon;
revoke all on function public.admin_user_activity(timestamptz, timestamptz) from authenticated;
grant execute on function public.admin_user_activity(timestamptz, timestamptz) to service_role;
