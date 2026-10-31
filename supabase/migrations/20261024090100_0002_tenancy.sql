-- ============================================================================
-- 0002 — Tenancy: quarries + profiles
-- ----------------------------------------------------------------------------
-- `quarries` is the tenant boundary. Every operational row carries quarry_id.
-- `profiles` is the ONLY authority on a user's role and quarry. Role/quarry are
-- never read from auth.users.raw_user_meta_data (user-editable) nor from a
-- request body. The access-token hook (0004) copies them into the JWT, and the
-- RLS helpers (0005) re-read them live from this table on every statement.
--
-- Login identifier is the phone number. Supabase Auth stores a synthetic email
-- `<phone>@laterite.app` so no SMS provider is needed; the app only ever shows
-- the phone field. The synthetic email lives in auth.users, the human-facing
-- phone lives here.
-- ============================================================================

create table public.quarries (
  id             uuid primary key default gen_random_uuid(),
  name           text not null check (length(btrim(name)) between 1 and 120),
  address        text not null default '',
  phone          text not null default '',

  -- Challan numbers are `<prefix>-<year>-<nnnn>`, e.g. LQ-2026-0042.
  -- Default matches the hard-coded prefix the app used offline.
  challan_prefix text not null default 'LQ'
                   check (challan_prefix ~ '^[A-Z][A-Z0-9]{1,5}$'),

  is_active      boolean not null default true,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);

comment on table public.quarries is
  'Tenants. Created only by an admin via the create-quarry Edge Function.';
comment on column public.quarries.is_active is
  'Deactivating a quarry immediately cuts off all of its users (see private.current_quarry_id).';

create trigger quarries_touch_updated_at
  before update on public.quarries
  for each row execute function private.touch_updated_at();


create table public.profiles (
  id         uuid primary key references auth.users (id) on delete cascade,

  -- null for admin, required for superuser/user. `on delete restrict` stops a
  -- quarry from being hard-deleted while people are still attached to it.
  quarry_id  uuid references public.quarries (id) on delete restrict,

  name       text not null check (length(btrim(name)) between 1 and 120),

  -- Login identifier. 10-digit Indian mobile, no country code, no spaces.
  -- Normalisation happens in the create-user Edge Function before insert.
  phone      text not null unique check (phone ~ '^[0-9]{10}$'),

  role       public.app_role not null,
  is_active  boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  -- An admin is never tied to a quarry; everyone else always is.
  constraint profiles_quarry_scope_ck check (
    (role = 'admin' and quarry_id is null)
    or (role <> 'admin' and quarry_id is not null)
  )
);

comment on table public.profiles is
  'Authoritative source of role + quarry. No client writes, ever. Admin-managed through Edge Functions.';
comment on column public.profiles.is_active is
  'Live-checked by the RLS helpers, so deactivation takes effect on the next statement, not at JWT expiry.';

create index profiles_quarry_id_idx on public.profiles (quarry_id);
create index profiles_role_idx on public.profiles (role);

create trigger profiles_touch_updated_at
  before update on public.profiles
  for each row execute function private.touch_updated_at();


-- ── Challan counters ────────────────────────────────────────────────────────
-- One row per quarry per year. Written only by the create_load RPC (phase 1.4)
-- under a row lock, so concurrent loads can never share a challan number.
-- No client ever reads or writes this table (no grants, no policies in 0006/0007).
create table public.quarry_counters (
  quarry_id   uuid not null references public.quarries (id) on delete cascade,
  year        smallint not null check (year between 2000 and 2999),
  last_number integer not null default 0 check (last_number >= 0),
  primary key (quarry_id, year)
);

comment on table public.quarry_counters is
  'Per-quarry, per-year challan sequence. Server-side only; unreachable from the API.';
