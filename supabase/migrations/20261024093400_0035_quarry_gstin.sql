-- 0035 — Quarry GSTIN for tenant-correct challans
alter table public.quarries
  add column gstin text not null default '';

alter table public.quarries
  add constraint quarries_gstin_ck
  check (gstin = '' or gstin ~ '^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$');

comment on column public.quarries.gstin is
  'Optional 15-character Indian GSTIN printed on this quarry''s challans.';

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
  q.gstin
from public.quarries q
left join public.profiles p on p.quarry_id = q.id
group by q.id;

comment on view public.v_admin_quarry_overview is
  'Admin home screen data. Granted to service_role only; reached through the list-quarries Edge Function.';

revoke all on public.v_admin_quarry_overview from anon;
revoke all on public.v_admin_quarry_overview from authenticated;
grant select on public.v_admin_quarry_overview to service_role;
