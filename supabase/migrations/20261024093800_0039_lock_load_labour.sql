-- 0039 — Lock load labour assignments after creation
revoke update (labour_ids) on table public.loads
  from authenticated, anon, public;

comment on column public.loads.labour_ids is
  'Labour master IDs assigned at creation. Locked after creation; names are frozen by trigger.';

alter table public.loads
  add constraint loads_labour_max_ck
  check (cardinality(labour_ids) <= 20);
