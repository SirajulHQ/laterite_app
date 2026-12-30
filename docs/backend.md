# Laterite Quarry — backend

Supabase only. No custom server. Postgres holds the data and the rules; Edge
Functions cover the few admin actions that need the service role.

|             |                                                       |
| ----------- | ----------------------------------------------------- |
| Project ref | `txzlonfykslnpafzxomh`                                |
| Region      | Mumbai, `ap-south-1`                                  |
| URL         | `https://txzlonfykslnpafzxomh.supabase.co`            |
| Plan        | Free today. Upgrade to Pro before real customer data. |

> **Status:** phase 1 is complete — schema, access-token hook, RLS, RPCs, audit
> log, Edge Functions, admin bootstrap, tests and these docs. The database suites
> currently pass 766 assertions (357 pgTAP and 409 behavioural; see §13).
> Batch F Step 7 (server-side reads, per-row writes, masters-only startup) is
> closed; §6 and §13 describe what the app now calls, and
> `docs/batch-f-step7-design.md` has the full design. Batches H (data
> integrity, migrations 0027 to 0032) and the 0034 to 0049 change sets (exact
> Sales History totals, quarry GSTIN, per-load payment history, frozen load
> labour/dispatcher snapshots, locked crew and payment columns, receipt
> numbers, customer credit limits/notes, truck status and range stats, and
> load-linked payments) are closed and live. Migration `0050` adds the labour
> payroll system — wage configuration through `save_labour_worker`, attendance,
> dated overtime, advances, wage settlement classification, and payroll-period
> guards on salary expenses and crew loads — and is applied both locally and on
> the linked project: `supabase migration list --linked` shows local and remote
> in sync through `20261024094900`. See §3, §5, §6 and §13.

---

## 1. Local setup

The CLI needs no Docker if you only push migrations to the hosted project.
Docker is required for the full local stack (`supabase start`).

```powershell
# One-off
npm install -g supabase          # or use `npx supabase` everywhere
supabase login
supabase link --project-ref txzlonfykslnpafzxomh

# Apply the migrations to the hosted project
supabase db push

# Full local stack (needs Docker Desktop)
supabase start
supabase db reset                # re-runs every migration from scratch
```

Two settings are not covered by `supabase db push` and have to be set once in
the dashboard, because they live in the Auth service rather than in Postgres:

1. **Authentication → Hooks → Customize Access Token (JWT) Claims** → select
   `public.custom_access_token_hook`. Without this the JWT carries no
   `user_role` / `quarry_id`, which breaks admin routing and the Edge
   Functions. Data access keeps working, because RLS does not read the token.
2. **Authentication → Sign In / Providers** — see the table below. Getting one
   of these backwards is what makes login fail with
   `422 email_provider_disabled`.

### Auth provider settings

The email provider has to be **on** while public sign-up is **off**. Those are
two different switches, and the one that sounds like it controls sign-up
actually controls the provider.

| Setting                                       | Value   | Why                                                                                                                               |
| --------------------------------------------- | ------- | --------------------------------------------------------------------------------------------------------------------------------- |
| Email provider → **Enable email provider**    | **ON**  | Password login runs through it. Off, and _every_ login fails — including accounts an admin created.                               |
| Email provider → **Confirm email**            | **OFF** | `<phone>@laterite.app` receives no mail, so a confirmation link could never be clicked and no account would ever be usable.       |
| User Signups → **Allow new users to sign up** | **OFF** | This is the one that blocks public self-registration. It closes the `/signup` endpoint but leaves the Admin API alone.            |
| Phone provider                                | **OFF** | The phone number is only a login identifier, mapped to a synthetic email. Nothing sends an SMS and no SMS provider is configured. |
| **Enable anonymous sign-ins**                 | **OFF** |                                                                                                                                   |

Equivalent in `supabase/config.toml` for the local stack:

```toml
[auth]
enable_signup = false        # blocks public /signup. GoTrue DISABLE_SIGNUP.

[auth.email]
enable_signup = true         # provider ON. Maps to EXTERNAL_EMAIL_ENABLED,
                             # NOT to self-registration, despite the name.
enable_confirmations = false
```

