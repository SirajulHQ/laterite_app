# Batch F Step 7: Server-Side Reads & Streaming Export

**Goal**: Remove dependence on full in-memory collections for correctness. Move aggregates, searches, and exports to server-side reads; stream large collections via keyset paging; replace bulk writes with per-row server writes.

**Status**: Complete (7.0 to 7.9). The app reads only master data at startup and never holds loads, payments or expenses in memory. See "Known limits" and "Follow-ups" at the end for what is deliberately left.

---

## What startup reads now

`QuarryRepository.init()` (and `refresh()`) read the master data only, in parallel (`Future.wait`), **5 requests** in all:

| #   | Request               | Held in memory because                    |
| --- | --------------------- | ----------------------------------------- |
| 1   | `GET products`        | small, changes rarely, feeds every picker |
| 2   | `GET customers`       | same                                      |
| 3   | `GET trucks`          | same                                      |
| 4   | `GET labour`          | salary and pay summaries read it          |
| 5   | `GET salary_payments` | embedded in each labour's history         |

- Before 7.8 startup made 8 sequential requests: the five above plus whole-table reads of `loads`, `payments` and `expenses`.
- Nothing is applied until all four master reads (five requests) have answered. A failed read fails `init()` with that read's own error and leaves nothing half-loaded.
- Loads, payments and expenses are never read as a whole table. `SupabaseDataSource.readLoads/readPayments/readExpenses` throw `UnsupportedError('unbounded read is not allowed against the server')`, and the bulk `writeLoads/writePayments/writeExpenses` throw `UnsupportedError('unbounded read/write is not allowed against the server')`. The methods stay on the `QuarryDataSource` interface only because `LocalDataSource` (dev mode) keeps its data in local storage and uses them.
- The legacy demo purge (`_purgeDemoData`) still calls the bulk writes. It runs only when a data source reports "not yet purged", which only `LocalDataSource` does.
- **Guard against regression**: `test/features/loading/controller/startup_audit_test.dart` asserts that `init()` and `refresh()` call exactly the four master reads once each and no loads/payments/expenses read or write, that a failing master read fails `init()` with nothing half-loaded, that the probe reports 5 requests, and (against a mocked HTTP client) that `init()` sends exactly five GETs: `products`, `customers`, `trucks`, `labour`, `salary_payments`.
- **Measuring**: `flutter run --profile --dart-define=STARTUP_PROBE=true`. The `[startup:init]` lines list each read with rows and milliseconds, then a `TOTAL` line with requests, rows, wall time and RSS. `[startup] dashboard first data` marks when the dashboard has its own data.

### Before / after

Request counts come from the code and the startup audit test (the probe reports 5 requests).

| Measure                                          | Before (7.0 baseline) | After (7.8) |
| ------------------------------------------------ | --------------------- | ----------- |
| Startup requests                                 | 8                     | 5           |
| Whole-table reads of loads / payments / expenses | 3                     | 0           |

Timing was not captured before 7.8; run the startup probe to measure on a larger quarry.

---

## Inventory: what used to depend on in-memory lists, and what replaces it

Every list reader below was deleted from `QuarryRepository` (`loads`, `payments`, `expenses`, `loadById`, `expenseById`, `paymentsForCustomer`, `loadsForCustomer`, `loadsForTruck`, `loadsOn`, `expensesOn`, `totalExpensesOn`, `totalExpenses`, `totalBilled`, `totalCollected`, `outstandingBalance`, `totalOutstanding`, `summaryFor`, `salesTrend`, and the `DailySummary` and `ProductBreakdown` classes). The compile-time audit that preceded the deletion found no reader left in `lib/`; only tests used them.

