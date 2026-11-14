-- ============================================================================
-- 0017 — Add 'padhaar' to the expense_category enum
-- ----------------------------------------------------------------------------
-- Postgres does not allow a newly-added enum value to be referenced in the
-- same transaction that adds it (it is not visible until the transaction
-- commits). The column addition, check constraints, and grants that USE the
-- new value are therefore split into the next migration (0018), which runs in
-- its own transaction after this one has committed.
--
-- This mirrors lib/features/expenses/model/expense.dart — the new Dart value
-- is `padhaar('Padhaar', false)`: not hourly-rated, uses quantity × rate.
-- ============================================================================

alter type public.expense_category add value 'padhaar';
