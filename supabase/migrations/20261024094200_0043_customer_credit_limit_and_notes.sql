-- ============================================================================
-- 0043 — Customer credit limit and notes
-- ----------------------------------------------------------------------------
-- The customer form now records two more facts about a customer:
--
--   * credit_limit — the most the customer may owe, in rupees. Null means no
--     limit, which is what every existing customer gets. Zero is allowed (cash
--     only). A negative limit is refused. It is stored for the user to see and
--     edit; nothing in the database enforces it against loads.
--   * notes — free text such as payment terms, empty by default.
--
-- Both are additive with safe defaults, so existing rows and older app builds
-- that do not send them keep working. They join the column-level UPDATE grant
-- from 0006, because authenticated has UPDATE only on named customer columns.
-- INSERT is granted at table level (0006), so no insert grant is needed. RLS
-- (0007) and the audit trigger (0008) already cover every column.
-- ============================================================================

alter table public.customers
  add column credit_limit numeric(14, 2),
  add column notes text not null default '';

alter table public.customers
  add constraint customers_credit_limit_ck
    check (credit_limit is null or credit_limit >= 0),
  add constraint customers_notes_len_ck
    check (length(notes) <= 1000);

comment on column public.customers.credit_limit is
  'Most the customer may owe, in rupees. Null = no limit. Informational; not enforced against loads.';
comment on column public.customers.notes is
  'Free-text notes such as payment terms.';

grant update (credit_limit, notes) on table public.customers to authenticated;