| Feature                               | Before (Batch E)                              | Final replacement (repository method, server object)                                                      |
| ------------------------------------- | --------------------------------------------- | --------------------------------------------------------------------------------------------------------- |
| Dashboard totals                      | Sum in-memory loads/expenses                  | `fetchDashboardTotals()`, RPC `quarry_dashboard()` (includes `overdue_customers`, 0026)                   |
| Today's / daily summary               | Filter/sum in-memory loads                    | `fetchDailySummary(day)`, view `v_daily_summary`                                                          |
| Product breakdown                     | Filter/group in-memory loads                  | `fetchProductBreakdown(day)`, view `v_product_daily_breakdown`                                            |
| Sales trend                           | Sum last N days in-memory                     | `fetchSalesTrend(days)`, RPC `sales_trend(p_days)`                                                        |
| Customer balances (list, picker)      | Sum in-memory payments/loads                  | `fetchCustomerBalances()`, view `v_customer_balances` (all customers, one call)                           |
| One customer's balance (form, detail) | Sum in-memory                                 | `fetchCustomerBalance(id)`, view `v_customer_balances` filtered by id                                     |
| Loads list and Sales History          | Full in-memory list                           | `fetchLoadsPage(offset, limit, filters)`, `loads` with server-side filters and search                     |
| Payments list                         | Full in-memory list                           | `fetchPaymentsPage(...)` and `fetchPaymentsSummary(...)`, RPC `payments_summary()`                        |
| Expenses list                         | Full in-memory list                           | `fetchExpensesPage(...)` and `fetchExpensesSummary(...)`, RPC `expenses_summary()`                        |
| Customer ledger                       | Filter in-memory loads/payments               | `fetchCustomerLedgerPage(...)`, RPC `customer_ledger()`                                                   |
| Truck load history                    | Filter in-memory loads                        | `fetchLoadsPage(truckId: ...)`                                                                            |
| Truck stats (header, trucks list)     | Filter/sum in-memory loads                    | `fetchTruckStats()`, view `v_truck_stats`                                                                 |
| Delete-customer dialog counts         | Count in-memory                               | `countCustomerHistory(id)`, exact `count` queries on `loads` and `payments` (no rows transferred)         |
| Load, challan, expense detail screens | Look up in memory                             | By-id reads: `fetchLoad(id)`, `fetchExpense(id)`                                                          |
| CSV export                            | Serialize full in-memory lists                | `fetchExportChunk(...)` keyset-paged, `countExportRows(...)`                                              |
| Writes of loads/payments/expenses     | Bulk `writeLoads/writePayments/writeExpenses` | Per-row calls (section 9)                                                                                 |
| Salary history on a labour            | Labour list, updated on expense save          | Still in memory by design (labour is master data); updated by id after the server confirms, see section 9 |

---

## 3. Dashboard RPC (Step 7.0)

**Delivered**: Migration 0019 creates `quarry_dashboard()` returning `total_outstanding`, `total_expenses`, `total_labour_pay`, `total_loads`, `total_sales`. Migration 0026 adds `overdue_customers` (customers owing more than 0.5) to the same RPC.

**Decision**: Include `overdue_customers` in the same RPC rather than a separate call.

**UI**: Dashboard reads via `fetchDashboardTotals()`. Helper `overdueCustomersOf()` extracts the count and throws if the key is missing (detects an old backend).

---

## 4. Daily Report Views & RPC (Step 7.1)

**Delivered**:

- Migration 0013: `v_daily_summary` view (loads, sales, expenses, collections by method, credit outstanding, net profit per day, bucketed in IST), `v_product_daily_breakdown` view (per product per day), and the `sales_trend(p_days)` RPC (zero-filled, oldest first).
- Migration 0019/0026 supply the dashboard totals the screens combine with them.

**UI**: Dashboard and Reports read via `fetchDailySummary()`, `fetchProductBreakdown()`, `fetchSalesTrend()`.

**Batch G.1 (server side of the date-range report)**: migration 0033 adds, without touching the views above:

- `daily_report_range(p_from date, p_to date)`: one zero-filled row per IST day, then an `is_total` row (`day` null) of exact sums. Figure columns are named like `v_daily_summary`'s, so a day and a total are read the same way.
- `product_report_range(p_from date, p_to date)`: loads, quantity and amount per product over the range, largest amount first.
- `private.check_report_range(p_from, p_to)`: the one place the limit lives. Null or infinite dates, an end before the start, and a span over 31 days (inclusive) are refused with SQLSTATE `22023` and a plain message, so the limit holds for any client.
- Both RPCs are `SECURITY INVOKER`, empty `search_path`, granted to `authenticated` only. They filter on the bare `loaded_at` / `paid_at` / `spent_at` over a half-open IST window so the `(quarry_id, <timestamp> desc)` partial indexes serve them, then bucket to IST. Loads, payments and expenses are aggregated separately and joined per day.
- `credit_outstanding` keeps the view's meaning (unpaid now on the loads sold that day). Over a range it is "unpaid on the sales made in this period, as of now", not a balance.
- The dashboard and the single-day screen still read the views; the app moves to the RPCs in G.2 and G.3.

