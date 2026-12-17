# Batch H: data integrity

**Status**: complete and live (app steps H.1 and H.2b, migrations 0027 to 0032).

**Goal**: make the books impossible to contradict. A load's product, name, rate,
unit and payment state are fixed once the load exists, money already received
cannot be edited in place, and the server, not the form, owns a Padhaar total.
Before this batch each of those could be changed by a form or a direct API call
without anything else moving, so a customer's ledger, the daily report and the
load screens could disagree.

`docs/backend.md` (§3, §5, §6, §13) holds the reference for the schema and the
tests. This document records the decisions and the order things shipped in.

---

## What changed

| Step | Where | What                                                                                                                                                                                                                                                                                                                                                                                     |
| ---- | ----- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| H.1  | app   | The load update sends only `customer_id`, `truck_id`, `driver_name`, `driver_phone`, `quantity`, `total_amount`, `notes`, `loaded_at`. The edit form shows product, unit, rate and the payment fields as read-only rows with a one-line hint. The Padhaar form rounds quantity to 4 decimals and works out the total in decimal arithmetic, half-up to 2, and previews the stored value. |
| H.2  | db    | `0027` `loads.product_name` (backfilled, NOT NULL, no UPDATE grant, BEFORE INSERT freeze trigger, `create_load` copies it). `0028` `customer_ledger()` reads it. `0029` `sync_load_payment_state` becomes SECURITY DEFINER with an authorization check. `0030` an edit of `quantity` or `total_amount` re-derives the payment status.                                                    |
| H.2b | app   | `LoadEntry.productName`, shown on the challan PDF, challan page, load detail, sales history, truck detail, the ledger and the locked row of the edit form. `updateLoad` re-reads the load by id and returns that row.                                                                                                                                                                    |
| H.3  | db    | `0031` revokes UPDATE on `loads.product_id`, `rate`, `unit`, `payment_status`, `paid_amount`, `payment_method` and on all of `payments`.                                                                                                                                                                                                                                                 |
| H.4  | db    | `0032` Padhaar `amount = round(quantity * rate, 2)` by trigger, plus `expenses_padhaar_amount_ck` (added `NOT VALID`, validated by hand in production).                                                                                                                                                                                                                                  |

---

## Decisions

### 1. What is locked, and why

| Locked after creation                                   | Why                                                                                                                                                                                                                                                                      |
| ------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `loads.product_id`, `rate`, `unit`                      | They are the identity and the frozen price of the sale. A load sold at 100 a tonne must not be quietly repriced, or moved to another product, by an edit.                                                                                                                |
| `loads.payment_status`, `paid_amount`, `payment_method` | They are a snapshot of the `payments` table. Edited directly they disagreed with it: a load edited to "paid" with no payment showed Paid but still owed, while balances (which read `payments`) said otherwise.                                                          |
| `loads.product_name`                                    | Copied when the load is created, so a renamed or soft-deleted product does not rename or blank old challans and ledger rows. Never had an UPDATE grant.                                                                                                                  |
| every `payments` column                                 | Money received is recorded by `record_payment` and retired or restored by `soft_delete_payment` / `restore_payment`. Editing an amount, a load link or a date in place would move a customer's balance without moving the load's status. The app never updated payments. |

**Still editable on a load**, exactly the eight columns the edit form sends:
`customer_id`, `truck_id`, `driver_name`, `driver_phone`, `quantity`,
`total_amount`, `notes`, `loaded_at`.

The `payments_update_superuser` policy from 0007 is left in place. It cannot be
reached without a grant, and it means a grant added by mistake still meets a
policy.

### Labour assignment is locked after creation

Migrations 0037 and 0039 apply the same correction rule to a load's crew. The
ordered labour IDs and their frozen names are set by `create_load`; the edit
form shows the names read-only and the eight-column update body sends none of
`labour_ids`, `labour_names` or `dispatcher_name`. A later labour rename or soft
delete does not rewrite the old load. If the wrong crew was assigned, soft-delete
the load and enter it again (or duplicate it and choose the right crew), exactly
like a wrong product or rate. The new load receives a new challan number.

### 2. A wrong product or rate is fixed by deleting the load and entering it again

