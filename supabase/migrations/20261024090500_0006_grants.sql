-- ============================================================================
-- 0006 — Table privileges
-- ----------------------------------------------------------------------------
-- RLS decides WHICH ROWS a caller sees. Grants decide WHICH VERBS AND COLUMNS
-- they may use at all. Both layers are needed, and a few of the guarantees in
-- the brief can only be expressed here:
--
--   * No hard deletes, ever: DELETE is revoked from anon and authenticated and
--     no DELETE policy exists. Even a bug in a future policy cannot bring hard
--     deletes back for API callers.
--   * deleted_at / deleted_by are not in any UPDATE grant, so a client cannot
--     soft-delete a row by hand, and — just as important — cannot un-delete one
--     either. Both transitions go through the audited RPCs in phase 1.4.
--   * quarry_id and created_at are not updatable, so a row cannot be moved to
--     another tenant or have its age rewritten.
--   * loads.challan_number is not updatable: the number is assigned once by
--     create_load and then frozen.
--
-- Heads-up for phase 2: PostgREST only touches the columns present in the
-- request body, so the Dart mapper must omit the frozen columns from update
-- payloads (notably challan_number, which LoadEntry.toJson does include) or the
-- statement is rejected with "permission denied for column".
--
-- Supabase's default privileges grant ALL on every new table in `public` to
-- anon, authenticated and service_role. That is why each table below is
-- revoked first. Any table added later must do the same.
-- ============================================================================

revoke all on all tables in schema public from anon;
revoke all on all tables in schema public from authenticated;

-- Edge Functions run with the service role and need full access; that key never
-- leaves the Supabase project.
grant all on all tables in schema public to service_role;


-- ── Tenancy tables: read-only for the app, and only one's own row ───────────
-- Row scoping is in 0007. Admin writes go through Edge Functions (service role).
grant select on table public.quarries to authenticated;
grant select on table public.profiles to authenticated;

-- Re-granted because the blanket revoke above also hit it. The hook needs it.
grant select on table public.profiles to supabase_auth_admin;


-- ── quarry_counters: no client access at all ────────────────────────────────
-- Deliberately not granted to anon or authenticated. Only the create_load RPC
-- (SECURITY DEFINER, phase 1.4) touches it, which is what stops a superuser
-- from inventing their own challan numbers out of band.
-- (RLS is enabled on it in 0007 as a second layer.)


-- ── Domain tables ───────────────────────────────────────────────────────────
grant select, insert on table public.products        to authenticated;
grant select, insert on table public.customers       to authenticated;
grant select, insert on table public.trucks          to authenticated;
grant select, insert on table public.labour          to authenticated;
grant select, insert on table public.loads           to authenticated;
grant select, insert on table public.payments        to authenticated;
grant select, insert on table public.expenses        to authenticated;
grant select, insert on table public.salary_payments to authenticated;

-- INSERT is granted at table level; the WITH CHECK clauses in 0007 refuse any
-- insert that is not a live row in the caller's own quarry, and refuse it
-- outright unless the caller is a superuser.

grant update (
  name,
  unit,
  default_rate,
  active
) on table public.products to authenticated;

grant update (
  name,
  phone,
  address,
  company,
  gst_number,
  opening_balance
) on table public.customers to authenticated;

grant update (
  number,
  owner_name,
  driver_name,
  driver_phone,
  truck_type,
  capacity
) on table public.trucks to authenticated;

grant update (
  name,
  phone,
  salary,
  ot_hours,
  ot_rate
) on table public.labour to authenticated;

-- challan_number omitted on purpose — frozen after create_load assigns it.
grant update (
  customer_id,
  truck_id,
  product_id,
  driver_name,
  driver_phone,
  quantity,
  unit,
  rate,
  total_amount,
  payment_status,
  payment_method,
  paid_amount,
  notes,
  loaded_at
) on table public.loads to authenticated;

grant update (
  customer_id,
  load_id,
  amount,
  method,
  reference,
  notes,
  paid_at
) on table public.payments to authenticated;

grant update (
  category,
  title,
  amount,
  hours,
  hourly_rate,
  notes,
  bill_image_path,
  spent_at,
  labour_id,
  ot_hours
) on table public.expenses to authenticated;

grant update (
  amount,
  paid_at,
  note
) on table public.salary_payments to authenticated;