Tests: `supabase/tests/database/04_daily_report_range.sql` (limit, totals, IST edges, parity with the views, isolation) and `testDailyReportRange` in `scripts/test-security.mjs` (including the HTTP 400 / 22023 refusal of a 32-day request).

---

## 5. Customer Balance View & Paging (Step 7.2)

**Delivered**:

- Migration 0013 originally defined `v_customer_balances` as `opening_balance + billed - collected`; migration 0049 supersedes it with live load totals minus payments linked to those loads, while retaining a zero-valued compatibility column.
- Migration 0024: `customer_ledger(...)` RPC: one customer's loads and payments merged, ordered `entry_at desc, type_rank asc, entry_id desc` (payment above load on a tie), with a running `balance_after` computed over the whole unfiltered ledger, paged by limit/offset, limit clamped to 1..200.
- Page-order indexes on live rows of loads, payments and expenses (0020, 0022, 0023): `(quarry_id, loaded_at desc, id desc)`, `(quarry_id, paid_at desc, id desc)`, `(quarry_id, spent_at desc, id desc)`, each `where deleted_at is null`.

**Data source**: `readCustomerBalances()` (all customers), `readCustomerBalance(id)`, `readCustomerLedgerPage(...)`.

**Decision**: Ledger paging uses offset/limit (not keyset) because mixing two tables makes keyset cursors complex. The ordering is total, so a boundary never repeats a row on a stable ledger.

---

## 7. Paged Reads for Loads, Payments, Expenses (Step 7.3)

**Delivered**:

- `readLoadsPage(offset, limit, filters...)` with server-side filters and search on `challan_number` and `driver_name` (migration 0020, trigram GIN index).
- `readPaymentsPage(...)` with the `payments_summary()` RPC for the totals (migration 0022, trigram GIN index on notes).
- `readExpensesPage(...)` with the `expenses_summary()` RPC for the totals (migration 0023, trigram GIN index on title and notes).
- All three order `date desc, id desc` and fetch `limit + 1` rows so the caller can detect the end of the list.

**UI**: Lists use `PagedListController` with pages of 20 (`kPageSize`), through `fetchLoadsPage()`, `fetchPaymentsPage()` and `fetchExpensesPage()`.

---

## 8. Truck Paging & Stats View (Step 7.4)

**Delivered**:

- Migration 0025: `v_truck_stats` view (live load count and sales total per truck, one row per truck with at least one live load).
- Truck load history uses `readLoadsPage(truckId: ...)`; there is no separate truck-history query.
- Delete-customer counts use exact `count` queries on `loads` and `payments`.

**UI**: Truck detail header and the trucks list read stats from the view; history is paged. The customer delete dialog shows real counts.

---

## 9. Per-Row Server Writes (Steps 7.7a to 7.7c)

**Delivered.** The server is the source of truth. For every write the repository does `_requireWrite()` (read-only users get `PermissionDenied` before any request), makes the call, and calls `notifyListeners()` exactly once **after** the server confirms. A failed write changes nothing and notifies nothing, and its error reaches the caller unchanged. The repository holds no loads, payments or expenses, so there is no memory to update; screens read the server again when the repository notifies (the Step 6 mechanism).

### Expenses (7.7a)

- `saveExpense` is split into `createExpense` and `updateExpense`; the form calls the one that matches.
- Data source: `insertExpense(row)` adds `quarry_id` and returns the inserted row. `updateExpense(row)` does `update ... eq id ... select` (a list, not `maybeSingle`): an empty list means the expense is missing or soft-deleted and throws `StateError('This expense no longer exists')`. The update body never contains `id`, `quarry_id` or `created_at`.
- No-op saves: the audit trigger skips updates where `to_jsonb(old) = to_jsonb(new)`, so the form needs no skip.
- Salary mirror: the server trigger `expenses_sync_salary_payment` (migration 0011) keeps `salary_payments` in step. The in-memory labour history is updated by id after the server confirms, with `_mirrorSalaryPayment` as an in-memory twin of the same rules. A security-suite test compares the server's `salary_payments` with an independent model of those rules through create, edit, move, category switch, clear and delete, so drift between the Dart copy and migration 0011 fails a test. Padhaar `quantity` and `rate` survive create and update.

