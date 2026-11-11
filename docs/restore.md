# Restore drill — Laterite Quarry

How to get from an encrypted backup file back to a working, signed-in-able
Supabase project. Read this once end to end before you need it urgently.

See `docs/backend.md` §12 for what is backed up, where, and why. This
document is the "what do I actually type" counterpart to that.

> **Nothing in this document should ever be run against the production
> project** except step 6 of the deploy checklist (`docs/backend.md` §14),
> which already exists and is unrelated to this drill. A restore drill always
> targets a **second, throw-away** Supabase project, created for the drill and
> deleted afterward (§4 below).
>
> **`scripts/test-security.mjs` must never be pointed at a restore-drill
> project or at production.** It creates quarries, users and loads,
> deactivates accounts, and hard-deletes its own fixtures — it refuses any
> non-localhost target unless given `--allow-remote`. Do not give it that
> flag here. `scripts/smoke-production.mjs` (read-only) is what step 5 below
> uses instead.

---

## 0. What you need before starting

- The age **private** key (the one that never left your machine/password
  manager — see the key-generation walkthrough). Without it, every backup
  file is permanently unreadable; there is no recovery path around this.
- The latest (or a chosen) `laterite-<timestamp>.sql.gz.age` file, downloaded
  from the bucket.
- The Supabase CLI, logged in (`supabase login`).
- PowerShell, `age`, and `gzip` available locally. (`age` for Windows:
  https://github.com/FiloSottile/age/releases — grab `age.exe`; gzip ships
  with Git for Windows, or use `7z x` on the `.gz` instead if you don't have
  it.)

---

## 1. Download and decrypt a backup

```powershell
# Pick the file you want — this lists what's in the bucket, newest last.
aws s3 ls "s3://$env:S3_BUCKET/" --endpoint-url $env:S3_ENDPOINT_URL

aws s3 cp "s3://$env:S3_BUCKET/laterite-2026-10-29T0000Z.sql.gz.age" . `
  --endpoint-url $env:S3_ENDPOINT_URL

# Decrypt with the PRIVATE key (path to wherever your offline copy lives —
# never type the key itself on the command line).
age -d -i C:\path\to\laterite-backup-key.txt `
  -o laterite-2026-10-29T0000Z.sql.gz `
  laterite-2026-10-29T0000Z.sql.gz.age

# Unzip to plain SQL.
gzip -d laterite-2026-10-29T0000Z.sql.gz
# You now have laterite-2026-10-29T0000Z.sql
```

**Load order, and why it's already handled for you.** The file is a
concatenation of two `pg_dump` runs, in this exact order:

1. `auth.users` + `auth.identities` data only.
2. `public` + `private` schema **and** data.

That order is not optional: `public`'s data (`profiles`, `audit_log`, every
`deleted_by` column, ...) has foreign keys into `auth.users`, so those rows
must already exist before `public`'s data loads, or the restore fails on a
foreign-key violation. Because the workflow concatenates the file in that
order already, **restoring is just running the file once, top to bottom** —
you never need to split it or run two separate restores. This note exists so
nobody "helpfully" reorders it later.

---

## 2. Create a fresh Supabase project

Dashboard → New Project. Any region is fine for a drill (pick the same region
as production, Mumbai/`ap-south-1`, if you want the drill to be representative
of a real failover). Note the new project's **reference id** (the
`xxxxxxxxxxxxxxxxxxxx` in its URL) and its **database password** (you set
this when creating the project).

Get its **Session pooler** connection string the same way as production:
Dashboard → Connect → "Session pooler" tab.

---

## 3. Restore into it

```powershell
$env:NEW_DB_URL = "postgresql://postgres.xxxxxxxxxxxx:<password>@aws-0-ap-south-1.pooler.supabase.com:5432/postgres"

