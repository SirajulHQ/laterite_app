-- ============================================================================
-- 0001 — Foundations: private schema + domain enums
-- ----------------------------------------------------------------------------
-- The `private` schema holds RLS helper functions. It is deliberately NOT in
-- Supabase's exposed schema list (public, graphql_public, storage), so nothing
-- in here is reachable over the REST/GraphQL API. Policies can still call it
-- because `authenticated` is granted USAGE + EXECUTE explicitly.
--
-- Enum values mirror the Dart enums in lib/core/enums/enums.dart and
-- lib/features/expenses/model/expense.dart *exactly* (Dart's `.name`), so JSON
-- round-trips between app and database with no value translation.
-- ============================================================================

create schema if not exists private;

revoke all on schema private from public;
grant usage on schema private to authenticated, service_role;

comment on schema private is
  'Internal helpers for RLS. Not exposed over the API. Never add tables here.';

-- ── Roles ───────────────────────────────────────────────────────────────────
-- admin     : platform owner. Not attached to a quarry. Manages quarries and
--             users through Edge Functions only. Has NO access to operational
--             data (see 0007 — no policy ever matches an admin).
-- superuser : quarry owner/manager. Full read + write on their own quarry.
-- user       : quarry staff. Read-only on their own quarry.
create type public.app_role as enum ('admin', 'superuser', 'user');

-- ── Domain enums (mirror lib/core/enums/enums.dart) ─────────────────────────
create type public.measurement_unit as enum (
  'pieces',
  'truckLoad',
  'cubicFeet',
  'cubicMetre',
  'tonnes'
);

create type public.payment_status as enum ('paid', 'partial', 'credit');

create type public.payment_method as enum (
  'cash',
  'upi',
  'bank',
  'cheque',
  'credit'
);

-- mirrors ExpenseCategory in lib/features/expenses/model/expense.dart
create type public.expense_category as enum (
  'fuel',
  'spare',
  'food',
  'tipper',
  'jcb',
  'salary',
  'others'
);

-- ── Shared trigger: keep updated_at honest ──────────────────────────────────
-- Only used on tenancy tables (quarries, profiles). Domain tables intentionally
-- have no updated_at: the audit log (0008, phase 1.5) is the change history.
create or replace function private.touch_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;