### Loads (7.7b)

- `updateLoad(row)`: `update ... eq id ... select`, empty list throws `StateError('This load no longer exists')` (no more silent return). The body holds only the eight columns an edit may change (`customer_id`, `truck_id`, `driver_name`, `driver_phone`, `quantity`, `total_amount`, `notes`, `loaded_at`) and never `id`, `quarry_id`, `created_at`, `challan_number`, `product_id`, `unit`, `rate` or the payment columns. (Batch H: this was the whole 0006 grant of fourteen columns in 7.7b.) Since H.2b the repository re-reads the load by id after a successful update and returns that row, because the answer to the update can carry a payment status that a trigger changes a moment later.
- `createLoad` returns the row from the `create_load` RPC (server-set challan number and reconciled payment status). Money collected at loading is recorded by the server in the same transaction; nothing is re-read afterwards. The challan page opened after saving still receives the created row.
- `deleteLoad`: soft-delete RPC, the server cascades to the load's payments.
- A load's `paid_amount`, `payment_status` and `payment_method` are never edited directly (Batch H, migration 0031 revokes the grants). They are derived from the payments by `create_load`, `record_payment`, the payment soft-delete and restore, `restore_load` and, since 0030, by an edit of `quantity` or `total_amount`. See `docs/batch-h-integrity.md`. (In 7.7b a direct edit stored them as sent.)

### Payments (7.7c)

- `recordPayment`: the `record_payment` RPC only. It re-syncs the linked load's status and paid amount in the same transaction.
- `deletePayment`: the `soft_delete_payment` RPC only, which re-syncs the load too. A payment that is missing or already deleted comes back as the server's own error ("Payment not found in this quarry, or already deleted"), shown as one toast, with no memory change and no notification. The call is made even if this session never saw the payment.
- `_resyncLoad` is deleted.
- Labour salary payments (`record_labour_payment`, `soft_delete_salary_payment`) are RPCs. The server refuses to delete a payment that mirrors a salary expense ("This salary payment comes from a salary expense. Delete the expense instead."), and that message is what the toast shows.

### SupabaseDataSource

- Per-row snapshots and `_updateOnlyChanged` for loads, payments and expenses are gone. Snapshots remain only for products, customers, trucks and labour, whose bulk writes still use them (see known limits).
- Bulk `writeLoads/writePayments/writeExpenses` and `readLoads/readPayments/readExpenses` throw `UnsupportedError` (messages above). `LocalDataSource` keeps them for dev mode.

### Tests

- Mocked-HTTP tests for the request shapes (no frozen columns in update bodies, RPC argument names), rollback tests that assert on server state through by-id reads, gate tests that prove listeners wait for the server, and a recording data source that proves no repository write path calls a bulk reader or writer.
- Real-API groups 21 to 23 in `scripts/test-security.mjs` cover expense, load and payment writes against the local stack: frozen columns, the "no row" signal for missing and soft-deleted rows, read-only and other-quarry refusals, no-op updates writing no audit entry, challan numbers untouched by edits, payment re-sync (paid, partial, credit, overpayment), already-deleted payments, and mirrored salary payments.

---

## 10. Volume Seed Script (Decision: Not Needed)

**Decision**: Skip the volume seed script. The keyset export tests seed enough rows (5-7 per collection) to verify chunking and cursor logic. Real-world volume testing happens on staging with actual data.

---

## 11. Streaming Export (Steps 7.5 and 7.6)

- `readExportChunk(collection, cursor, limit)` pages loads, payments and expenses by keyset (`date desc, id desc`, cursor `(at, id)` kept as the raw server string), and `countCollection` gives the total for progress. Export format is unchanged (same CSV headers and quoting); only the read mechanism changed.

---

## 12. Master Data Parallel Load (Step 7.8)

**Delivered**:

- `_load()` reads products, customers, trucks and labour (with salary payments) in parallel: 5 requests, see "What startup reads now".
- Loads, payments and expenses are never held in memory; their lists, getters and helpers are deleted.
- The unbounded reads and bulk writes throw in `SupabaseDataSource`.
- Tests that used the in-memory lists as an oracle now read raw rows from the data source or by id.

---

## Delivered Steps Summary