psql $env:NEW_DB_URL -f laterite-2026-10-29T0000Z.sql
```

Watch the output. A handful of harmless `NOTICE`s (e.g. `relation "..." already
exists, skipping` for anything the fresh project already provisioned) are
fine. A `FATAL` or repeated `ERROR` is not — stop and read it before
continuing; the most common cause is the connection string pointing at the
wrong project.

### Known limitation: default privileges for _future_ objects

Expect roughly a dozen `ERROR: permission denied to change default
privileges` lines, all for `ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN
SCHEMA public ...` statements. These come from migration
`0016_close_grant_gaps.sql`, which hardens what privileges a **new** object
in `public` gets automatically (nothing for `anon`/`authenticated`, instead
of Supabase's permissive default). `pg_dump` captures that setting and tries
to replay it; Supabase's hosted `postgres` role is not permitted to change
schema `public`'s default-privilege baseline on a project it didn't
provision from scratch via migrations, so the replay is refused.

**This does not affect anything that already exists.** Every table, view,
and RPC's actual grants — the three reporting views' `REVOKE`/`GRANT`, the
three write RPCs' `anon` revoke — are ordinary object-level ACLs, not
default-privilege rules, and they restore correctly. The errors above refer
only to objects that don't exist yet.

**Why it still matters for a real recovery (not this drill):** if this
restored project ever becomes production and a _future_ migration adds a
table or function without an explicit `GRANT`/`REVOKE`, it will arrive with
Supabase's permissive default — reachable by the shipped `anon` key —
instead of our hardened "nothing granted" default. For a drill, inert
(nothing new gets created). For a real disaster recovery, re-run `0016`'s
three `alter default privileges ...` statements by hand afterward (try the
Supabase SQL Editor if a direct `psql` connection refuses them too), and
treat every migration added after a real restore with the same discipline
the project already follows — explicit grants, never relying on the
default.

**The smoke test (step 4d) does not cover this gap.** It only checks grants
on objects that already exist, which is exactly what restored correctly —
a clean smoke-test run is evidence those are fine, not evidence the
default-privilege baseline came back too. The two are unrelated checks.

---

## 4. Re-apply what the dump does not carry

None of these live in Postgres, so no `psql` restore — real or theoretical —
could ever bring them back. They have to be redone by hand, every time,
against the new project.

### 4a. The access-token hook

Dashboard (new project) → Authentication → Hooks → Customize Access Token
(JWT) Claims → **enable** → select `public.custom_access_token_hook`.

Without this, tokens come back with no `user_role` claim: admin routing
breaks and every Edge Function returns 403, while RLS keeps working (the
policies re-read `profiles` live and never trust the claim) — so the database
looks healthy and the app does not. See `docs/backend.md` §4/§14.

### 4b. The other Auth dashboard settings

Same table as `docs/backend.md` §14 step 4, applied to the new project:

| Where                                               | Setting                    | Value            |
| --------------------------------------------------- | -------------------------- | ---------------- |
| Authentication → Sign In / Providers → Email        | Enable email provider      | **ON**           |
| Authentication → Sign In / Providers → Email        | Confirm email              | **OFF**          |
| Authentication → Sign In / Providers → User Signups | Allow new users to sign up | **OFF**          |
| Authentication → Sign In / Providers → Phone        | Enable phone provider      | **OFF**          |
| Authentication → Sign In / Providers                | Allow anonymous sign-ins   | **OFF**          |
| Authentication → Sessions                           | Access token (JWT) expiry  | **1800** seconds |

### 4c. Deploy the Edge Functions

The dump restores the _database_ — it never touches Edge Functions, which
live outside Postgres entirely.

```powershell
supabase link --project-ref <new-project-ref>
supabase functions deploy
```

Verify: Dashboard (new project) → Edge Functions should list all nine.

### 4d. Smoke test

```powershell
$env:SUPABASE_URL = "https://<new-project-ref>.supabase.co"
$env:SUPABASE_ANON_KEY = "<new project's publishable / anon key>"
$env:SMOKE_ADMIN_PHONE = "<an admin phone that was in the restored data>"
$env:SMOKE_ADMIN_PASSWORD = Read-Host "that admin's password"
node scripts/smoke-production.mjs
```

This is the same read-only script `docs/backend.md` §14 step 6 uses for a
normal deploy — it now doubles as proof the restore actually worked: the
auth config groups confirm step 4b landed, the admin-path group confirms the
hook (4a) and the data (3) both came back correctly.

---

## 5. Point the app at the restored project (drill only)

```powershell
flutter run `
  --dart-define=SUPABASE_URL=https://<new-project-ref>.supabase.co `
  --dart-define=SUPABASE_PUBLISHABLE_KEY=<new project's publishable key>
```

Sign in with an account that existed in the dump and look around. For a real
disaster recovery, this `--dart-define` pair is also what changes in whatever
builds/distributes the production APK — there is no other app-side config
pointing at a project.

---

## 6. Clean up

**Delete the drill project** once you're done (Dashboard → new project →
Project Settings → General → Delete project). A drill project is a full,
real Supabase project like any other — leaving it around is spending money
and surface area for nothing.

---

## Restoring from a Supabase Pro daily backup instead (Pro only)

This is a different, simpler recovery path for a narrower set of problems: it
only helps for _in-project_ corruption (a bad migration, an accidental mass
update/delete) within the last 7 days, on Pro. It does **not** help if the
problem is the Supabase account or project itself (deleted, locked,
inaccessible) — that is exactly what the off-Supabase export above exists
for.

Dashboard → Database → Backups → pick a daily backup → **Restore**. This
restores _in place_, into the same project — there is no "restore to a new
project" option for a dashboard backup on Pro (that requires the
paid PITR add-on's point-in-time restore, which is deliberately not enabled;
see `docs/backend.md` §12). Because it's in-place, it is also destructive to
whatever is in the project right now — Supabase will ask you to confirm.
Nothing to re-apply afterward: the access-token hook, Auth settings and Edge
Functions all live on the same project and are untouched by a dashboard
restore.

---

## Drill log

Repeat quarterly. Each row should be filled in honestly, including a failed
attempt — a drill that reveals a problem with the process is the point of
doing it before a real emergency.

| Date       | Backup file used                       | Target                                                  | Row counts matched production?                                                                                                                                                                                                                                                                                                                                                                        | Spot-checked                                                                                                                                                                       | Result  | Notes                                                                                                                                                                                                                                                                               |
| ---------- | -------------------------------------- | ------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 2026-11-11 | `laterite-2026-10-31T1442Z.sql.gz.age` | `ctjxaotnamhxukuxyjqa` (laterite-restore-drill, Mumbai) | ✅ Yes — exact match for all rows created before backup time (2026-10-31 14:42 UTC): quarries 3/3, customers 1/1, loads 2/2, expenses 0/0, labour 0/0, audit_log 38/38, auth.users 5/5, latest challan LQ-2026-0002/LQ-2026-0002. Post-backup-only differences accounted for (Churumala quarry: 12 loads, 6 customers, 7 expenses, 2 labour, 96 audit entries, 2 new accounts — all after 14:42 UTC). | 3 quarries with correct users/superusers; LQ-2026-0002 challan in both; `list-quarries` and `list-users` returning correct data; access-token hook confirmed via `user_role` claim | ✅ Pass | Smoke test: 50/50 passed, 0 failed (all 4 groups: auth config, anon lock-out, 9 Edge Functions, admin path). 12 expected `permission denied to change default privileges` errors during `psql` restore — known limitation (§3 above); no other errors. Drill project deleted after. |
