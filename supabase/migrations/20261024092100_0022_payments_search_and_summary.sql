-- ============================================================================
-- 0022 — Payments paging: stable sort index, search index, summary RPC
-- ----------------------------------------------------------------------------
-- Step 3a of the paged-list work (payments only; expenses come later).
--
-- Three things, all for the Payments screen:
--
--   1. idx_payments_paid_at_id — the paging sort is (paid_at desc, id desc)
--      and 0003's payments_quarry_paid_idx has no id tiebreaker, so without
--      this index every page beyond the first either sorts in memory or risks
--      an unstable order between two rows with the same paid_at.
--
--   2. idx_payments_search_notes — trigram index for the ILIKE '%query%' text
--      search on notes. pg_trgm already lives in the extensions schema
--      (installed there by 0020, relocated by 0021), so the operator class is
--      written schema-qualified: extensions.gin_trgm_ops. Nothing from an
--      extension may land in public — 01_structure.sql asserts that.
--
--   3. payments_summary() — the "Total collected" card on the Payments screen
--      must be a true total for the active filters, not a sum of whatever rows
--      happen to be loaded. This returns the amount and the row count for
--      exactly the same predicate the list query uses, so card and list can
--      never disagree.
--
-- On the predicates matching the list exactly (lib/core/data/
-- supabase_data_source.dart, readPaymentsPage / readPaymentsSummary):
--
--   * p_from / p_to are absolute instants computed once on the client
--     (SupabaseRowMapper.dayStartUtcIso / dayEndExclusiveUtcIso) and passed to
--     both calls, so the IST day window — start of the day, exclusive end at
--     the start of the next day — is identical by construction rather than by
--     two implementations agreeing.
--   * p_search is matched with ILIKE '%…%' against notes, unescaped, which is
--     what PostgREST's `notes.ilike.%…%` does for the list.
--   * p_search_customer_ids is the customer-name half of the same text
--     search: the client resolves names against its full-load customer list
--     and sends the same (capped) id list to both calls.
--
-- SECURITY INVOKER, so RLS on public.payments narrows the read to the
-- caller's quarry with no help from this function. An admin has
-- current_quarry_id() = null, sees zero rows, and therefore gets 0 / 0 — the
-- same "admin sees nothing operational" invariant as quarry_dashboard().
--
-- Live rows only: deleted_at is null, so a soft-deleted payment leaves both
-- the list and the total immediately.
-- ============================================================================

-- ── 1. Stable paging order ──────────────────────────────────────────────────

create index if not exists idx_payments_paid_at_id
  on public.payments (quarry_id, paid_at desc, id desc)
  where deleted_at is null;

-- ── 2. Text search on notes ─────────────────────────────────────────────────
-- pg_trgm is already present in extensions; this is defensive in case 0022 is
-- ever applied to a database that skipped 0020.
create extension if not exists pg_trgm with schema extensions;

create index if not exists idx_payments_search_notes
  on public.payments using gin (notes extensions.gin_trgm_ops);

-- ── 3. Filtered total for the Payments screen ───────────────────────────────

create or replace function public.payments_summary(
  p_customer_id         uuid        default null,
  p_method              text        default null,
  p_from                timestamptz default null,
  p_to                  timestamptz default null,
  p_search              text        default null,
  p_search_customer_ids uuid[]      default null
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
    coalesce(sum(p.amount), 0)::numeric,
    count(*)::bigint
  from public.payments p
  where p.deleted_at is null
    and (p_customer_id is null or p.customer_id = p_customer_id)
    and (p_method is null or p.method = p_method::public.payment_method)
    and (p_from is null or p.paid_at >= p_from)
    and (p_to is null or p.paid_at < p_to)
    and (
      p_search is null
      or p.notes ilike '%' || p_search || '%'
      or (
        p_search_customer_ids is not null
        and p.customer_id = any (p_search_customer_ids)
      )
    )
$$;

comment on function public.payments_summary(
  uuid, text, timestamptz, timestamptz, text, uuid[]
) is
  'Amount and row count of live payments matching the same filters the paged '
  'list uses (customer, method, half-open paid_at window, notes/customer-name '
  'search). SECURITY INVOKER — RLS narrows to the caller''s quarry. Admin gets 0/0.';

revoke all on function public.payments_summary(
  uuid, text, timestamptz, timestamptz, text, uuid[]
) from public;
revoke all on function public.payments_summary(
  uuid, text, timestamptz, timestamptz, text, uuid[]
) from anon;
grant execute on function public.payments_summary(
  uuid, text, timestamptz, timestamptz, text, uuid[]
) to authenticated;