| Step | Description                               | Status                                         |
| ---- | ----------------------------------------- | ---------------------------------------------- |
| 7.0  | Dashboard RPC with overdue_customers      | ✅ Delivered (migrations 0019, 0026)           |
| 7.1  | Daily report views & sales trend RPC      | ✅ Delivered (migration 0013)                  |
| 7.2  | Customer balance view & ledger paging     | ✅ Delivered (migrations 0013, 0024)           |
| 7.3  | Paged reads for loads/payments/expenses   | ✅ Delivered (migrations 0020, 0022, 0023)     |
| 7.4  | Truck stats view & customer count queries | ✅ Delivered (migration 0025)                  |
| 7.5  | Keyset export preparation                 | ✅ Delivered (export_chunk.dart, ExportCursor) |
| 7.6  | Streaming export via keyset paging        | ✅ Delivered (QuarryCsvExporter)               |
| 7.7a | Per-row expense writes                    | ✅ Delivered, security group 21                |
| 7.7b | Per-row load writes                       | ✅ Delivered, security group 22                |
| 7.7c | Payment writes, bulk writes refused       | ✅ Delivered, security group 23                |
| 7.8  | Masters-only startup, lists removed       | ✅ Delivered, startup audit test               |
| 7.9  | Close-out: docs                           | ✅ This document                               |

---

## Key Design Decisions

1. **Keyset vs Offset Paging**: Keyset for export (stable, efficient); offset for the on-screen lists and the ledger (simpler, and fine for what a person scrolls). See known limits.

2. **Load Columns an Edit Can Change**: since Batch H (migration 0031) UPDATE is granted on exactly `customer_id, truck_id, driver_name, driver_phone, quantity, total_amount, notes, loaded_at`. **`product_id`, `rate`, `unit`, `payment_status`, `paid_amount` and `payment_method` are fixed after creation**, as are `id`, `quarry_id`, `created_at`, `challan_number`, `product_name` and `deleted_at/deleted_by`; the edit form shows the fixed ones read-only. A wrong product or rate is fixed by deleting the load and entering it again. Payments cannot be updated at all. See `docs/batch-h-integrity.md` and `docs/backend.md` §5. (Until Batch H, migration 0006 granted UPDATE on `product_id`, `unit`, `rate`, `payment_status`, `payment_method` and `paid_amount` as well, so "frozen at the time of sale" only meant that rate and unit were copied onto the row; an edit could still change them.)

3. **Overdue Customers**: Part of `quarry_dashboard()` (not a separate call).

4. **Truck Stats**: View `v_truck_stats` computes per-truck aggregates on read.

5. **Search Implementation**: Server-side `ilike` filters backed by trigram/GIN indexes (loads 0020, payments 0022, expenses 0023).

6. **Salary Mirror**: Server trigger `expenses_sync_salary_payment` (function `private.sync_salary_payment`, migration 0011) maintains `salary_payments`, keyed by the expense's id. The client updates its in-memory labour history by id after the server confirms, and a test compares the two.

7. **Export Format**: Unchanged from Batch E; only the read mechanism changed.

8. **Bulk Writes and Reads**: `SupabaseDataSource` refuses them for loads, payments and expenses; `LocalDataSource` keeps them (dev mode needs local persistence).

9. **Notification Timing**: After the server confirms, exactly once per successful write, none on failure.

10. **Write Strategy**: Confirm-then-notify for loads, payments and expenses (no speculative in-memory change, so nothing to roll back). Master data (products, customers, trucks, labour) still stages in memory and rolls back on failure; see known limits.

---

## Testing Strategy

- **Unit tests**: Data source methods, keyset chunking logic, ExportCursor round-trip.
- **Integration tests**: Repository writes, notifications, by-id re-reads.
- **Rollback tests**: Failed writes throw, no notification, by-id reads show the old values.
- **Gate tests**: Listeners are not notified until the server has answered.
- **Permission tests**: Read-only users get `PermissionDenied` before any network call.
- **Startup audit**: `startup_audit_test.dart` (see top of this document).
- **No-bulk guard**: A recording data source proves no repository write path calls a bulk reader or writer.
- **Security suite**: Real API tests via `scripts/test-security.mjs` (group 18 keyset export; groups 21 to 23 expense, load and payment writes).
- **Format tests**: Byte-for-byte comparison with the old `toCsv` output (commas, quotes, newlines, Padhaar, salary).
- **Mutation tests**: Drop id tiebreak, read from memory, skip cleanup, call create from update, notify before the server answers, skip the server on delete, re-add an eager read to startup (all caught).
- **Last full run (7.8)**: `flutter analyze` clean, `flutter test` 704 passing, `supabase test db` 54 passing, `scripts/test-security.mjs` 279 passing, 0 skipped.

