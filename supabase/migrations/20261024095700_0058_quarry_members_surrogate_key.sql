-- ============================================================================
-- 0058 — Stop quarry_members making profiles -> quarries ambiguous
-- ----------------------------------------------------------------------------
-- With (user_id, quarry_id) as its primary key and a foreign key on each
-- column, PostgREST treats quarry_members as a many-to-many junction between
-- profiles and quarries. The app's sign-in read,
--
--   profiles?select=..., quarries(name, address, phone, gstin)
--
-- then matched two relationships (profiles.quarry_id, and the junction) and
-- failed with PGRST201, so nobody could sign in. PostgREST only infers a
-- junction when both foreign keys are part of the table's primary key, so the
-- table gets its own identity key and (user_id, quarry_id) stays unique. The
-- embed resolves to profiles.quarry_id (the home quarry) again, for every app
-- build, and ON CONFLICT (user_id, quarry_id) keeps working.
-- ============================================================================

alter table public.quarry_members
  drop constraint quarry_members_pkey;

alter table public.quarry_members
  add column id bigint generated always as identity;

alter table public.quarry_members
  add constraint quarry_members_pkey primary key (id);

alter table public.quarry_members
  add constraint quarry_members_user_quarry_uq unique (user_id, quarry_id);

-- Pick up the new shape immediately rather than on the next cache refresh.
notify pgrst, 'reload schema';