The naming is genuinely misleading: `[auth.email] enable_signup` maps to
`EXTERNAL_EMAIL_ENABLED` and turns the provider itself on or off. Setting it
`false` to "disable sign-ups" makes GoTrue reject every password login with
`422 email_provider_disabled — "Email logins are disabled"`, admin-created
accounts included. It is a known upstream wart:
[supabase/supabase#40582](https://github.com/supabase/supabase/issues/40582).

**Admin-created accounts are unaffected by `enable_signup = false`.** It closes
the public `/signup` endpoint; the Admin API (`/auth/v1/admin/users` with the
service-role key) does not go through it. So `create-user`, `create-quarry` and
`scripts/bootstrap-admin.mjs` keep working, and they remain the only way an
account can come into existence. Each of them also passes
`email_confirm: true`, so accounts are usable the moment they are made
regardless of the confirmation setting.

### Migration files

| File                                         | Contents                                                                                                                                                                                                                                                                                                                                                                |
| -------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `0001_foundations.sql`                       | `private` schema, `app_role` + domain enums, `touch_updated_at`                                                                                                                                                                                                                                                                                                         |
| `0002_tenancy.sql`                           | `quarries`, `profiles`, `quarry_counters`                                                                                                                                                                                                                                                                                                                               |
| `0003_domain_tables.sql`                     | the eight operational tables, FKs, indexes                                                                                                                                                                                                                                                                                                                              |
| `0004_access_token_hook.sql`                 | `custom_access_token_hook` and its grants                                                                                                                                                                                                                                                                                                                               |
| `0005_rls_helpers.sql`                       | `private.*` helper functions                                                                                                                                                                                                                                                                                                                                            |
| `0006_grants.sql`                            | revoke-everything-then-grant-precisely                                                                                                                                                                                                                                                                                                                                  |
| `0007_rls_policies.sql`                      | RLS enabled and policies on every table                                                                                                                                                                                                                                                                                                                                 |
| `0008_audit_log.sql`                         | `audit_log`, its policies, the trigger on all eight tables                                                                                                                                                                                                                                                                                                              |
| `0009_challan_numbering.sql`                 | counter allocation and the BEFORE INSERT trigger                                                                                                                                                                                                                                                                                                                        |
| `0010_write_rpcs.sql`                        | `create_load`, `record_payment`, the payment-sync helper                                                                                                                                                                                                                                                                                                                |
| `0011_salary_mirror.sql`                     | salary expense ⇄ salary history trigger, `record_labour_payment`                                                                                                                                                                                                                                                                                                        |
| `0012_soft_delete_rpcs.sql`                  | sixteen `soft_delete_*` / `restore_*` functions                                                                                                                                                                                                                                                                                                                         |
| `0013_reporting.sql`                         | dashboard and report views, `sales_trend`                                                                                                                                                                                                                                                                                                                               |
| `0014_admin_surface.sql`                     | admin-only quarry overview, session revocation                                                                                                                                                                                                                                                                                                                          |
| `0015_recently_deleted.sql`                  | drops the OR-ed deleted-rows policy, adds `recently_deleted()`                                                                                                                                                                                                                                                                                                          |
| `0016_close_grant_gaps.sql`                  | revokes leftover default grants, hardens default privileges                                                                                                                                                                                                                                                                                                             |
| `0017_padhaar_enum.sql`                      | adds `padhaar` to `expense_category`                                                                                                                                                                                                                                                                                                                                    |
| `0018_padhaar_columns.sql`                   | `expenses.quantity` / `rate` (positive when present), UPDATE grant                                                                                                                                                                                                                                                                                                      |
| `0019_dashboard_totals.sql`                  | `quarry_dashboard()` RPC                                                                                                                                                                                                                                                                                                                                                |
| `0020_loads_search_index.sql`                | loads trigram search index and `(quarry_id, loaded_at, id)` paging index                                                                                                                                                                                                                                                                                                |
| `0021_move_pg_trgm_to_extensions.sql`        | moves `pg_trgm` out of `public`, recreates the index                                                                                                                                                                                                                                                                                                                    |
| `0022_payments_search_and_summary.sql`       | payments paging and search indexes, `payments_summary()`                                                                                                                                                                                                                                                                                                                |
| `0023_expenses_search_and_summary.sql`       | expenses paging and search indexes, `expenses_summary()`                                                                                                                                                                                                                                                                                                                |
| `0024_customer_ledger.sql`                   | `customer_ledger()` RPC: merged, ordered, paged, with running balance                                                                                                                                                                                                                                                                                                   |
| `0025_truck_stats.sql`                       | `v_truck_stats` view                                                                                                                                                                                                                                                                                                                                                    |
| `0026_dashboard_overdue_customers.sql`       | adds `overdue_customers` to `quarry_dashboard()`                                                                                                                                                                                                                                                                                                                        |
| `0027_loads_product_name.sql`                | `loads.product_name` (backfilled, NOT NULL, no UPDATE grant), BEFORE INSERT freeze trigger, `create_load` copies the name                                                                                                                                                                                                                                               |
| `0028_customer_ledger_frozen_name.sql`       | `customer_ledger()` reads `loads.product_name`, no join on `products`                                                                                                                                                                                                                                                                                                   |
| `0029_sync_load_payment_state_definer.sql`   | `private.sync_load_payment_state` becomes SECURITY DEFINER with an authorization check                                                                                                                                                                                                                                                                                  |
| `0030_loads_resync_on_total_change.sql`      | AFTER UPDATE OF `quantity`, `total_amount` trigger re-derives payment status                                                                                                                                                                                                                                                                                            |
| `0031_lock_load_and_payment_columns.sql`     | revokes UPDATE on `loads` `product_id`, `rate`, `unit`, `payment_status`, `paid_amount`, `payment_method` and on all of `payments`                                                                                                                                                                                                                                      |
| `0032_padhaar_amount_server_rule.sql`        | BEFORE INSERT OR UPDATE trigger sets a Padhaar `amount`, plus `expenses_padhaar_amount_ck`                                                                                                                                                                                                                                                                              |
| `0033_daily_report_range.sql`                | `daily_report_range()` and `product_report_range()` RPCs, `private.check_report_range()` (31-day limit, enforced by the database)                                                                                                                                                                                                                                       |
| `0034_loads_summary.sql`                     | exact filtered amount, quantity and count for Sales History via `loads_summary()`                                                                                                                                                                                                                                                                                       |
| `0035_quarry_gstin.sql`                      | optional checked `quarries.gstin`; admin overview and Edge Function responses include it                                                                                                                                                                                                                                                                                |
| `0036_load_payment_history_index.sql`        | live per-load payment paging index on `(quarry_id, load_id, paid_at desc, id desc)`                                                                                                                                                                                                                                                                                     |
| `0037_load_labour_and_dispatcher.sql`        | ordered labour IDs, frozen labour names and creator profile name; 16-argument `create_load` with a defaulted labour array                                                                                                                                                                                                                                               |
| `0038_loads_summary_unit.sql`                | adds `quantity_unit` to `loads_summary()`: the sole unit, or null for empty/mixed results                                                                                                                                                                                                                                                                               |
| `0039_lock_load_labour.sql`                  | revokes load labour updates, documents the creation-time lock and caps a crew at 20 IDs                                                                                                                                                                                                                                                                                 |
| `0040_customer_ledger_truck_number.sql`      | adds the live truck registration number to load rows returned by `customer_ledger()`                                                                                                                                                                                                                                                                                    |
| `0041_payment_receipt_number.sql`            | backfills immutable payment receipt numbers, adds the server-only yearly counter/insert trigger, and returns receipts in the ledger                                                                                                                                                                                                                                     |
| `0042_payment_receipt_hardening.sql`         | removes synthetic audit rows from the 0041 backfill and adds the receipt-counter non-negative invariant                                                                                                                                                                                                                                                                 |
| `0043_customer_credit_limit_and_notes.sql`   | optional non-negative `customers.credit_limit` (null = no limit, not enforced) and `customers.notes`, both client-updatable                                                                                                                                                                                                                                             |
| `0044_product_category.sql`                  | checked `products.category`; DB-nullable for old clients/rows, while the redesigned form requires a category on save                                                                                                                                                                                                                                                    |
| `0045_product_report_quantity_unit.sql`      | product reports return the frozen unit actually sold, or `mixed`, so unlike quantities are never given one false unit label                                                                                                                                                                                                                                             |
| `0046_truck_status.sql`                      | `trucks.status` (`active` default, or `service`): NOT NULL with a constant default so existing trucks read Active; client-updatable                                                                                                                                                                                                                                     |
| `0047_expense_truck_link.sql`                | optional `expenses.truck_id`, a same-quarry composite FK and a partial per-truck index; client-updatable                                                                                                                                                                                                                                                                |
| `0048_truck_stats_range.sql`                 | `truck_stats_range()`: per-truck trips, earnings, quantity (frozen unit or `mixed`) and linked expenses over an IST range                                                                                                                                                                                                                                               |
| `0049_load_linked_payments_only.sql`         | clears test opening/unlinked rows; fixes opening at 0; requires, validates and caps every payment against one live customer load                                                                                                                                                                                                                                        |
| `0050_labour_payroll.sql`                    | labour payroll: wage columns with RPC-only worker writes (`save_labour_worker`), attendance / dated overtime / advance tables and RPCs, payroll summary and wage ledger reads, salary settlement classification (`settles_through`), payroll-period guards on salary expenses and crew loads                                                                            |
| `0051_admin_overview_today.sql`              | `v_admin_quarry_overview` gains `today_log_count` (audit events since IST midnight) and `today_sales` (live loads since IST midnight); read only through `list-quarries`, so admins still touch no tenant table                                                                                                                                                         |
| `0052_admin_user_activity.sql`               | `admin_user_activity(from, to)`: loads + expenses entered per user (audit inserts) in a window, service_role only, read through `list-users`; adds `audit_log_created_idx`                                                                                                                                                                                              |
| `0053_soft_delete_allow_removed_deleter.sql` | every `*_soft_delete_ck` becomes `deleted_by is null or deleted_at is not null`, so deleting an account (whose `deleted_by` references are set null) no longer fails                                                                                                                                                                                                    |
| `0054_quarry_owner_and_month.sql`            | `quarries.owner_name`; `v_admin_quarry_overview` adds owner name and this IST month's sales, load count, expenses and top three expense categories                                                                                                                                                                                                                      |
| `0055_admin_delete_quarry.sql`               | `admin_delete_quarry(id)`: deletes a quarry, every business row, its audit trail and its member accounts in one transaction; service_role only, via `delete-quarry`. The only path that removes `audit_log` rows                                                                                                                                                        |
| `0056_bill_image_storage.sql`                | private `bill-images` Storage bucket (5 MiB, images only) with quarry-scoped policies: members read, Managers insert/delete; `expenses.bill_image_path` now holds the object path                                                                                                                                                                                       |
| `0057_quarry_memberships.sql`                | `quarry_members` (user, quarry, role): one user in several quarries with a role in each, backfilled from `profiles`; the `x-quarry-id` request header selects the active quarry in `current_quarry_id()` / `current_app_role()`; member-based quarries and bill-image policies; `admin_set_user_quarries`; overview counts and `admin_delete_quarry` follow memberships |
| `0058_quarry_members_surrogate_key.sql`    | `quarry_members` gets an identity primary key with `(user_id, quarry_id)` unique, so PostgREST no longer sees it as a profiles-quarries junction (that made the sign-in embed `profiles -> quarries` fail with PGRST201) |

### Edge Functions

```
supabase/functions/
  _shared/   deps.ts (pinned supabase-js), http.ts, admin.ts, validate.ts, users.ts
  create-quarry/  update-quarry/  set-quarry-active/
  create-user/    list-users/     list-quarries/
  change-user-role/  reset-user-password/  set-user-active/
  update-user/    delete-user/    delete-quarry/
```

---

## 2. Identity model

**Login is phone + password.** Supabase Auth stores a synthetic email
`<10-digit-phone>@laterite.app`; it never receives mail, which is why email
confirmation must stay off. The user only ever sees a phone field.

**There is no sign-up.** Sign-ups are disabled in Auth settings, the app never
calls `signUp`, and accounts exist only because an admin created them through
the `create-user` Edge Function.

**Role and quarry come from `public.profiles` and nowhere else.** Not from
`user_metadata` (the user can edit that), not from a request body.

| Role        | Scope               | Operational data                      | User management            |
| ----------- | ------------------- | ------------------------------------- | -------------------------- |
| `admin`     | platform, no quarry | **none** — no policy matches an admin | creates quarries and users |
| `superuser` | own quarry          | full read + write                     | none                       |
| `user`      | own quarry          | read-only, incl. challan PDFs         | none                       |

Several superusers per quarry are allowed. An admin has `quarry_id = null`,
which is the mechanism that keeps them out of operational data: every policy
compares `quarry_id` against `private.current_quarry_id()`, that returns `null`
for an admin, and `quarry_id = null` is never true.

**One user, several quarries (0057).** `public.quarry_members` lists every
quarry a non-admin belongs to and their role there (Manager in one, Observer
in another is fine). `profiles.quarry_id` / `profiles.role` stay as the
_home_ membership; the `profiles_sync_home_membership` trigger mirrors them
into `quarry_members`, so code that only writes profiles keeps working. The
JWT hook still carries the home quarry.

The app works in one quarry at a time and names it in an `x-quarry-id`
request header (set once on the Supabase client, so REST, RPCs, Storage and
Functions all send it). `private.requested_quarry_id()` reads it from
`request.headers`; `current_quarry_id()` and `current_app_role()` resolve
"the requested quarry, or the home quarry when no header was sent", and only
when the caller is a member of it and both the account and that quarry are
active. A header naming someone else's quarry resolves to `null`: no data at
all, never a fallback. Because every policy, RPC and report already goes
through those two helpers, they all follow the selected quarry unchanged.
Bill-image Storage policies check membership of the quarry in the object
path directly (`private.member_role(text)`), so they do not depend on the
header. The selected quarry is per phone, not stored server-side, so
switching on one phone never changes another.

---

## 3. Tables

Shared columns on all eight domain tables:

| Column                            | Notes                                                      |
| --------------------------------- | ---------------------------------------------------------- |
| `id uuid`                         | primary key; the app already generates uuid v4 client-side |
| `quarry_id uuid not null`         | tenant key, indexed, references `quarries`                 |
| `created_at timestamptz not null` | defaults to `now()`                                        |
| `deleted_at timestamptz`          | soft-delete marker; `null` = live                          |
| `deleted_by uuid`                 | who deleted it, references `auth.users`                    |

`check ((deleted_at is null) = (deleted_by is null))` keeps the pair honest.
There is no `updated_at` on domain tables — the audit log (1.5) is the change
history.

### Tenancy

**`quarries`** — `id`, `name`, `address`, `phone`, optional `gstin` (0035),
`challan_prefix` (default `LQ`), `is_active`, `created_at`, `updated_at`.
`gstin` is either empty or a checked 15-character Indian GSTIN; quarry users can
read their own value for login/challan identity, while admin writes still go
through Edge Functions.

**`profiles`** — `id` (FK `auth.users`), `quarry_id` (null only for admin),
`name`, `phone` (unique, `^[0-9]{10}$`), `role`, `is_active`, `created_at`,
`updated_at`. A check constraint enforces admin ⇒ no quarry, everyone
else ⇒ a quarry.

**`quarry_counters`** — `(quarry_id, year)` primary key, `last_number`. No
grants and no policies: unreachable from the API. Only the load-number trigger
touches it.

**`quarry_receipt_counters`** — the same server-only shape and boundary for
payment receipt numbers. The receipt trigger allocates from it atomically; the
app cannot read, edit, or burn numbers directly.

### Operational

| Table             | Mirrors         | Notable columns                                                                                                                                                                                                                                                      |
| ----------------- | --------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `products`        | `Product`       | `name`, `unit`, `default_rate`, `active`, optional `category` (0044)                                                                                                                                                                                                 |
| `customers`       | `Customer`      | `name`, `phone`, `address`, `company`, `gst_number`, zero-only compatibility `opening_balance` (0049), optional `credit_limit`, `notes` (0043)                                                                                                                       |
| `trucks`          | `Truck`         | `number`, `owner_name`, `driver_name`, `driver_phone`, `truck_type`, `capacity`, `status` (0046)                                                                                                                                                                     |
| `labour`          | `Labour`        | `name`, `phone`, `salary`, `ot_hours`, `ot_rate`                                                                                                                                                                                                                     |
| `salary_payments` | `SalaryPayment` | `labour_id`, `amount`, `paid_at`, `note`                                                                                                                                                                                                                             |
| `loads`           | `LoadEntry`     | `customer_id`, `truck_id`, `product_id`, `driver_name`, `driver_phone`, `quantity`, `unit`, `rate`, `total_amount`, payment snapshot, `notes`, `loaded_at`, `challan_number`, frozen `product_name`, ordered `labour_ids` / `labour_names`, frozen `dispatcher_name` |
| `payments`        | `Payment`       | immutable server-assigned `receipt_number`, `customer_id`, `load_id`, `amount`, `method`, instrument/bank `reference`, `notes`, `paid_at`                                                                                                                            |
| `expenses`        | `Expense`       | `category`, `title`, `amount`, `hours`, `hourly_rate`, `notes`, `bill_image_path`, `spent_at`, `labour_id`, `ot_hours`, `quantity`, `rate` (Padhaar, 0018)                                                                                                           |

### Domain rules held in the schema

- **Product, name, rate and unit are frozen on the load.** `loads.rate`,
  `loads.unit` and (0027) `loads.product_name` are copied from the product at
  the time of sale, so repricing, renaming or soft-deleting a product never
  rewrites history. Since 0031 this is enforced, not just a copy: `product_id`,
  `rate` and `unit` cannot be updated by a client (see "Locked columns" in §5),
  and `product_name` was never in an UPDATE grant.
- **A load's payment state is derived, never edited.** `payment_status`,
  `paid_amount` and `payment_method` always equal what the load's live payments
  say, and the only writer is `private.sync_load_payment_state` (§6).
- **A load's crew and dispatcher are historical snapshots.** `create_load`
  accepts up to 20 ordered `labour_ids`; the insert trigger resolves only live
  labour in the same quarry and freezes matching `labour_names` in that order.
  It also freezes the creator's current profile name as `dispatcher_name`.
  Renames and soft deletes do not rewrite old loads. Since 0039 none of these
  three fields is client-updatable; a wrong crew is corrected by deleting the
  load and entering it again.
- **A Padhaar total belongs to the server.** For `category = 'padhaar'` with a
  quantity and a rate, `amount = round(quantity * rate, 2)` (§6).
- **Customer debt stays derived and load-only**: billed live loads − their
  linked live payments. `opening_balance` remains only as a compatibility
  column fixed at 0; every new payment must name one load and cannot exceed its
  remaining due (0049).
- **Units are per product** (`products.unit`), matching `MeasurementUnit` in
  Dart. Not hard-coded into transaction logic.
- **Challan numbers are never reused.** `unique (quarry_id, challan_number)`
  spans soft-deleted rows deliberately, so a deleted load keeps its number and
  that number is never handed out again.
- **Payment receipt numbers are server-assigned and never reused.** Every
  payment insert receives `<prefix>-<year>-R<sequence>` from a per-quarry,
  per-year atomic counter. `unique (quarry_id, receipt_number)` spans deleted
  rows, and soft-delete/restore never changes the receipt. The client-supplied
  `reference` remains the real cheque, UPI, or bank reference; it is not the
  receipt number.
- **Labour totals stay computed in Dart** (`overtime = ot_hours × ot_rate`,
  `total_pay = salary + overtime`). Nothing derived is stored.
- **Salary expense ↔ salary payment is 1:1 by id.** A mirrored
  `salary_payments` row carries the same `id` as its `expenses` row, exactly as
  `_syncSalaryPaymentForExpense` does today. A row whose id matches no expense
  was recorded directly against the labour. Phase 1.4 keeps the two in step.

### Cross-tenant references are impossible by construction

Every reference between domain tables is a **composite** foreign key on
`(quarry_id, id)`, backed by a `unique (quarry_id, id)` on the target:

```sql
constraint loads_customer_fk foreign key (quarry_id, customer_id)
  references public.customers (quarry_id, id)
```

So a superuser who guesses a customer id from another quarry still cannot
attach a load to it — the insert fails in the storage engine, before and
independently of any policy. `payments.load_id` and `expenses.labour_id` are
nullable and use the default `MATCH SIMPLE`, so the constraint simply does not
apply when the link is absent (a general balance payment, a non-salary expense).

### Naming and type mapping for phase 2

Postgres columns are `snake_case`; the Dart models are `camelCase`.
`SupabaseDataSource` maps between them. Three cases need care:

| Concern         | Dart                                                                                      | Postgres                                        | Mapper must                                                                                                                                          |
| --------------- | ----------------------------------------------------------------------------------------- | ----------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------- |
| Field names     | compatibility `openingBalance = 0`                                                        | `opening_balance = 0`                           | emit/read zero; debt comes from loads (0049)                                                                                                         |
| Absent link     | `labourId = ''`; legacy payment reads may still map a missing load to `loadId = ''`       | `null`                                          | translate compatibility reads; new payment writes require `loadId` (0049)                                                                            |
| Timestamps      | `toIso8601String()` on a local `DateTime` emits no zone                                   | `timestamptz`                                   | send `.toUtc().toIso8601String()`, or the value is read as UTC and drifts by 5h30m                                                                   |
| Frozen columns  | `LoadEntry.toJson()` includes transaction snapshots, including labour and dispatcher data | not in the UPDATE grant                         | send only the eight editable load columns (`SupabaseRowMapper.loadUpdateRow`), or Postgres refuses the whole update with _permission denied_ (42501) |
| Labour snapshot | `labourAssignments` is an ordered list of id/name pairs; `dispatcherName` is a string     | `labour_ids`, `labour_names`, `dispatcher_name` | zip the two arrays on reads; send only `p_labour_ids` to `create_load`; never send any of the three on edit                                          |
| Embedded list   | `Labour.payments`                                                                         | `salary_payments` child table                   | read with a nested select and fold into the model                                                                                                    |

`numeric` comes back from PostgREST as a JSON number, so the existing
`(json['x'] as num).toDouble()` parsing works unchanged. Enum values are the
Dart `.name` strings verbatim (`truckLoad`, `cubicMetre`, `jcb`, …), so enums
need no translation at all.

`expenses.bill_image_path` holds the photo's object path in the private
`bill-images` Storage bucket (0056): `<quarry_id>/<expense_id>/<file>`. Rows
from before 0056 may still hold a path on the phone that took the photo; the
app uploads those when that phone next saves the expense and otherwise says the
photo is only on that phone. Bucket policies mirror the expenses table: any
active member of the quarry (Manager or Observer) can read, only its Managers
can upload or delete, and the first folder must be the caller's quarry. The app
shows photos through one-hour signed URLs; nothing in the bucket is public.

---

## 4. Access token hook

`public.custom_access_token_hook(event jsonb) → jsonb` reads `profiles` and adds
two claims:

```json
{ "user_role": "superuser", "quarry_id": "…uuid…" }
```

Both are `null` if the user has no profile. Access tokens live **30 minutes**
(`jwt_expiry = 1800`) with refresh-token rotation on.

Only `supabase_auth_admin` may execute it; `authenticated`, `anon` and `public`
are revoked. It holds `select` on `profiles` and nothing more, so the Auth
service can read a role but never change one.

**The hook never raises.** An exception here would lock every account out of the
project, including the admin. A user with no profile just gets null claims,
which no policy matches. Deactivated accounts are stopped two other ways:
`set-user-active` bans the auth user so login fails at the Auth layer, and the
RLS helpers return `null` so every query comes back empty.

**The claims are not what RLS trusts.** They exist for the Flutter app (splash
routing, hiding write controls) and for the Edge Functions' `user_role = 'admin'`
check. Policies go through the helpers below, which re-read `profiles` live.

---

## 5. RLS

Enabled on **every** table in `public`. Helpers live in the `private` schema,
which is absent from the exposed schema list (`public`, `graphql_public`), so
they cannot be called as RPCs from the app.

### Helpers (`0005`)

| Function                                                           | Returns                                                                                                                                                                           |
| ------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `private.profile_quarry_id()`                                      | the profile's `quarry_id`, profile `is_active` checked, **does not read `quarries`**                                                                                              |
| `private.current_app_role()`                                       | the effective role in the selected quarry (0057), or `null` if the profile or that quarry is inactive or not theirs                                                               |
| `private.current_quarry_id()`                                      | the selected quarry (`x-quarry-id`, else home) whose data the caller may touch, if they are a member; `null` for admin, inactive profile, inactive quarry, or a non-member header |
| `private.requested_quarry_id()` (0057)                             | the `x-quarry-id` request header as a uuid, or `null`                                                                                                                             |
| `private.member_quarry_ids()` (0057)                               | the caller's member quarries (active profile); reads only `profiles` and `quarry_members`                                                                                         |
| `private.member_role(text)` (0057)                                 | the caller's role in the quarry named by the text (a Storage folder), or `null`                                                                                                   |
| `private.is_active_user()`                                         | `current_app_role() is not null`                                                                                                                                                  |
| `private.is_superuser()` / `private.is_admin()`                    | role tests, null-safe                                                                                                                                                             |
| `private.can_read_quarry(uuid)` / `private.can_write_quarry(uuid)` | row-level gates, for the phase-1.4 RPCs                                                                                                                                           |
| `private.deleted_retention_days()`                                 | `30` — the single definition of the Recently-deleted window                                                                                                                       |

Three properties are deliberate:

1. **Live, not token-based.** The helpers join `profiles` to `quarries` and check
   `is_active` on both, on every statement. Deactivating a user or a quarry
   bites on their _next request_, not when the token expires. A
   stale-but-still-valid JWT buys nothing.
2. **`SECURITY DEFINER` + `STABLE`.** Definer so they can read `profiles`
   regardless of its own policies; stable so a policy wrapping them in
   `(select …)` gets one evaluation per statement.
3. **`profile_quarry_id()` reads only `profiles`.** It is what the `quarries`
   policy uses, so a policy on `quarries` can never recurse into a helper that
   reads `quarries`.

`current_app_role()` is not called `current_role()` because `CURRENT_ROLE` is a
reserved word in Postgres.

### Policies (`0007`)

On all eight domain tables, generated in a loop so they are provably identical:

| Policy                 | Verb   | Who             | Rule                                                                                                                                                    |
| ---------------------- | ------ | --------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `<t>_select_live`      | SELECT | superuser, user | `deleted_at is null and quarry_id = current_quarry_id()`                                                                                                |
| `<t>_insert_superuser` | INSERT | superuser       | `quarry_id = current_quarry_id() and is_superuser() and deleted_at is null and deleted_by is null`                                                      |
| `<t>_update_superuser` | UPDATE | superuser       | USING `deleted_at is null and quarry_id = current_quarry_id() and is_superuser()`; WITH CHECK the same plus `deleted_at is null and deleted_by is null` |

**There is no DELETE policy on any table, for any role.** Nothing hard-deletes
through the API.

**Exactly one SELECT policy per table, and it never admits a deleted row.**
That is load-bearing, and it was not true at first. 0007 originally added a
second, superuser-only SELECT policy for rows deleted in the last 30 days.
Permissive policies are **OR-ed together**, so for a superuser — and only for a
superuser — a plain `select * from loads` returned soft-deleted rows mixed in
with live ones. Deleted loads appeared in lists: a `user` saw the right thing
and the owner did not. The views were unaffected, because they spell out
`deleted_at is null` themselves.

0015 removed that policy, so reading deleted rows now means calling
`recently_deleted()` on purpose. The alternative fix — "append
`deleted_at=is.null` to every query in the app" — holds until the first screen
someone forgets, and then fails silently, with a deleted load back inside a
total the owner reads out to a driver. `01_structure.sql` asserts the
one-SELECT-policy rule across all eight tables so it cannot come back.

Tenancy tables:

| Table             | Policy                                                                                                                                                                                           |
| ----------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `quarries`        | SELECT `is_active and id = profile_quarry_id()` — one row, your own. No client writes.                                                                                                           |
| `profiles`        | SELECT `id = auth.uid()` — own row only. Plus a `supabase_auth_admin` read for the hook. No INSERT/UPDATE/DELETE policy at all, which is what makes client-side privilege escalation impossible. |
| `quarry_counters` | RLS on, no policies, no grants.                                                                                                                                                                  |

The `profiles` policy intentionally has no `is_active` check, so the app can
read its own profile, notice `is_active = false`, and say "your account has been
disabled" instead of showing unexplained empty lists.

Policies are written as `quarry_id = (select private.current_quarry_id())`
rather than `private.can_read_quarry(quarry_id)`. The helper takes no arguments,
so the subselect becomes an InitPlan evaluated once per statement and compared
against the indexed `quarry_id`. Passing the column into a helper would call the
function once per row and throw away the index.

### Grants (`0006`) — the second layer

Supabase's default privileges grant `ALL` on every new table in `public` to
`anon`, `authenticated` and `service_role`. So `0006` revokes everything from
`anon` and `authenticated` first, then grants precisely. Any table added later
must do the same.

Three guarantees can only be expressed here, not in a policy:

- **`DELETE` is revoked** from `anon` and `authenticated`. Even a future bug in
  a policy cannot bring hard deletes back for API callers.
- **`deleted_at` / `deleted_by` are in no UPDATE grant.** A client cannot
  soft-delete a row by hand and — equally important — cannot un-delete one.
  Both transitions go through the audited RPCs in 1.4.
- **`quarry_id`, `created_at` and `loads.challan_number` are not updatable.** A
  row cannot be moved to another tenant, have its age rewritten, or be given a
  different challan number.

`anon` ends up with no privileges on anything. `service_role` keeps `ALL`, for
Edge Functions; that key never leaves the Supabase project.

### Default privileges are now revoked (0016)

0006 revoked-then-granted, but it runs _before_ 0010–0014 create the later RPCs
and views, so those arrived carrying Supabase's defaults again. The structural
tests found two leftovers:

- the three reporting views still held `ALL` for `authenticated` (so INSERT,
  UPDATE, DELETE, TRUNCATE were granted). Not exploitable — they are aggregate
  views and therefore not auto-updatable — but a grant that should not exist;
- `create_load`, `record_payment` and `record_labour_payment` still held an
  explicit `EXECUTE` for **`anon`**. That one matters more: the anon key ships
  in the app, so they were callable without signing in. They were still refused
  (`require_superuser()` finds no profile for anon and raises 42501, and the
  INSERT policies refuse too), so defence in depth held — but the outermost
  layer was open.

Two traps worth remembering: `GRANT SELECT` _adds to_ the default `ALL` rather
than replacing it, and `REVOKE ... FROM PUBLIC` does not touch the defaults,
because they name `anon` and `authenticated` explicitly.

0016 closes both and then removes the cause:

```sql
alter default privileges for role postgres in schema public
  revoke all on tables from anon, authenticated;     -- also sequences, functions
```

New objects in `public` now arrive with nothing granted. Forgetting a `GRANT`
produces an immediate, obvious _permission denied_ on first use; the previous
default meant forgetting a `REVOKE` left a table readable and writable by
anyone holding the anon key, with nothing to notice it.

### Locked columns on `loads` and `payments` (0031, 0039)

`0006` was generous with UPDATE on `loads` and `payments`. `0031` narrows it to
what the app really needs, because every column it removes could otherwise leave
the books inconsistent.

**`loads`: eight columns remain updatable by `authenticated`**, exactly the ones
the edit form sends (`SupabaseRowMapper.loadUpdateRow`):

`customer_id`, `truck_id`, `driver_name`, `driver_phone`, `quantity`,
`total_amount`, `notes`, `loaded_at`.

Revoked by 0031: `product_id`, `rate`, `unit`, `payment_status`, `paid_amount`,
`payment_method`. Revoked by 0039: `labour_ids`. Never granted:
`labour_names`, `dispatcher_name`, `id`, `quarry_id`, `created_at`,
`challan_number`, `product_name`, `deleted_at`, `deleted_by`.

| Locked                                            | Why                                                                                                                    |
| ------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| `product_id`, `rate`, `unit`                      | the identity and frozen price of the sale; a wrong product or rate is fixed by deleting the load and entering it again |
| `payment_status`, `paid_amount`, `payment_method` | a snapshot of the payments table; only `private.sync_load_payment_state` may write it                                  |
| `labour_ids`, `labour_names`, `dispatcher_name`   | the ordered crew and creator identity recorded at creation; a wrong crew uses the delete-and-re-enter correction path  |

**`payments`: no UPDATE at all** (table and column level). Money received is
recorded by `record_payment` and retired or brought back by
`soft_delete_payment` / `restore_payment`, all of which run as definer or insert
only. The app never updated payments directly. The `payments_update_superuser`
policy from 0007 is left in place: with no grant it cannot be reached, and it
means a grant added by mistake still meets a policy.

A request whose body names any locked column is refused **as a whole** with
**403 / `42501`**, so an app build older than H.1 (which sent all fourteen
columns) cannot save a load edit; see `docs/batch-h-integrity.md`. `0031` ends
with a `DO` block that raises, and so rolls the migration back, if a locked
column is still updatable or an editable one was lost.

`01_structure.sql` asserts the exact set: the eight editable columns of `loads`
are the only ones `authenticated` can UPDATE, and `payments` has none.

---

## 6. RPCs

All of them are in `public` (PostgREST can only reach exposed schemas), all are
revoked from `anon` and `PUBLIC` and granted to `authenticated` only, and all
start by resolving the caller's quarry with `private.require_superuser()`, which
raises `42501` → **HTTP 403** for a `user`, for an admin, for a deactivated
profile and for a deactivated quarry.

### Writes

| Function                     | Mode    | What it does in one transaction                                                                                                                                      |
| ---------------------------- | ------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `create_load(...)`           | invoker | allocates the challan number, freezes the product name, rate and unit, inserts the load, records money taken at loading as a real payment, reconciles payment status |
| `record_payment(...)`        | invoker | inserts the payment and re-reconciles the linked load's status                                                                                                       |
| `record_labour_payment(...)` | invoker | adds to a labour's salary history without going through an expense                                                                                                   |

`create_load` has **no `p_quarry_id` argument**. The tenant comes from the
caller's profile, so nothing a client sends can redirect a load into another
quarry. `challan_number` is likewise not an argument and not settable.

`create_load` returns the created load (server-set challan number, frozen
product/labour/dispatcher snapshots and reconciled `payment_status` /
`paid_amount`); `record_payment` returns the payment. The app uses those rows as
the answer and does not re-read. Since 0037 `create_load` has **16 parameters**:
`p_labour_ids uuid[]` was appended with a default of `{}`. There is still exactly
one overload, so the old 15-argument named call continues to resolve with an
empty crew.

An **edit** of a load is the opposite case: the app re-reads the load by id
after the update and uses that row (see "Direct table writes").

### Direct table writes the app makes (Step 7)

Edits of loads and expenses are plain PostgREST updates filtered by id, asking
for the row back (`Prefer: return=representation`, no single-object `Accept`).
Expense inserts are plain inserts with `quarry_id`. All of it runs as the user,
so RLS and the column grants from `0006`/`0018` apply.

| Table      | App writes                            | Columns an UPDATE may set (grant)                                                                                                                                         | Never settable by the app                                                                                                           |
| ---------- | ------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| `loads`    | `create_load`; update by id           | `customer_id, truck_id, driver_name, driver_phone, quantity, total_amount, notes, loaded_at` (0031)                                                                       | identity, product/price/unit, payment snapshot, `labour_ids`, `labour_names`, `dispatcher_name`, and soft-delete fields (0031/0039) |
| `expenses` | insert with `quarry_id`; update by id | `category, title, amount, hours, hourly_rate, notes, bill_image_path, spent_at, labour_id, ot_hours, quantity, rate, truck_id` (`truck_id`: 0047, same-quarry truck only) | `id`, `quarry_id`, `created_at`, `deleted_at`, `deleted_by`                                                                         |

How the app reads the answers:

- An UPDATE that matches no live row (missing id, soft-deleted row, or another
  quarry's row) answers **200 with an empty list**, not an error. A read-only
  user's update is either refused or matches nothing; either way nothing
  changes. The app treats the empty list as "This load / expense no longer
  exists". It deliberately does not use `maybeSingle()`, because for an update
  that asks PostgREST for a single object, and a "no rows" answer then depends
  on the server's error wording.
- Touching a column that is not granted (for example `challan_number`,
  `quarry_id`, `rate` or `payment_status`) is refused with **403 / `42501`**,
  and nothing changes: the whole request fails, including any editable columns
  in the same body.
- **A load's payment columns cannot be edited, only derived.** `payment_status`,
  `paid_amount` and `payment_method` are written by
  `private.sync_load_payment_state` alone, reached from `create_load`,
  `record_payment`, the payment soft-delete and restore, `restore_load` and,
  since 0030, from an edit of `quantity` or `total_amount` (see "Load payment
  state" below). `rate`, `unit` and `product_id` cannot be changed after
  creation either; to fix a wrong product or rate, soft-delete the load and
  enter it again.
- **Do not trust the answer to a load UPDATE for payment status.** The 0030
  trigger re-derives the status _after_ the statement has built the row it
  returns, so a `return=representation` answer can still carry the old status.
  The app therefore re-reads the load by id after a successful update
  (`QuarryRepository.updateLoad`) and returns that row; it notifies once, after
  the re-read.
- An UPDATE that changes nothing writes **no audit entry**: the audit trigger
  returns early when `to_jsonb(old) = to_jsonb(new)`.
- Editing a load never touches the challan counter; the next load gets the next
  number.

### Load payment state (0010, 0029, 0030)

`private.sync_load_payment_state(p_quarry_id, p_load_id)` recomputes a load's
`paid_amount`, `payment_status` and `payment_method` from its **live** payments
(`deleted_at is null`): paid when the sum is within 0.5 rupee of the total,
partial above 0.5, credit otherwise; once paid, a lingering `credit` method is
replaced by the method of the latest payment. It skips its UPDATE when nothing
changes, so it adds no audit noise. It is the **only UPDATE** in the schema that
writes those three columns (`create_load` sets them on the INSERT, and sync
corrects them straight after).

**Since 0029 it is `SECURITY DEFINER` with `set search_path = ''`.** Until then
it was a plain invoker function, which meant `create_load` and `record_payment`
(both invoker) ran its UPDATE as `authenticated` and needed UPDATE on the three
columns, the very grant 0031 removes. A definer function stops relying on the
caller's rights, so it checks them itself, before reading or writing anything:

- an **authenticated** caller (`auth.uid() is not null`) must pass
  `private.can_write_quarry(p_quarry_id)`: the quarry is the caller's own **and**
  the caller is a superuser, both read live from `profiles`. A read-only `user`,
  an admin, a deactivated user or quarry, and a superuser of another quarry get
  **42501**;
- a caller with **no `auth.uid()`** is a trusted backend (`service_role`, or an
  operator in SQL) and is allowed;
- the load is looked up with `quarry_id = p_quarry_id`, so naming another
  quarry's load finds nothing and changes nothing.

It stays unreachable from the API: `private` is not an exposed schema
(`config.toml`), PostgREST answers 404 or 406 whatever role or `Content-Profile`
header is used, and `anon` and `PUBLIC` have no `EXECUTE`. `authenticated` keeps
`EXECUTE` only because the invoker callers need it. One difference from before:
it is no longer filtered by the loads policies, so it could update a
soft-deleted load; no caller does (`record_payment` demands a live load and
`restore_load` calls it after un-deleting).

**Since 0030, an edit of `quantity` or `total_amount` re-derives the status.**
`loads_resync_payment_state` is an `AFTER UPDATE OF quantity, total_amount` row
trigger with `WHEN (old.quantity is distinct from new.quantity or
old.total_amount is distinct from new.total_amount)`. It calls sync, so a paid
load whose total goes up becomes partial, and lowering the total back to what was
paid makes it paid again, whichever app build made the edit. There is no
recursion: sync's own UPDATE sets only the three payment columns, which are not
in the trigger's column list, so it cannot re-fire it. An edit that changes
neither value does not run it, and sync skips an UPDATE that would change
nothing. The pgTAP suite counts the UPDATEs one edit produces (two when the
status really moves, one otherwise).

### The product name is frozen on the load (0027, 0028)

`loads.product_name` is copied from the product when the load is created and
never changes, so renaming a product or soft-deleting it leaves old loads, old
challans and old ledger rows showing the name they were sold under.

- Added with a backfill from `products` (a load's product is never hard-deleted:
  `loads_product_fk` is `ON DELETE RESTRICT`), then `NOT NULL` with a non-blank
  check. The backfill ran with the audit trigger switched off for that one
  statement, so it wrote no audit entries.
- No UPDATE grant. Readable like every other column.
- `create_load` copies it in the same lookup that validates the product and
  freezes the unit. Migration 0037 later appended the defaulted `p_labour_ids`
  argument, leaving one 16-argument overload; older 15-argument named calls
  still resolve because the final argument defaults to `{}`.
- A `BEFORE INSERT` trigger (`loads_freeze_product_name`) overwrites whatever name
  an insert carries, the way `loads_assign_challan_number` does for the challan
  number, because `INSERT` is table-level and a superuser could otherwise
  insert a load directly with any name. A product the caller cannot see (another
  quarry's, or soft-deleted) is refused with `P0002`, the same error
  `create_load` gives.
- `customer_ledger()` (0028) reads `l.product_name` and no longer joins
  `products`, so a ledger row never loses its name and the app has no generic
  "Load" fallback.
- Reports, the dashboard and filters still group by `product_id` and show the
  live product name; only per-load displays (challan PDF, load detail, history
  tiles, truck tiles, ledger) use the frozen one.

### Load labour and dispatcher snapshots (0037, 0039)

`loads.labour_ids` and `loads.labour_names` are parallel arrays. Creation accepts
zero to 20 unique IDs. `private.freeze_load_labour` rejects nulls, duplicates,
soft-deleted labour and labour from another quarry, then resolves and freezes the
names in the submitted order. `loads.dispatcher_name` is overwritten on insert
with the creator's current `profiles.name`. Directly supplied names are never
trusted.

The snapshots do not follow later renames or soft deletes. Migration 0039
revokes `UPDATE(labour_ids)` from all client roles; `labour_names` and
`dispatcher_name` were never updatable. The trigger remains unchanged because
it owns insertion and keeps trusted maintenance writes internally consistent.
The app shows the stored names read-only on edit. A wrong crew follows the same
rule as a wrong product or rate: soft-delete the load and enter it again.

### The Padhaar amount belongs to the server (0032)

For `category = 'padhaar'` with both `quantity` and `rate` present,

```
amount = round(quantity * rate, 2)
```

in **numeric** arithmetic (`quantity` is `numeric(14,4)`, `rate` and `amount`
`numeric(14,2)`), half-up: 2.5 × 10.55 = 26.375 → 26.38 and 0.009 × 15 =
0.135 → 0.14. The app computes the same number with decimal arithmetic (H.1), so
the server normally changes nothing.

- **Trigger `expenses_padhaar_amount`**, `BEFORE INSERT OR UPDATE`, no column
  list, overwrites `NEW.amount` whatever the client sent, so the row an insert or
  update returns is the stored one. It has no column list on purpose: see
  "legacy rows" below.
- **Check `expenses_padhaar_amount_ck`** states the same rule as a second layer
  that still holds if the trigger is dropped or skipped (a restore with
  `session_replication_role = replica` skips triggers, not checks):
  `category <> 'padhaar' or quantity is null or rate is null or amount =
round(quantity * rate, 2)`. It was added `NOT VALID` by 0032 so that existing
  rows could not make the migration fail, and **has been validated by hand in
  production** after a pre-flight query (`alter table public.expenses validate
constraint expenses_padhaar_amount_ck`). A database built from the migrations
  alone, such as a fresh `supabase db reset`, still has it `NOT VALID`, but it is
  enforced for every insert and update either way.
- **Padhaar without a quantity or a rate** is exactly what 0018 left: both
  columns are nullable and must be positive when present, and with either one
  missing the amount is whatever was entered. The trigger and the check step
  aside for those rows. (Requiring both would be a separate decision: the check
  would block any edit of such a legacy row, soft-deleting it included.) The
  app's form already requires both.
- **Legacy rows.** A `NOT VALID` check is evaluated on every UPDATE of a row, so
  a legacy row with a wrong amount would be refused on its next write, even a
  soft delete. The trigger runs first and corrects the amount, so such a row is
  repaired the first time anything writes to it. That is a real change and is
  audited.
- Other categories are returned untouched, the audit trigger still skips an
  UPDATE that changes nothing (a wrong amount the trigger puts back nets out to
  no change), and the salary mirror only concerns `category = 'salary'`.

### Soft delete and restore

`soft_delete_<entity>(p_id)` and `restore_<entity>(p_id)` for all eight
entities: `product`, `customer`, `truck`, `labour`, `load`, `payment`,
`expense`, `salary_payment`.

These sixteen are **`SECURITY DEFINER`**, which is a departure from
invoker-everywhere and worth being explicit about. `deleted_at` / `deleted_by`
are in no UPDATE grant, and the UPDATE policies refuse both the live→deleted and
the deleted→live transition — that is precisely what stops a client faking a
delete or quietly resurrecting a row. A soft-delete RPC has to cross that line,
so it cannot be an invoker function without first opening the hole it exists to
close.

The privilege is fenced identically in every one:

- `private.require_superuser()` before anything is read or written;
- every statement carries `quarry_id = <caller's quarry>`, so definer rights
  cannot reach another tenant even with a guessed id;
- `set search_path = ''` and fully-qualified names, so no search_path trick can
  redirect a call;
- `EXECUTE` revoked from `public` and `anon`.

Restore is limited to the same 30-day window the Recently-deleted screen shows.
Because a definer function bypasses RLS, that window is re-checked in SQL rather
than left to the policy.

Cascades mirror what the offline repository did:

| Soft-deleting    | Also takes down                                    | Restore brings back                |
| ---------------- | -------------------------------------------------- | ---------------------------------- |
| a load           | its linked payments                                | both, then re-syncs payment status |
| a labour         | its salary history                                 | both                               |
| a salary expense | its mirrored salary payment (via the 0011 trigger) | both                               |
| a customer       | nothing                                            | —                                  |

Children are stamped with the parent's **exact** `deleted_at` (`now()` is the
transaction timestamp, so they match to the microsecond). Restore revives only
the children bearing that stamp, so a payment deleted separately last week stays
deleted when you restore a load today.

Two refusals that prevent inconsistent states:

- `restore_payment` refuses while its load is still deleted — the load's status
  would otherwise be computed from money attached to a row nobody can see.
- `soft_delete_salary_payment` / `restore_salary_payment` refuse on a _mirrored_
  row (one whose id matches an expense); the expense owns it. The UPDATE policy
  on `salary_payments` carries the same `not exists (… expenses …)` condition, so
  a mirrored row cannot be edited directly either.

### Reading deleted rows

`recently_deleted()` — superuser only, no arguments. One call returns every row
soft-deleted in the caller's quarry inside the retention window, across all
eight entities, newest first:

| Column                                        | Notes                                                                                                                                                                                                       |
| --------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `entity`                                      | `product`, `customer`, `truck`, `labour`, `load`, `payment`, `expense`, `salary_payment` — the suffix of the matching `restore_<entity>` function, so the UI can go straight from a row to its restore call |
| `tbl`                                         | the table name, for the audit-log cross-reference                                                                                                                                                           |
| `record_id`                                   | pass to `restore_<entity>(p_id)`                                                                                                                                                                            |
| `label` / `detail`                            | two display lines, already resolved (challan number, customer name, amount)                                                                                                                                 |
| `deleted_at`, `deleted_by`, `deleted_by_name` | who and when                                                                                                                                                                                                |

`deleted_by_name` is resolved server-side because `profiles` exposes only the
caller's own row, so the client cannot turn a `deleted_by` uuid into a person.

`SECURITY DEFINER`, for the same reason the restore RPCs are: the rows it
returns are invisible to the caller's own privileges by design. Fenced
identically — `require_superuser()` first, every branch filtered on the
caller's quarry, empty `search_path`, `EXECUTE` revoked from `public` and
`anon`.

### Salary mirror

A salary expense appears twice in the app: in Expenses, and in the labour's
salary history. The link is the shared id, exactly as
`_syncSalaryPaymentForExpense` did offline — `salary_payments.id = expenses.id`
identifies a mirror; a row whose id matches no expense was entered directly.

Implemented as an **AFTER INSERT OR UPDATE trigger on `expenses`**, not inside
an RPC. A trigger catches every path into the table — the RPCs, a direct
PostgREST insert, a soft delete, a restore, a fix applied by hand in the SQL
editor. An RPC only catches the path that remembers to call it. Because the
trigger also sees the soft-delete and restore updates,
`soft_delete_expense`/`restore_expense` contain no mirror-specific code at all.

Unlike the offline version, which dropped a stale mirror outright, this one
soft-deletes it: "no hard deletes" applies to the salary history too.

### Aggregates

| Object                           | Shape                                                                                               |
| -------------------------------- | --------------------------------------------------------------------------------------------------- |
| `v_customer_balances`            | live load totals − live payments linked to those loads; compatibility `opening_balance` is 0 (0049) |
| `v_daily_summary`                | per-day loads, sales, expenses, collections by method, credit outstanding, net profit               |
| `v_product_daily_breakdown`      | loads / quantity / amount per product per day                                                       |
| `sales_trend(p_days)`            | RPC, zero-filled daily totals, oldest first                                                         |
| `quarry_dashboard()`             | RPC, one row: outstanding, expenses, labour pay, loads, sales, overdue customers                    |
| `payments_summary(...)`          | RPC, filtered total and count for the Payments screen                                               |
| `expenses_summary(...)`          | RPC, filtered total and count for the Expenses screen                                               |
| `loads_summary(...)`             | RPC, filtered Sales History amount, quantity, count and sole `quantity_unit` (null if mixed)        |
| `customer_ledger(...)`           | RPC, one customer's loads and payments merged, ordered, paged, with running balance                 |
| `daily_report_range(from, to)`   | RPC, one zero-filled row per IST day plus an `is_total` row of exact sums; at most 31 days          |
| `product_report_range(from, to)` | RPC, loads / quantity / amount per product over the same range                                      |
| `v_truck_stats`                  | live load count and sales total per truck (trucks with at least one live load)                      |

### What the app reads (Step 7)

**At startup**: five requests, in parallel, master data only: `products`,
`customers`, `trucks`, `labour` and `salary_payments`. The app never reads the
whole `loads`, `payments` or `expenses` table, and holds none of them in memory.

**On screens**, per request:

| Screen / need                   | Server object                                                                                                               |
| ------------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| Dashboard                       | `quarry_dashboard()`, `v_daily_summary`, `v_product_daily_breakdown`, `sales_trend`, and a page of recent loads             |
| Reports (single day, today)     | `v_daily_summary`, `v_product_daily_breakdown`                                                                              |
| Reports (date range, from G.3)  | `daily_report_range(from, to)` and `product_report_range(from, to)`; the server refuses a range over 31 days                |
| Sales history, truck history    | `loads` pages of 20, ordered by `loaded_at desc, id desc`; Sales History also calls `loads_summary()` with the same filters |
| Load detail payment history     | `payments` pages of 20 plus one sentinel, filtered by `load_id`, ordered by `paid_at desc, id desc`                         |
| Payments, Expenses              | `payments` / `expenses` pages of 20 plus `payments_summary()` / `expenses_summary()`                                        |
| Customers list, payments picker | `v_customer_balances` (every customer, one call)                                                                            |
| Customer detail                 | `customer_ledger()` pages, `v_customer_balances` for one customer                                                           |
| Trucks                          | `v_truck_stats`                                                                                                             |
| Load, challan, expense detail   | one row by id                                                                                                               |
| Delete-customer dialog          | exact `count` of `loads` and `payments` for the customer, no rows                                                           |
| CSV export                      | keyset pages of loads / payments / expenses (`date desc, id desc`) and an exact count                                       |

Pages use `limit + 1` rows to detect the end without a count. Offset paging is
not stable against deletes between page fetches; see the known gaps.

The search and chips on the Customers, Trucks, Products and Labour lists filter
data already in memory and add no request; see `docs/batch-f-step5-filters.md`.

Two things make these correct rather than merely convenient:

**`with (security_invoker = true)` on every view.** A plain Postgres view runs
with its _owner's_ rights, so without this a view over `loads` would hand every
quarry's numbers to every caller and sail straight past the policies. Needs
PG15+; the project is on 17.

**`deleted_at is null` written out explicitly in every aggregate**, rather than
left to the SELECT policy. A superuser additionally has the recently-deleted
read policy, so leaning on the policy would mean a superuser's dashboard
silently counted deleted loads while a `user`'s did not.

Days are bucketed in **IST**, not UTC. A load entered at 00:30 in Kannur is
19:00 the previous day in UTC, so UTC bucketing would file a chunk of every
morning's work under yesterday — and the owner checks today's total against the
cash in the drawer. `private.app_timezone()` is the single definition, shared
with challan numbering.

`v_daily_summary` has no row for a day on which nothing happened. The app should
read a missing day as zeros, not as missing data. `sales_trend` is an RPC
precisely because a view cannot invent the zero rows.

**Report over a range (0033).** `daily_report_range(p_from, p_to)` returns one
row per IST calendar day from `p_from` to `p_to`, zero-filled, then one row with
`is_total = true` (`day` null) holding the exact sums of the days. Its figure
columns are named like `v_daily_summary`'s. `product_report_range` returns one
row per product for the same range, largest amount first. Both are
`SECURITY INVOKER`, so RLS narrows them to the caller's quarry; an admin gets
zeros. Both are refused with SQLSTATE `22023` when a date is null or infinite
(`Choose a start date and an end date`), when the end is before the start
(`The end date is before the start date`) or when the range covers more than 31
days inclusive (`A report can cover at most 31 days`). The limit lives in
`private.check_report_range`, so it holds for any client, not only the app. The
range is filtered on the bare timestamp columns (so the existing
`(quarry_id, <timestamp> desc)` indexes apply) and bucketed to IST afterwards.

**Sales History summary and load payment history (0034, 0036, 0038).**
`loads_summary(...)` repeats the page's customer, product, truck, payment
status, half-open date and challan/driver search predicates and returns exact
amount, quantity and count. `quantity_unit` is the unit only when every matching
row has the same unit; it is null for empty or mixed-unit results, so the app
labels those totals without inventing a unit. Load detail pages read only that
load's live payments in stable newest-first order. The partial
`idx_payments_load_paid_at_id` index matches `(quarry_id, load_id, paid_at desc,
id desc)` and excludes deleted and unlinked payments.

`credit_outstanding` is not a balance. For the loads sold on a day that are not
fully paid it is `total_amount − paid_amount` as the loads stand now, so it
changes when a later payment is recorded, and it leaves out opening balances and
payments not tied to a load. Over a range it reads "unpaid on the sales made in
this period, as of now". The customer balance is `v_customer_balances` and the
dashboard's `total_outstanding`.

### Reports data layer (Dart, G.2)

The app side of 0033 lives in `lib/features/reports/model/`:

- **`ReportRange`** (`report_range.dart`) is an inclusive pair of date-only IST
  days plus a `ReportPreset` (`today`, `yesterday`, `last7Days`, `thisMonth`,
  `custom`). `ReportRange.preset(preset, now:)` takes an **injected instant** and
  computes "today" in IST with a fixed **UTC+05:30** offset (no DST), never from
  the device zone — a phone set to Dubai still reports the quarry's day. Dates
  are held at UTC midnight so `dayCount` cannot be skewed by a DST-observing
  device. `validate()` mirrors `private.check_report_range` exactly and returns
  the same three messages (`Choose a start date and an end date`, `The end date
is before the start date`, `A report can cover at most 31 days`); the client
  refuses a bad range before any call, but the server stays the authority.
  `toRpcArgs()` formats `p_from`/`p_to` as `yyyy-MM-dd`.
- **`DailyReport` / `ProductReport`** (`daily_report.dart`, `product_report.dart`)
  parse the RPC rows. The total row is found by its `is_total` flag wherever it
  appears, never by position; a response with no total row is a `StateError`, not
  a silent zero. Numbers are parsed robustly from int, double or numeric string
  (`report_numbers.dart`).

`QuarryDataSource.readDailyReportRange` / `readProductReportRange` call the two
RPCs (`SupabaseDataSource`) or compute the same IST-bucketed, zero-filled,
soft-delete-excluding result from in-memory rows (`LocalDataSource`, demo mode);
both enforce the range rules. `QuarryRepository.fetchDailyReport` /
`fetchProductReport` validate the range first, then read — never cached, like
loads/payments/expenses — and de-duplicate identical in-flight requests for the
same range so two concurrent callers share one data-source call.

### Reports screen (Dart, G.3)

`lib/features/reports/view/reports_page.dart` (`ReportsPage`, reached from the
**More** tab, open to every signed-in quarry role including read-only) is the
date-range report. A chip row (Today, Yesterday, Last 7 days, This month,
Custom) selects a [ReportRange]; **Custom** opens `showDateRangePicker` whose
last selectable day is **today in IST**. The clock and the picker are injectable
so widget tests never touch the real date or dialog. A picked range longer than
31 days (or otherwise invalid) shows the server's exact message inline and does
**not** fetch, keeping the previous report on screen; days are IST throughout.
The screen fetches the daily and product reads together and shows a single
error-with-Retry state if either fails (never a half-filled screen); totals come
from `DailyReportTotals` (the unpaid figure labelled "Unpaid on these sales (as
of now)"), the day list runs newest-first with quiet days dimmed rather than
hidden, and product rows join the products master (a deleted product reads
"Removed product"). A sequence guard drops a late answer for a range the user
has moved away from, so only the current range may update the screen.

---

## 7. Audit log

`audit_log(id, quarry_id, actor_id, actor_name, action, table_name, record_id,
old_data, new_data, created_at)` with `action` one of `insert`, `update`,
`soft_delete`, `restore`. Indexed on `(quarry_id, created_at desc)` and
`(table_name, record_id)`.

Written by a `SECURITY DEFINER` AFTER trigger on all eight domain tables, so the
app has no say in what gets logged and no way to log something false:
`actor_id` is always `auth.uid()`, never a column or a parameter the client
controls. `actor_name` is denormalised so the trail stays readable after someone
is renamed. No-op updates are skipped.

The action is **derived from the `deleted_at` transition**, not taken on trust,
which is what makes a soft delete distinguishable from an ordinary edit:

| transition        | action        |
| ----------------- | ------------- |
| `null → not null` | `soft_delete` |
| `not null → null` | `restore`     |
| otherwise         | `update`      |

**Append-only**, three ways: no UPDATE or DELETE policy exists for anyone, and
`authenticated` is granted nothing but SELECT. Not even a superuser can edit or
prune their own trail. The single exception is an admin deleting a whole quarry
(`delete-quarry` → `admin_delete_quarry`, 0055): that quarry's trail goes with
it, in the same transaction. No other quarry's trail is touched.

**Who can read it:** a superuser, within their own quarry. A `user` fails the
`is_superuser()` test; an admin has no `quarry_id` so the tenant comparison is
never true. Nothing here ever holds a password or a token.

There is no DELETE trigger, because there is no hard delete to catch. A `DELETE`
run straight against the database by a project owner bypasses this and every
other safeguard; that is what the backups in phase 5 are for.

---

## 8. Challan numbering

`<prefix>-<year>-<nnnn>`, e.g. `LQ-2026-0042`. The prefix is per quarry
(`quarries.challan_prefix`, default `LQ`); the sequence is per quarry per year,
in `quarry_counters`.

Three pieces together make a number unforgeable and unique:

1. `quarry_counters` has **no grants and no policies**. The only way to get a
   number is `private.next_challan_number()`, which is `SECURITY DEFINER` and
   revoked from `authenticated`.
2. A **BEFORE INSERT trigger on `loads` always overwrites** whatever
   `challan_number` the client sent. So a superuser cannot mint their own even
   though they can insert loads directly, and `create_load` does not set it
   either — it omits the column entirely (NOT NULL is checked after BEFORE
   triggers run).
3. `unique (quarry_id, challan_number)` spans soft-deleted rows, so a deleted
   load keeps its number and it is never handed out again.

**Concurrency.** The allocation is a single
`insert … on conflict (quarry_id, year) do update … returning` statement. The
first writer for a (quarry, year) inserts; everyone else conflicts, blocks on
that row's lock, and increments once the first commits. Two simultaneous loads
get _n_ and _n+1_, never the same number. The unique constraint is the backstop.

**The year is IST**, so a load entered at 00:30 on 1 January lands in the new
year's sequence rather than the old one's.

> ⚠️ **Restoring a dump:** this trigger would renumber every load on the way
> back in. Restores must run with `set session_replication_role = replica;`,
> which disables normal triggers for the session. `docs/restore.md` (phase 5)
> covers this.

---

## 9. Edge Functions

Twelve functions, all `POST`, all `verify_jwt = true`. Every one calls
`requireAdmin(req)` first and returns **403** otherwise.

Consistent shapes:

```jsonc
// success
{ "data": { ... } }
// failure
{ "error": { "code": "forbidden", "message": "You do not have access to this" } }
```

`code` is one of `bad_request` (400), `unauthorized` (401), `forbidden` (403),
`not_found` (404), `conflict` (409), `server_error` (500), so the app can
branch on it without parsing prose. Unexpected errors are logged server-side and
reported as a bare "Something went wrong" — echoing a Postgres error would leak
table and constraint names. Request bodies are **never** logged, because
`create-user` and `reset-user-password` carry a password in them.

`requireAdmin` reads the role from **`profiles`, not from the `user_role`
claim**. The claim is correct when issued but it is a snapshot: an admin demoted
two minutes ago still carries `user_role: admin` until their token expires.
These functions can create accounts and reset passwords, so they check the live
row.

| Function              | Request                                                                                                                                                                          | Returns                                                                                                                                                                               |
| --------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `create-quarry`       | `{ name, address?, phone?, gstin?, challanPrefix?, firstSuperuser?: { name, phone, password } }`                                                                                 | `{ quarry, firstUser }`                                                                                                                                                               |
| `update-quarry`       | `{ quarryId, name?, address?, phone?, gstin?, challanPrefix? }`                                                                                                                  | `{ quarry }`                                                                                                                                                                          |
| `set-quarry-active`   | `{ quarryId, isActive }`                                                                                                                                                         | `{ quarry, usersAffected, sessionsRevoked }`                                                                                                                                          |
| `create-user`         | `{ name, phone, password, quarries: [{ quarryId, role }] }` (first = home; legacy `{ quarryId, role }` still accepted)                                                           | `{ user: { id, name, phone, role, quarryId, tempPassword, memberships }, warning }`                                                                                                   |
| `list-quarries`       | `{ includeInactive? }`                                                                                                                                                           | `{ quarries: [{ …, userCount, activeUserCount, superuserCount, todayLogCount, todaySales }] }`                                                                                        |
| `list-users`          | `{ quarryId? }` (omit for every account, admins included; with it, that quarry's members and their role there)                                                                   | `{ quarry?, users: [{ id, name, phone, role, isActive, createdAt, quarryId, quarryName, memberships: [{ quarryId, quarryName, role, quarryActive }], lastSignInAt, monthEntries }] }` |
| `change-user-role`    | `{ userId, role }`                                                                                                                                                               | `{ user, sessionsRevoked }`                                                                                                                                                           |
| `reset-user-password` | `{ userId, password }`                                                                                                                                                           | `{ userId, phone, tempPassword, sessionsRevoked }`                                                                                                                                    |
| `set-user-active`     | `{ userId, isActive }`                                                                                                                                                           | `{ user, sessionsRevoked, warning }`                                                                                                                                                  |
| `update-user`         | `{ userId, name?, quarries?: [{ quarryId, role }] }` (replaces memberships via `admin_set_user_quarries`; any change revokes sessions; legacy `quarryId?` moves the home quarry) | `{ user: { …, memberships }, sessionsRevoked, warning }`                                                                                                                              |
| `delete-user`         | `{ userId }` (never your own account or an admin)                                                                                                                                | `{ userId }`                                                                                                                                                                          |
| `delete-quarry`       | `{ quarryId }` (permanent: all data, its Activity Log and the accounts that belong to no other quarry, one transaction; other members are re-homed)                              | `{ quarryId, deleted: { loads, payments, …, audit_log, users, reassigned_users, bill_images } }`                                                                                      |

### Admin screens (phase 4)

The Flutter app's `admin` role (`lib/features/admin/`) calls all twelve of the
above through `supabase.functions.invoke` — never a direct table write, and
the service-role key never leaves this backend. **MFA is not implemented in
the app.** To require it for the admin account today, enrol a factor from the
Dashboard (Authentication → Multi-Factor) against the existing bootstrap
admin; there is no in-app enrolment flow yet.

### Decisions worth knowing

**`create-quarry` seeds no products.** Each quarry enters its own list. The app
has no built-in catalogue and `QuarryRepository.init()` purges demo data and
never re-seeds, so a default catalogue would put rows in front of the owner that
the offline app never had. The function creates the quarry row and initialises
`quarry_counters`, nothing else. Units are not a table: `products.unit` is a
column constrained to the five `MeasurementUnit` names (`pieces`, `truckLoad`,
`cubicFeet`, `cubicMetre`, `tonnes`), defaulting to `truckLoad`.

**Quarry GSTIN is optional and normalized at the admin boundary.** Create and
update accept empty or a structurally valid 15-character Indian GSTIN, trim and
uppercase it, and reject malformed values before writing. The database check is
the second layer. `list-quarries` returns it to admins; quarry superusers and
read-only users can read only their own GSTIN through the normal data API so the
login session and challan can show it.

**`role` can never be `admin`.** Platform admins come from the bootstrap script
only, so a stolen admin session cannot quietly mint more of them. An admin also
cannot change, reset or deactivate _another_ admin.

**Temp passwords are echoed back** so the admin screen can show them once and
the owner can be told. That is not a new exposure — the admin just typed it —
and it beats a password nobody knows.

**Account creation is compensated, not transactional.** Creating an auth user
and creating its profile are two services and cannot share a transaction. An
auth user with no profile is the worse failure shape: it can sign in, gets null
claims, sees nothing, and appears in no admin list. So if the profile insert
fails, the auth user is deleted again. Likewise `create-quarry` removes the
quarry it just made if the first superuser cannot be created — a quarry nobody
can sign in to is worse than no quarry.

**Deactivation closes three different windows.**

| Mechanism                    | Window it closes                                                                 |
| ---------------------------- | -------------------------------------------------------------------------------- |
| `profiles.is_active = false` | every query returns empty on the **next request** — the RLS helpers read it live |
| ban the auth user            | no new sign-in; refresh stops working                                            |
| `admin_revoke_user_sessions` | existing refresh tokens die **now**, not in ≤30 minutes                          |

`admin_revoke_user_sessions` deletes from `auth.sessions`. It is the one place
this schema touches a GoTrue-internal table, and it is `service_role`-only. It
exists because the admin API can only sign out a session given its JWT, which an
admin acting on someone else's account does not have. It is called best-effort:
if it ever breaks against a future GoTrue schema, deactivation still works
through the other two mechanisms and the response reports `sessionsRevoked: 0`.

**Deactivating a quarry does not touch `profiles.is_active`.** Setting it false
would be redundant — `private.current_quarry_id()` checks the quarry flag, so
everyone is already locked out — and it would destroy information. Reactivating
would then have no way to tell someone individually disabled last month from
someone merely caught by the quarry going offline, and would quietly let a
dismissed employee back in. So: deactivating flips the quarry flag, bans its
users and kills their sessions; reactivating unbans only users whose own
`profiles.is_active` is still true. `profiles.is_active` keeps meaning strictly
"this one person is disabled". Since 0057, deactivation bans only members with
no other active quarry; everyone else is signed out and keeps working in their
other quarries after signing in again.

**`reset-user-password` revokes sessions**, because changing a password in
GoTrue does not by itself invalidate refresh tokens already issued. For a reset
prompted by a suspected compromise, that distinction is the whole point.

---

## 10. Admin bootstrap

`scripts/bootstrap-admin.mjs`. One time per project, never through the app.

```powershell
$env:SUPABASE_URL = "https://txzlonfykslnpafzxomh.supabase.co"
$env:SUPABASE_SERVICE_ROLE_KEY = "<service role key>"
node scripts/bootstrap-admin.mjs --phone 9847000000 --name "Owner name" --password "<at least 8 chars>"
```

Plain `fetch` against the Auth Admin API and PostgREST, so there is nothing to
install. It creates the auth user (`<phone>@laterite.app`, `email_confirm: true`)
and the `profiles` row with `role = 'admin'` and `quarry_id = null` — the null
quarry is exactly what keeps an admin out of every quarry's operational data,
and the check constraint on `profiles` enforces the pairing. If the profile
insert fails it deletes the auth user again rather than leaving a half-made
account. Re-running it for an existing phone stops without changing anything.

This is a script and not a feature on purpose: sign-ups are disabled, the app
never calls `signUp`, and `create-user` refuses the `admin` role, so no path
through the running system can produce an admin. The only way is to hold the
service-role key.

Afterwards: clear `SUPABASE_SERVICE_ROLE_KEY` from the shell, sign in, and
**enable MFA** on the account (Dashboard → Authentication → Multi-Factor, then
enrol from the app). It can create quarries, create users and reset passwords
across the whole platform; a password alone is thin protection for that.

---

## 11. Secrets

| Secret                 | Lives in                                      | Never in                                                               |
| ---------------------- | --------------------------------------------- | ---------------------------------------------------------------------- |
| anon / publishable key | the app, via `--dart-define`                  | — (safe to ship; useless without a session, every table is behind RLS) |
| service-role key       | Edge Function secrets only                    | the Flutter app, any repo, any APK                                     |
| DB connection string   | the backup scheduler's secrets                | the app, the repo                                                      |
| backup encryption key  | the scheduler's secrets, private half offline | everywhere else                                                        |

`.env.example` is the committed template. `.env` is gitignored. If a
service-role key ever reaches a repo or a build, rotate it immediately.

---

## 12. Backups

Pro keeps **7 days of daily backups**, taken by Supabase and restorable from the
dashboard (same project only — see `docs/restore.md`'s "Restoring from a
Supabase Pro daily backup" section). On top of that, phase 5 adds our own
encrypted daily export to storage outside Supabase, because a Supabase-side
problem (account loss, accidental project deletion, a bad migration pushed to
prod) is exactly the case their own backups cover least well — if the account
or project itself is gone, there is no dashboard left to click "restore" in.

### What is backed up

`.github/workflows/backup.yml` runs `pg_dump` directly against the hosted
project (Session pooler, port 5432 — the IPv4-compatible connection string
GitHub's runners need; Dashboard → Connect → "Session pooler" tab) once a
day:

| Scope                           | What                | Why                                                                                                                                                                                                                                       |
| ------------------------------- | ------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `public` schema                 | schema **and** data | every table, view, RPC, RLS policy, trigger, grant this app owns — the operational data and everything that protects it                                                                                                                   |
| `private` schema                | schema **and** data | the RLS helper functions (`require_superuser()`, `current_quarry_id()`, ...) that `public`'s policies and RPCs call directly — without these, restoring `public` alone leaves every policy and RPC referencing functions that don't exist |
| `auth.users`, `auth.identities` | data only           | phone, hashed password, identity linking — so logins survive a restore                                                                                                                                                                    |

**Deliberately excluded**, and why: every other schema in the project is
Supabase-managed, not ours — `storage`, `extensions`, `graphql`,
`graphql_public`, `vault`, `pgsodium`, `realtime`, `supabase_functions`,
`supabase_migrations`, `net`, `pgbouncer` (the exact list is printed by the
workflow's own `information_schema.schemata` query every run, so this is
never a stale, point-in-time guess). None of them hold anything this app
wrote apart from bill photos: the `bill-images` bucket's **files are not in this
export** (`pg_dump` holds no Storage objects), so they rely on Supabase's own
Storage durability until a file backup is added. There is no
`pg_net`/`pg_cron`/Vault usage anywhere in the migrations, and no custom
Postgres roles. Restoring platform-managed schemas into a _different_ project
risks corrupting its own plumbing rather than helping. `auth`'s other tables
— `sessions`, `refresh_tokens`, `mfa_*`, `flow_state`, `one_time_tokens` — are
live session/security state, not data worth keeping: restoring an old,
since-revoked refresh token into a new project would make it valid again,
which is a security regression dressed up as a backup feature. Everyone
re-authenticates after a real disaster restore regardless.

The client version matters: an older `pg_dump` than the server can silently
fail to dump newer catalog features. The workflow detects the server's
version first and installs the matching major-version client from the
official PGDG apt repository before dumping — never trusts whatever client
version the runner image happens to ship.

### Encryption, storage, retention

- Encrypted with [`age`](https://github.com/FiloSottile/age) (public-key)
  immediately after gzip, before the file ever leaves the GitHub Actions
  runner. Only the **public** key lives in a GitHub secret; the private key
  is offline (password manager + one offline copy) and never touches this
  repository, this project, or any CI log. Losing it means losing every
  backup — there is no recovery path around that, by design.
- Stored outside Supabase, in an S3-compatible bucket (Cloudflare R2 by
  default — free 10 GB, zero egress fees, which matters when a restore drill
  downloads a file back). The **bucket is private** and the API token used
  to reach it is scoped to that one bucket only. The endpoint is configurable
  (`S3_ENDPOINT_URL`), so swapping to any other S3-compatible provider needs
  no workflow changes, only different secret values.
- Filenames: `laterite-<UTC timestamp>.sql.gz.age`, e.g.
  `laterite-2026-10-29T0000Z.sql.gz.age`.
- Retention (`scripts/backup/prune-backups.mjs`, run with `--apply` only by
  the CI workflow — a plain run without flags is always a dry run): the 30
  most recent daily files, plus the 12 most recent first-of-month files.
  Never deletes anything when fewer than 3 backups exist, and never deletes
  the single newest file under any circumstance — both checked explicitly in
  code, not just implied by the retention math.

### Alerts

- GitHub's own failure email on any workflow failure (default behaviour for
  the repo owner — no extra setup).
- A **dead-man's-switch** via [healthchecks.io](https://healthchecks.io): the
  workflow pings a check URL after a successful upload is verified, and
  separately pings `<url>/fail` immediately if any step in the job fails
  (connection refused, project paused, dump too small, upload failed, ...) —
  faster than waiting for the timeout below. healthchecks.io itself alerts by
  email if **no ping arrives within 36 hours**, which is the case a workflow
  failure email cannot cover: a run that never starts (schedule misfires,
  GitHub outage, the workflow file itself breaks) cannot report its own
  absence from inside the job.
- If the dump step fails because the project is paused (free-tier projects
  pause after a week of inactivity) or unreachable, the log says so
  explicitly rather than failing on an unexplained `psql` error.

### Key rotation

Rotating the age keypair: generate a new one, update the
`BACKUP_AGE_PUBLIC_KEY` GitHub secret, and keep the **old private key**
until every backup encrypted with the old public key has aged out of
retention (13 months covers the longest-lived monthly file) — otherwise
those older files become permanently unreadable the moment the old key is
discarded. Rotating the R2/S3 API token or the `SUPABASE_DB_URL` password:
generate the new credential first, update the GitHub secret, confirm the
next scheduled or manual run succeeds, then revoke the old credential — in
that order, so there is never a window with no working credential at all.

### When PITR would be worth it

PITR is a paid add-on and is deliberately **not** enabled — it would blow the
Rs 0–100/month budget this phase targets. It becomes worth revisiting when
either is true:

- the quarry is busy enough that a day of re-entry is more than a few hours of
  work, or
- losing one day of entries is simply unacceptable to the owner — challans are
  given to drivers, so a lost day means a ledger that cannot be reconstructed
  from paper.

Until then the exposure is "up to 24 hours of entries since the last daily
export", recovered by re-keying from the challan book.

### Before the first real quarry

- [ ] Upgrade the project to Pro (daily Supabase-side backups; free-tier
      projects also pause after inactivity, which would otherwise stop both
      the app and this backup job).
- [ ] Confirm Supabase's own daily backups are appearing: Dashboard →
      Database → Backups.
- [ ] Confirm this workflow has run at least once successfully
      (`.github/workflows/backup.yml`, Actions tab) and that the
      healthchecks.io check shows **green/up**, not just "no alert yet".
- [ ] Confirm at least one restore drill (`docs/restore.md`) has been run
      and logged.

---

## 13. Running it locally

### Database

```powershell
supabase stop
supabase start
supabase db reset          # re-runs all 39 migrations from scratch
```

`supabase db reset` applying cleanly means the SQL is valid, but it proves
nothing about the policies — a reset runs as `postgres`, which bypasses RLS.
Behaviour has to be checked as `authenticated` with a real JWT, which is what
`node scripts/test-security.mjs` does — see **Tests** below.

### Edge Functions

Functions read `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` from the
environment. Locally the CLI injects them; `supabase start` prints the local
service-role key.

```powershell
supabase functions serve                     # all twelve, with hot reload
supabase functions serve create-quarry       # just one
```

Type-check before deploying (needs Deno installed; the CLI's bundler will also
catch errors at deploy time):

```powershell
deno check supabase/functions/**/*.ts
deno fmt --check supabase/functions
```

### Deploying

```powershell
supabase db push                             # migrations to the hosted project
supabase functions deploy                    # all functions
supabase functions deploy create-quarry      # one function
```

Edge Functions get `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` automatically
on the hosted project — do not set them as secrets by hand.

### Tests

Two suites. They are split by what they can honestly prove, not by taste.

```powershell
supabase test db                      # 230 pgTAP assertions
node scripts/test-security.mjs        # 394 behavioural assertions
```

Both must be green. Current state: **624 passing, 0 failing, 0 skipped** (the
behavioural run with `supabase functions serve` running).

The pgTAP count is four files: `01_structure.sql` (68, catalog-wide shape,
including the exact load update grant, 0039 crew cap and both payment paging
indexes), `02_batch_h_integrity.sql` (79, frozen product name, the 16-argument
single `create_load`, compatibility of the old named call, DEFINER sync and
locks), `03_padhaar_amount.sql` (36, Padhaar trigger/check and legacy rows) and
`04_daily_report_range.sql` (47, report range limits and totals).

The Flutter side has its own suite (`flutter test`, currently 1,071 tests) with
mocked-HTTP tests for every request shape, rollback and gate tests for every write, and `startup_audit_test.dart`, which fails if the app ever
reads loads, payments or expenses at startup again.

**`supabase/tests/database/01_structure.sql`** asserts the _shape_ of the
schema against the catalog, which is legitimate work for `postgres` because it
reads metadata rather than data. Its value is being blanket: it asserts over
_every_ table, view and function, so it catches the mistake a behavioural suite
structurally cannot — a future migration adding a table and forgetting to
revoke the Supabase default grants, or adding a view without
`security_invoker`, or granting `UPDATE` on `deleted_at`. A behavioural test
only notices once someone writes a test for the new table.

**`scripts/test-security.mjs`** drives the real stack end to end — GoTrue login
→ access token → PostgREST → RLS → RPCs → Edge Functions — as the
`authenticated` role with **real JWTs from real sign-ins**. Running these as
`postgres` would prove nothing: it has `BYPASSRLS`, so a policy that denies
everything and one that denies nothing look identical from there. Even
`set request.jwt.claims` would skip GoTrue, the access-token hook and
PostgREST's role switching — exactly the chain the app depends on.

A side effect worth knowing: the HTTP statuses and SQLSTATE codes asserted there
are the ones phase 3 has to branch on, so the suite doubles as the contract for
the app's error handling. Denials are consistently **401/403 with SQLSTATE
42501**.

What it proves:

| Group             | Assertions                                                                                                                                                                                                                                                                               |
| ----------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Access-token hook | claims carry role and quarry from `profiles`; admin's `quarry_id` is null                                                                                                                                                                                                                |
| Tenant isolation  | A reads only A, on all 8 tables; guessing B's id yields nothing; A cannot update B's rows, insert into B, soft-delete B's rows, or reference B's product/customer from `create_load`                                                                                                     |
| Read-only `user`  | can read tables and views; refused on INSERT and UPDATE for all 8 tables, on all 3 write RPCs, and on all 16 soft-delete/restore RPCs                                                                                                                                                    |
| Admin blindness   | zero rows from all 8 tables, all 3 views, `audit_log` and `quarries`; `sales_trend` all zeros; writes and write RPCs refused                                                                                                                                                             |
| No hard delete    | superuser, `user` and admin all refused `DELETE` on a table and on `audit_log`, and the row survives                                                                                                                                                                                     |
| Soft delete       | invisible in lists, balances, daily summary and `sales_trend`; not even an explicit `deleted_at` filter reveals it; visible via `recently_deleted()` to a superuser only; challan number kept and never reissued; restore brings back the cascaded payment and re-syncs `payment_status` |
| Audit log         | insert/update/soft_delete/restore all recorded; actor is `auth.uid()`; tenant-isolated; invisible to `user` and admin; UPDATE and forged INSERT both refused                                                                                                                             |
| Deactivation      | flipping `profiles.is_active` alone locks a **live, unexpired token** out of every table and RPC on the next request; own profile stays readable so the app can explain why; same for a deactivated quarry; reactivation restores access with the same token                             |
| Concurrency       | 16 simultaneous `create_load` calls, no duplicate challan numbers, counter advances by exactly the number of successes; a client-supplied challan number is overwritten                                                                                                                  |
| Edge Functions    | admin gate holds for superuser and `user`; duplicate phone refused with no auth user created; a drifted auth user yields 409 not 500; `create-quarry` rolls the quarry back when the first superuser fails; no account created during the run lacks a profile                            |

Groups added for Batch F Step 7, each against the exact request the app sends:

| Group                                | Assertions                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| ------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Reads (dashboard through export)     | dashboard, summaries, balances, ledger paging, truck stats, keyset export, counts; tenant isolation and soft-delete exclusion on each                                                                                                                                                                                                                                                                                                                                                      |
| 21. Expense row writes               | insert with `quarry_id`; update without `id`/`quarry_id`/`created_at`; missing and soft-deleted rows answer no row; read-only and other-quarry refused; frozen columns refused; Padhaar `quantity`/`rate` survive; no-op update writes no audit entry; salary mirror equals an independent model through create, edit, move, category switch, clear and delete                                                                                                                             |
| 22. Load row writes                  | update returns the row; frozen columns refused; missing and soft-deleted rows answer no row; read-only and other-quarry refused; no-op update writes no audit entry; challan counter untouched by edits; `create_load` returns the reconciled status; an edit in the app's eight-column shape works, and a direct edit of `rate`, `unit` or the payment columns is refused (0031); soft delete cascades to payments                                                                        |
| 23. Payment writes                   | `record_payment` moves a load credit → partial → paid (overpayment and the 0.5 tolerance included); `soft_delete_payment` moves it back and returns the payment; already-deleted and unknown ids give `P0002`; read-only and other-quarry refused; a mirrored salary payment cannot be deleted directly and the message says why                                                                                                                                                           |
| 24. Batch H integrity (0027 to 0030) | `create_load` stores the product name; a rename or a soft delete of the product leaves old loads and ledger rows unchanged; `product_name` cannot be edited or planted by a direct insert; the payment RPCs behave as before with the DEFINER sync; `sync_load_payment_state` is unreachable through the API (404 or 406 for every role and header); raising a paid load's total makes it partial and lowering it settles it again; audit counts for a flip, a note-only edit and a repeat |
| 25. Locked columns (0031)            | a direct PATCH of each of `product_id`, `rate`, `unit`, `payment_status`, `paid_amount`, `payment_method` is refused with 42501 and the row is unchanged; the same for a reader, another quarry and anon; an old-build full edit body is refused as a whole; the eight editable columns still work together; `create_load`, `record_payment`, the payment soft-delete and restore, `soft_delete_load` / `restore_load` and a total edit still work; every column of `payments` refused     |
| 26. Padhaar amount (0032)            | the server stores `round(quantity * rate, 2)` whatever the client sent (26.375 → 26.38, 0.009 × 15 → 0.14), on insert and on update; other categories untouched; category switches; padhaar without quantity or rate keeps its amount; zero quantity or rate still refused; audit rows for a no-op, a netted wrong amount and a real change; `expenses_summary` sums the server's amounts; salary mirror and soft delete unaffected                                                        |
| 27. Date-range reports (0033)        | 31-day limit, zero-filled days and total row, IST boundaries, product parity, soft-delete exclusion and tenant isolation                                                                                                                                                                                                                                                                                                                                                                   |
| 28. Labour/GSTIN/summary/history     | ordered frozen labour names and dispatcher, every invalid crew case and 20-ID cap, all three direct PATCH refusals, old create call compatibility, exact `loads_summary` predicate parity and units, stable per-load payment pages, GSTIN validation/check/list/tenant reads (0034–0039)                                                                                                                                                                                                   |

Notes on the deactivation and compensation groups:

- The deactivation test deliberately **does not** call
  `admin_revoke_user_sessions` or ban the user. It flips `profiles.is_active`
  and nothing else, which is the "session revocation failed" case: the token is
  still live and valid, and the suite asserts the lockout anyway. That is the
  property the live-reading RLS helpers exist to provide.
- The compensation branch where the _profile insert itself_ fails cannot be
  forced from outside without racing, so it is covered two ways instead: the
  reachable failure modes are tested directly (duplicate phone, drifted auth
  user, `create-quarry` rollback), and an invariant check at the end asserts
  that no account created during the run ended up without a profile.

The behavioural suite refuses to run against anything that is not localhost
unless passed `--allow-remote`; it creates accounts, deactivates users and
hard-deletes its own fixtures. Fixtures are tagged `ZZTEST-<run>` and removed
in a `finally`, so it is re-runnable without a `db reset`.

### Known gaps

- The access-token hook must be enabled in the dashboard (§1). Until it is, the
  JWT has no `user_role`, so admin routing and the Edge Functions do not work.
  RLS is unaffected.
- Bill photos (bucket `bill-images`, 0056) are not included in the nightly
  encrypted export, which dumps the database only.
- A superuser can still edit a non-mirrored `salary_payments` row directly;
  mirrored ones are blocked by policy and by the RPCs.
- The Edge Function TypeScript has no type-check step in CI. `supabase functions
serve` surfaces errors on first request, and `deno check` covers it locally,
  but nothing enforces it.
- The behavioural suite needs the local stack up and `supabase functions
serve` for its Edge Function assertions. If functions are absent those
  assertions are skipped rather than failed, so a green run with skips is not a
  full pass — check the `skipped` count.
- Nothing yet tests the hosted project. Both suites target local only.
- **App builds older than H.1 cannot save a load edit.** They send the six
  locked columns in the update body, and since 0031 the server refuses the whole
  request (403, `42501`). The fix is updating the app; there is no minimum
  version gate. See `docs/batch-h-integrity.md`.
- **A load's `total_amount` is not forced to `quantity × rate`.** The form
  proposes a whole-rupee total and the owner may type a load price instead, so
  the server stores what it is sent (it only requires `>= 0`). Editing the
  quantity or the total re-derives the payment status (0030), but nothing
  recomputes the total itself.
- **The CSV export of loads has no `product_name` column**, only `product_id`.
- **The `payments_update_superuser` policy is still defined** although no role
  can UPDATE `payments` any more. Harmless, kept on purpose.
- **Offset paging can skip a row** that is deleted between two page fetches of
  the same list (loads, payments, expenses, the customer ledger) until the list
  is reloaded. Export uses keyset paging and is not affected.
- **Labour and its salary history load fully at startup**, and the customers
  list, the payments customer picker and `v_truck_stats` each read every row in
  one call. Fine at current size; page them if a quarry grows well past hundreds.

---

## 14. Production deploy checklist

Target: `txzlonfykslnpafzxomh` (Mumbai, `ap-south-1`). Run the steps in order.

**Pre-flight.** Both suites green locally and the functions type-check:

```powershell
supabase test db                      # 171 passing
node scripts/test-security.mjs        # 335 passed, 0 failed, 0 skipped
deno check supabase/functions/**/*.ts
supabase link --project-ref txzlonfykslnpafzxomh
```

Commit first. There are no down migrations — see _Rollback_ at the end.

### 1. Push the schema

```powershell
supabase db push
```

Lists the pending migrations and asks to confirm. On a fresh project this
applies all thirty-two, `0001` → `0032`.

This pushes **migrations only**. It does not carry over any auth setting:
`supabase/config.toml` configures the _local_ stack, and a hosted project takes
its auth config from the dashboard. That is step 4, and skipping it is the most
likely way for this deploy to look fine and not work.

### 2. Deploy the Edge Functions

```powershell
supabase functions deploy
```

Deploys all twelve. `_shared/` is skipped automatically — a leading underscore
marks it as not-a-function, which is why the shared modules live there.

`verify_jwt` comes from `config.toml`, where all twelve are set to `true`:

```toml
[functions.create-quarry]
verify_jwt = true
```

Worth knowing: Supabase is
[moving away from implicitly forcing JWT verification](https://github.com/supabase/supabase/blob/master/apps/docs/content/guides/functions/auth.mdx)
— the flag stays supported and default-on, but functions are now expected to
own their auth check. Ours already do. `requireAdmin()` verifies the token with
`auth.getUser()` and then reads the role from the `profiles` table, so
`verify_jwt` is the outer gate rather than the only one, and a change in that
default cannot silently open these functions up. (Content rephrased for
compliance with licensing restrictions.)

Verify: Dashboard → Edge Functions should list twelve. Step 6 checks all twelve
over HTTP.

### 3. Edge Function secrets

**Nothing to set.** The functions read only `SUPABASE_URL` and
`SUPABASE_SERVICE_ROLE_KEY`, and the platform injects both automatically.

Do **not** try to set them by hand. Names beginning with `SUPABASE_` are
[reserved](https://github.com/orgs/supabase/discussions/41834) and the attempt
is rejected with _this is a reserved secret and cannot be changed_.

```powershell
# Do NOT do this:
# supabase secrets set SUPABASE_SERVICE_ROLE_KEY=...
```

The service-role key belongs in exactly two places: the Edge Function runtime
(where the platform puts it) and your own shell for step 5. Never in the app,
never in `--dart-define`, never in the repo.

### 4. Dashboard settings (manual)

These live in the Auth service, not in Postgres, so no migration can set them.

| Where                                               | Setting                             | Value                                                |
| --------------------------------------------------- | ----------------------------------- | ---------------------------------------------------- |
| Authentication → Hooks                              | Customize Access Token (JWT) Claims | **enable**, select `public.custom_access_token_hook` |
| Authentication → Sign In / Providers → Email        | Enable email provider               | **ON**                                               |
| Authentication → Sign In / Providers → Email        | Confirm email                       | **OFF**                                              |
| Authentication → Sign In / Providers → User Signups | Allow new users to sign up          | **OFF**                                              |
| Authentication → Sign In / Providers → Phone        | Enable phone provider               | **OFF**                                              |
| Authentication → Sign In / Providers                | Allow anonymous sign-ins            | **OFF**                                              |
| Authentication → Sessions                           | Access token (JWT) expiry           | **1800** seconds                                     |

Two of these fail quietly, which is why step 6 reads all of them back:

- **The hook.** If it is off, nothing errors. Tokens simply arrive with no
  `user_role`, admin routing breaks, and every Edge Function returns 403. RLS
  keeps working, because the policies re-read `profiles` live and never trust
  the claim — so the database looks healthy while the app does not.
- **Email provider ON with sign-up OFF.** Two different switches; the one that
  sounds like it controls registration controls the provider. See §1 for the
  full explanation and the upstream issue.

If your CLI version supports `supabase config push`, it can apply the auth
block from `config.toml` instead of clicking through. Either way, confirm with
step 6 rather than by eye — it reports what the running service is actually
doing.

### 5. Create the first production admin

A fresh, strong password — not the one used locally.

```powershell
$env:SUPABASE_URL = "https://txzlonfykslnpafzxomh.supabase.co"
# Read-Host keeps the key out of your command history:
$env:SUPABASE_SERVICE_ROLE_KEY = Read-Host "service-role / secret key"
node scripts/bootstrap-admin.mjs --phone 98470XXXXX --name "Your Name" --password "<new strong password>"
```

Take the key from Dashboard → Project Settings → API Keys. Then clear it:

```powershell
Remove-Item Env:SUPABASE_SERVICE_ROLE_KEY
```

The script creates the auth user (`<phone>@laterite.app`, confirmed) and the
`profiles` row with `role = 'admin'` and `quarry_id = null`. Re-running it for
an existing phone changes nothing. If the profile insert fails it removes the
auth user again, so a half-made admin is not a state you can end up in.

**Enable MFA on this account** (Dashboard → Authentication → Multi-Factor, then
enrol from the app). It can create quarries, create users and reset passwords
across the whole platform; a password alone is thin protection for that.

### 6. Smoke test

```powershell
$env:SUPABASE_URL = "https://txzlonfykslnpafzxomh.supabase.co"
$env:SUPABASE_ANON_KEY = "<publishable / anon key>"
$env:SMOKE_ADMIN_PHONE = "98470XXXXX"
$env:SMOKE_ADMIN_PASSWORD = Read-Host "admin password"
node scripts/smoke-production.mjs
```

49 checks, in four groups:

| Group              | Proves                                                                                                                                                                                                                                                                                                          |
| ------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Auth configuration | all five settings from step 4, read back from `GET /auth/v1/settings` — the live values, not what you think you clicked                                                                                                                                                                                         |
| Anon lockout       | the key that ships inside the app opens nothing: refused on all 8 tables, `audit_log`, `quarries`, `profiles` and all 3 views; cannot call `recently_deleted()`; `private.*` is a 404                                                                                                                           |
| Edge Functions     | all twelve are deployed and reject a forged token (404 = not deployed, 200 = accepting forged tokens)                                                                                                                                                                                                           |
| Admin path         | sign-in works; the **hook is on** (`user_role` claim present); token expiry ≤ 30 min; all 8 tables, 3 views and `audit_log` exist _and are empty for an admin_; `recently_deleted()` and `sales_trend()` are deployed; `list-quarries` and `list-users` run, which also proves the service-role env is wired up |

The admin group is skipped if `SMOKE_ADMIN_PHONE`/`SMOKE_ADMIN_PASSWORD` are
unset, so groups 1–3 can be run straight after step 4 to catch a bad dashboard
config _before_ creating the admin. Then run it again with credentials.

**Why it is safe against production.** It creates nothing and deletes nothing.
Every request is a GET, a POST to a read-only RPC or read-only Edge Function,
or a probe designed to be rejected and therefore unable to reach a write path.
It never asks for the service-role key — so nothing it does can bypass RLS,
even by accident. The only server-side state it creates is a login session for
the admin, exactly as opening the app would, and it signs that out before
exiting.

> **Never run `scripts/test-security.mjs` against production.** It creates
> quarries, users and loads, deactivates accounts and hard-deletes its
> fixtures. It refuses any non-localhost target unless given `--allow-remote`;
> do not give it that.

### 7. Point the app at production

As of phase 2:

```powershell
flutter build apk --release `
  --dart-define=SUPABASE_URL=https://txzlonfykslnpafzxomh.supabase.co `
  --dart-define=SUPABASE_PUBLISHABLE_KEY=<publishable key>
```

Only the publishable key goes into the build — the parameter name in
`Supabase.initialize()` itself is `publishableKey`, and that is also the
`--dart-define` name `SupabaseConfig` reads (`lib/core/network/supabase_config.dart`).
It is designed to ship: on its own it opens nothing, as group 2 of the smoke
test demonstrates. `DATA_SOURCE` is omitted here on purpose — Supabase is the
default; pass `--dart-define=DATA_SOURCE=local` only for local/demo data
(sign-in is still real either way).

### Rollback

`supabase db push` is forward-only — there are no down migrations. To undo a
schema change, write a new migration. Before the first push the project is
empty, so the fallback at that point is to reset the project rather than to
revert.

Functions roll back by redeploying: `supabase functions deploy <name>`.
Previous versions are listed in the dashboard.

Dashboard auth settings are reverted by hand, and step 6 tells you the current
state at any time.

### After going live

Phase 5 is still outstanding and matters here: Pro gives 7 days of Supabase
daily backups, but there is no off-Supabase export yet, and no alert if one
stops happening. Until that is in place the exposure is "a Supabase-side
problem, or a bad migration pushed to prod, with only the dashboard backups to
fall back on". See §12.