---

## Migration Summary

| Migration | Purpose                                                                 |
| --------- | ----------------------------------------------------------------------- |
| 0013      | Customer balance, daily summary, product breakdown views; `sales_trend` |
| 0019      | `quarry_dashboard()` RPC                                                |
| 0020      | Loads search index (challan_number, driver_name) and paging index       |
| 0021      | Move pg_trgm to extensions schema                                       |
| 0022      | Payments search and paging indexes, `payments_summary` RPC              |
| 0023      | Expenses search and paging indexes, `expenses_summary` RPC              |
| 0024      | Customer ledger RPC (paged, mixed loads/payments)                       |
| 0025      | Truck stats view                                                        |
| 0026      | Dashboard `overdue_customers` (added to `quarry_dashboard`)             |

Step 7.7 to 7.9 added no migration. All migrations preserve RLS policies, soft-delete behavior, and audit logging.

---

## Known limits

- **Labour and its salary history still load fully at startup** (requests 4 and 5). They are master data and small today, but the salary history grows with every salary expense and every manual payment. If it grows large, page the history per labour and read it on the labour detail screen.
- **Offset paging can skip a row.** The on-screen lists (loads, payments, expenses, the customer ledger) page by offset. If a row earlier in the list is deleted between two page fetches, the next page starts one row too late and the row that slid up is not shown until the list is reloaded (pull to refresh, or any write, which notifies and reloads). Export is keyset-paged and not affected.
- **All customer balances in one call.** The Customers screen and the customer picker on the Payments screen call `fetchCustomerBalances()`, which reads `v_customer_balances` for every customer in one request. The dashboard does not read them: `quarry_dashboard()` totals and counts overdue customers on the server, but it too works over every customer in one call. The trucks screens likewise read all of `v_truck_stats` (one row per truck). Fine for hundreds of rows; page or search them if a quarry grows well past that.
- **Master data still uses the old write style.** Products, customers, trucks and labour are saved by staging the change in memory, writing in bulk against a per-session snapshot, and rolling back on failure. That is outside Step 7's scope (these tables are small) but it is not the confirm-then-notify pattern used for loads, payments and expenses.

---

## Follow-ups still open

Not done in Step 7, none blocking. The four load and Padhaar items below were **closed in Batch H** (migrations 0027 to 0032, app steps H.1 and H.2b); see `docs/batch-h-integrity.md`. They are kept here, marked, so the history of the decision stays readable.

- **DONE in Batch H: rate and unit of a load were editable after the fact.** Migration 0031 revokes UPDATE on `loads.product_id`, `rate` and `unit` from `authenticated`, and the edit form (H.1) shows them read-only. A wrong product or rate is fixed by deleting the load and entering it again.
- **DONE in Batch H: the load form could set a status that did not follow the payments.** `payment_status`, `paid_amount` and `payment_method` can no longer be edited at all (0031); `private.sync_load_payment_state` (DEFINER since 0029) is their only writer, and an edit of `quantity` or `total_amount` re-derives them (0030). Payments are recorded through `record_payment` and cannot be updated in place.
- **DONE in Batch H: Padhaar `amount = quantity x rate` was not enforced.** The form rounds to the column precision and computes with decimal arithmetic (H.1); migration 0032 adds a `BEFORE INSERT OR UPDATE` trigger that sets `amount = round(quantity * rate, 2)` and the check `expenses_padhaar_amount_ck`, validated in production. Padhaar rows without a quantity or a rate keep behaving as 0018 left them.
- **DONE in Batch H: the product name was not frozen on loads.** `loads.product_name` (0027) is copied at creation and never changes; `customer_ledger()` reads it (0028) and the challan, load detail and history tiles show it (H.2b), so a rename or a soft-deleted product no longer reaches old loads and the generic "Load" is gone.
- **Sales History**: reviewed (paged loads list with filters and search, opened by id); no follow-up needed.
