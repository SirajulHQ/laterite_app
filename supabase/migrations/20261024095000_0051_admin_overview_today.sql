-- 0051 — Today's log count and sales per quarry on the admin overview
--
-- The admin console shows each quarry's sales for today and a platform-wide
-- "Today's Logs" count: the audit events (inserts, edits, deletes, restores)
-- that the Activity Log lists. Both are computed here, in the one view the
-- list-quarries Edge Function already reads, so the admin still has no direct
-- access to any tenant table (the audit_log RLS policy stays superuser-only).
--
--   * "Today" is the calendar day in private.app_timezone() (Asia/Kolkata).
--   * today_sales counts only live loads (deleted_at is null).
--   * Correlated subqueries, not joins, so the profile counts above are not
--     multiplied by the number of loads.
--   * New columns are appended last: CREATE OR REPLACE VIEW cannot reorder.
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
  count(p.id) filter (where p.role = 'superuser') as superuser_count,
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
  ) as today_sales
from public.quarries q
left join public.profiles p on p.quarry_id = q.id
group by q.id;

comment on view public.v_admin_quarry_overview is
  'Admin home screen data. Granted to service_role only; reached through the list-quarries Edge Function.';

revoke all on public.v_admin_quarry_overview from anon;
revoke all on public.v_admin_quarry_overview from authenticated;
grant select on public.v_admin_quarry_overview to service_role;
