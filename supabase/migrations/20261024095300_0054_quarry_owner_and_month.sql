-- 0054 — Quarry owner name and this month's figures for the admin screens
--
--   * quarries.owner_name: the business owner shown on the quarry page
--     ("Owner: Faisal A."). Display only; it is not an account.
--   * v_admin_quarry_overview gains, for the current IST month:
--       month_sales              live loads' total_amount
--       month_load_count         live loads
--       month_expenses           live expenses' amount
--       month_expense_categories the three biggest expense categories, largest
--                                first (the "Fuel, blasting, wages" caption)
--     and owner_name. New columns are appended last: CREATE OR REPLACE VIEW
--     cannot reorder. Still service_role only, read through list-quarries.

alter table public.quarries
  add column owner_name text not null default ''
    check (length(owner_name) <= 120);

comment on column public.quarries.owner_name is
  'Business owner shown on the admin quarry page. Display only.';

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
left join public.profiles p on p.quarry_id = q.id
group by q.id;

comment on view public.v_admin_quarry_overview is
  'Admin home screen data. Granted to service_role only; reached through the list-quarries Edge Function.';

revoke all on public.v_admin_quarry_overview from anon;
revoke all on public.v_admin_quarry_overview from authenticated;
grant select on public.v_admin_quarry_overview to service_role;
