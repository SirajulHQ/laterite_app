-- ============================================================================
-- 0016 — Close two grant gaps the structural tests found
-- ----------------------------------------------------------------------------
-- Both have the same root cause, and it is worth naming because it will bite
-- again otherwise: Supabase sets default privileges that grant ALL on every new
-- object in `public` to anon, authenticated and service_role. `GRANT SELECT`
-- does not *replace* that; it adds to it. And `REVOKE ... FROM PUBLIC` does not
-- touch it either, because the default grants name anon and authenticated
-- explicitly rather than going through PUBLIC.
--
-- 0006 revoked everything and then granted precisely — but it ran before 0013
-- and 0014 created the views, and before 0010/0011 created three of the RPCs.
-- Anything created after 0006 quietly picked the defaults back up.
--
-- Gap 1: the three reporting views still carried ALL for `authenticated`, so
--        INSERT, UPDATE, DELETE and TRUNCATE were granted on them. Not
--        exploitable — they are aggregate views, so they are not auto-updatable
--        and a write would error out — but it is a grant that should never have
--        been there, and "not exploitable today" is not a property worth
--        relying on.
--
-- Gap 2: create_load, record_payment and record_labour_payment still carried an
--        explicit EXECUTE grant for `anon`. That one matters more: the anon key
--        ships inside the app, so these were callable by anyone holding it
--        without signing in at all. They were still refused —
--        private.require_superuser() finds no profile for anon and raises
--        42501, and the INSERT policies would refuse too — so defence in depth
--        held. But the outermost layer was open, and that is the layer that is
--        supposed to make the others unnecessary.
--
-- The last statement stops this recurring: default privileges are changed so
-- new objects in `public` arrive with nothing granted. From here on, forgetting
-- a GRANT means the app fails loudly on first use, instead of forgetting a
-- REVOKE meaning something is silently reachable.
-- ============================================================================

-- ── Gap 1: reporting views ──────────────────────────────────────────────────
revoke all on public.v_customer_balances from authenticated;
revoke all on public.v_daily_summary from authenticated;
revoke all on public.v_product_daily_breakdown from authenticated;

revoke all on public.v_customer_balances from anon;
revoke all on public.v_daily_summary from anon;
revoke all on public.v_product_daily_breakdown from anon;

-- Read-only, which is all the dashboard and reports need. Row scoping still
-- comes from the underlying tables' RLS, because the views are
-- security_invoker.
grant select on public.v_customer_balances to authenticated;
grant select on public.v_daily_summary to authenticated;
grant select on public.v_product_daily_breakdown to authenticated;


-- ── Gap 2: anon cannot call the write RPCs ──────────────────────────────────
-- The argument lists are omitted: each name is unique in this schema, so
-- Postgres resolves them unambiguously and the statement cannot drift out of
-- step with a future signature change.
revoke all on function public.create_load from anon;
revoke all on function public.record_payment from anon;
revoke all on function public.record_labour_payment from anon;

revoke all on function public.create_load from public;
revoke all on function public.record_payment from public;
revoke all on function public.record_labour_payment from public;

grant execute on function public.create_load to authenticated;
grant execute on function public.record_payment to authenticated;
grant execute on function public.record_labour_payment to authenticated;


-- ── Stop the class of bug, not just these two instances ─────────────────────
-- New tables, views, sequences and functions created by `postgres` in `public`
-- now arrive with no privileges for anon or authenticated. A future migration
-- that adds a table and forgets to grant will produce an immediate, obvious
-- "permission denied" the first time the app touches it. The alternative — the
-- current default — is that forgetting to *revoke* leaves the table readable
-- and writable by anyone with the anon key, and nothing complains.
--
-- service_role keeps its defaults: Edge Functions need them, and that key never
-- leaves the Supabase project.
alter default privileges for role postgres in schema public
  revoke all on tables from anon, authenticated;

alter default privileges for role postgres in schema public
  revoke all on sequences from anon, authenticated;

alter default privileges for role postgres in schema public
  revoke all on functions from anon, authenticated;