There is deliberately no "change product" or "change rate" path. The edit form
says so ("To change payments, use Record payment. To fix the product or rate,
delete this load and enter it again.").

In practice: open the load, delete it (a soft delete: restorable for 30 days,
audited, and it takes the load's payments with it), then enter a new load, or
use **Duplicate** to prefill one, with the right product and rate, and record
the money again. Things to know:

- The new load gets a **new challan number**. The old number stays used and is
  never reissued, so a challan already handed to a driver must be replaced.
- The deleted load's payments are retired with it, so the customer's balance
  stays correct only once the new load and its payments are entered.
- The audit log keeps both loads, who deleted one and who created the other.

This was chosen over an in-place correction because every in-place path (change
the rate, move the product) has to decide what happens to the payments already
recorded against the load, and the delete-and-recreate path already has exactly
the right behaviour.

### 3. A load's total stays manual and whole-rupee

`total_amount` is **not** forced to `quantity × rate`. The form proposes
`quantity × rate` rounded to a whole rupee, and the owner may type a load price
instead (the field then reads "Manual load price"). The server stores what it is
sent and only requires it to be `>= 0`. A 1.5 × 55 load is stored as 83, not
82.5, and that is intended.

What Batch H does add is that editing `quantity` or `total_amount` re-derives
the payment status (0030), so a changed total can no longer leave a stale
"paid". Padhaar is different on purpose: its total is a pure
`quantity × rate`, so the server enforces it (decision 6).

### 4. Payment state is derived by one function, with its own authorization check

`private.sync_load_payment_state` is the only writer of the three payment
columns. It became SECURITY DEFINER (0029) because `create_load` and
`record_payment` are invoker functions and called it as `authenticated`, which
needed the very UPDATE grant 0031 removes. A definer function no longer borrows
the caller's rights, so it checks them: an authenticated caller must pass
`private.can_write_quarry(p_quarry_id)` (their own quarry, and a superuser), a
caller with no `auth.uid()` (service role, SQL) is allowed, and the load is
looked up with the quarry filter. It is in the `private` schema, which the API
does not expose, so it cannot be called from outside at all.

The re-derivation after an edit is a trigger (0030) rather than app code so that
it does not depend on which build made the edit. It fires only when `quantity`
or `total_amount` really changes and cannot recurse (sync's own UPDATE sets only
the payment columns).

### 5. The product name is frozen, with a backstop

`create_load` copies the name in the same lookup that validates the product, and
keeps its 15-parameter signature (an added parameter would create an overload,
which 0016 and older builds cannot cope with). A BEFORE INSERT trigger also
overwrites any name an insert carries, because INSERT is a table-level grant and
a superuser could otherwise plant any name with a direct insert. The backfill
ran with the audit trigger off for that one statement, so it did not write an
audit entry per load.

Reports, the dashboard and the filters keep using the live product list,
because they group by `product_id`.

### 6. Padhaar: the server owns the total, with a check that tolerates missing fields

`amount = round(quantity * rate, 2)` in numeric arithmetic, by a BEFORE INSERT OR
UPDATE trigger, so the row returned to the app is the stored one. The check
`expenses_padhaar_amount_ck` repeats the rule as a second layer:

```
category <> 'padhaar' or quantity is null or rate is null
  or amount = round(quantity * rate, 2)
```

- It **tolerates a null quantity or rate**, which is what 0018 left. A stricter
  check (`quantity is not null and rate is not null and ...`) would also block
  any edit of a legacy row without them, including soft-deleting it, because
  Postgres evaluates a `NOT VALID` check on every UPDATE of a row. The form
  already requires both, so new rows always have them.
- The trigger has **no column list**, so a legacy row with a wrong amount is
  corrected the first time anything writes to it (the check would otherwise
  refuse even its soft delete). That correction is audited.
- It was added `NOT VALID` so that old rows could not make the migration fail,
  then **validated by hand in production** after a pre-flight query. A database
  built from the migrations alone still has it `NOT VALID`; the rule is enforced
  on every write either way.

### 7. The answer to a load update is not trusted

The 0030 trigger runs after the UPDATE statement has built the row it returns,
so a `return=representation` answer can still carry the old payment status.
`QuarryRepository.updateLoad` therefore re-reads the load by id after a
successful update, returns that row, and notifies listeners once, after the
re-read. If the re-read fails, the edit is already saved, so listeners are still
told and the error is passed on.

---

## Shipping order

The rule was: the new app must work against the old database, and the new
database must work against the new app, so nothing is ever ahead of the other.

1. **H.1, app first.** The update body shrinks to the eight editable columns and
   the form locks the rest. A subset of the old body is accepted by the old
   grants, so this ships safely before any migration. Padhaar rounding also
   ships here, so new rows already carry the amount the server will compute.
2. **H.2, additive migrations (0027 to 0030).** A new column with a backfill, a
   `create_load` with the same signature, a ledger that reads the new column,
   a definer function and a trigger. Nothing here removes a grant or refuses a
   request that worked before, so installed builds keep working.
3. **H.2b, app.** Reads the frozen name (tolerating an empty one), re-reads after
   an update. It needed 0027 to be live for the name to be there.
4. **H.3, the lock (0031).** Last of the structural changes, only after the app
   that no longer sends the locked columns was in use, and only after 0029 made
   sync definer. Before it, revoking the grants would have broken
   `record_payment` for every payment against a load; the pgTAP suite runs the
   payment flows with the lock applied to prove that cannot happen.
5. **H.4, Padhaar (0032).** After the app rounds the same way the server does,
   so the trigger changes nothing for current builds. The check went in
   `NOT VALID` and was validated by hand once production data had been looked at.

Each migration was run against a fresh local database (`supabase db reset`),
`supabase test db` and `scripts/test-security.mjs` before it was pushed, and
dropping one revoke or the trigger on a local database was shown to fail tests.

---

## Known gap: builds older than H.1 cannot edit a load

Since 0031, an app build older than H.1 (one that still sends `product_id`,
`unit`, `rate` and the payment columns in a load edit) has its **whole edit
refused** by the server with **403 and SQLSTATE `42501`**, including the
editable fields in the same request, and the row is left exactly as it was. The
fix is to install a current build.

- There is **no minimum-version gate** in the app or the server, so nothing
  forces an old build to update.
- Everything else those builds do still works: creating loads, recording and
  deleting payments, soft delete and restore, every read, expenses.
- A build from H.1 or later is not affected.

If this ever matters, the options are a minimum-version check at startup, or
tolerating the extra columns server-side with a BEFORE UPDATE trigger that
rejects a change to a locked column but accepts an unchanged one. Neither was
needed, and the second would weaken the column grants this batch relies on.

---

## Other limits

- The CSV export of loads has `product_id` but no `product_name` column.
- `sync_load_payment_state` can now update a soft-deleted load (it no longer
  passes through the loads policies). No caller does.
- A load's `total_amount` is never recomputed by the server (decision 3).
- Restoring a dump with `session_replication_role = replica` skips the two new
  insert and update triggers as well as the challan trigger; the dump carries
  `product_name` and the Padhaar amounts as stored, and the check still applies.

---

## Tests

| Where                                              | What                                                                                                                                                                         |
| -------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `supabase/tests/database/01_structure.sql`         | the exact set of updatable `loads` columns, `payments` without UPDATE, anon without UPDATE, and the rest of the catalog                                                      |
| `supabase/tests/database/02_batch_h_integrity.sql` | frozen name, definer sync and its authorization check, resync without recursion, the lock, payment flows under the lock                                                      |
| `supabase/tests/database/03_padhaar_amount.sql`    | Padhaar trigger and check, rounding at 26.375 and 0.009 × 15, legacy rows, `VALIDATE`                                                                                        |
| `scripts/test-security.mjs`, groups 24 to 26       | the same behaviour through the real API as real users                                                                                                                        |
| `test/`                                            | the eight-column update body, the read-only edit rows, Padhaar rounding, the frozen name on every screen after a rename and after a soft delete, the re-read after an update |

At the close of the batch: `flutter analyze` clean, `flutter test` 761 passing,
`supabase test db` 171 passing, `scripts/test-security.mjs` 335 passing, 0
skipped.
