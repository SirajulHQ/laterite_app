-- 0036 — Stable bounded payment history per load
create index if not exists idx_payments_load_paid_at_id
  on public.payments (quarry_id, load_id, paid_at desc, id desc)
  where deleted_at is null and load_id is not null;
