-- ============================================================================
-- 0023 — Expenses paging: stable sort index, search index, summary RPC
-- ----------------------------------------------------------------------------
-- Step 3b of the paged-list work (expenses; payments were 0022).
--
--   1. idx_expenses_spent_at_id — the paging sort is (spent_at desc, id desc)
--      and 0003's expenses_quarry_spent_idx has no id tiebreaker, so without
--      this index a page beyond the first sorts in memory, and two rows with the
--      same spent_at have no index-backed order between them.
--      (The category filter keeps using 0003's expenses_category_idx; the
--      per-quarry row counts do not justify a third index.)
--
--   2. idx_expenses_search_text — trigram index for the ILIKE '%query%' search
--      on title and notes. pg_trgm lives in the extensions schema (0020/0021),
--      so the operator class is schema-qualified: extensions.gin_trgm_ops.
--      Nothing from an extension may land in public — 01_structure.sql asserts
--      that.
--
--   3. expenses_summary() — the "Total expenses" card on the Expenses screen
--      must be a true total for the active filters, not a sum of the rows that
--      happen to be loaded.
--
-- THE TOTAL COLUMN is expenses.amount, and nothing else. It is the same column
-- quarry_dashboard() (0019) and v_daily_summary (0013) sum, so the card, the
-- dashboard and the reports agree. amount is already the resolved total for
-- every category: hours x hourly_rate for tipper/jcb, quantity x rate for
-- padhaar, base salary + OT pay for salary. quantity and rate are therefore
-- never multiplied here; doing so would double-count or disagree with the
-- stored amount.
--
-- PREDICATES MATCH THE LIST (lib/core/data/supabase_data_source.dart,
-- readExpensesPage / readExpensesSummary):
--
--   * p_from / p_to are absolute instants computed once on the client
--     (SupabaseRowMapper.dayStartUtcIso / dayEndExclusiveUtcIso) and passed to
--     both calls: the IST day window [start of day, start of next day) is
--     identical by construction.
--   * p_category is the enum label, compared as an enum (all eight, including
--     padhaar).
--   * p_search is ILIKE '%...%' against title OR notes, unescaped, which is what
--     PostgREST's `title.ilike.%...%,notes.ilike.%...%` does for the list.
--     title holds the short description, and for a salary expense the labour's
--     name, so salary rows are findable by labour name.
--
-- SECURITY INVOKER, so RLS on public.expenses narrows the read to the caller's
-- quarry. An admin has current_quarry_id() = null, sees zero rows, and gets 0/0.
-- Live rows only: deleted_at is null, so a soft-deleted expense leaves the list
-- and the total together.
-- ============================================================================

-- ── 1. Stable paging order ──────────────────────────────────────────────────

create index if not exists idx_expenses_spent_at_id
  on public.expenses (quarry_id, spent_at desc, id desc)
  where deleted_at is null;

-- ── 2. Text search on title and notes ───────────────────────────────────────
-- Defensive, as in 0022: pg_trgm is already in extensions.
create extension if not exists pg_trgm with schema extensions;

create index if not exists idx_expenses_search_text
  on public.expenses using gin (
    title extensions.gin_trgm_ops,
    notes extensions.gin_trgm_ops
  );

-- ── 3. Filtered total for the Expenses screen ───────────────────────────────

create or replace function public.expenses_summary(
  p_category text        default null,
  p_from     timestamptz default null,
  p_to       timestamptz default null,
  p_search   text        default null
)
returns table (
  total_amount numeric,
  total_count  bigint
)
language sql
stable
security invoker
set search_path = ''
as $$
  select
    coalesce(sum(e.amount), 0)::numeric,
    count(*)::bigint
  from public.expenses e
  where e.deleted_at is null
    and (p_category is null or e.category = p_category::public.expense_category)
    and (p_from is null or e.spent_at >= p_from)
    and (p_to is null or e.spent_at < p_to)
    and (
      p_search is null
      or e.title ilike '%' || p_search || '%'
      or e.notes ilike '%' || p_search || '%'
    )
$$;

comment on function public.expenses_summary(text, timestamptz, timestamptz, text) is
  'Amount and row count of live expenses matching the same filters the paged '
  'list uses (category, half-open spent_at window, title/notes search). Sums '
  'expenses.amount, the column quarry_dashboard() and v_daily_summary use. '
  'SECURITY INVOKER — RLS narrows to the caller''s quarry. Admin gets 0/0.';

revoke all on function public.expenses_summary(text, timestamptz, timestamptz, text)
  from public;
revoke all on function public.expenses_summary(text, timestamptz, timestamptz, text)
  from anon;
grant execute on function public.expenses_summary(text, timestamptz, timestamptz, text)
  to authenticated;
