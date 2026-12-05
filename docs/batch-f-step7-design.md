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

Numbers from the startup probe on a phone, same account and data volume (`TOTAL` line).

| Measure                                          | Before (7.0 baseline)                | After (7.8)                          |
| ------------------------------------------------ | ------------------------------------ | ------------------------------------ |
| Startup requests                                 | 8                                    | 5                                    |
| Whole-table reads of loads / payments / expenses | 3                                    | 0                                    |
| Rows read at startup                             | _to fill in from the 7.0 TOTAL line_ | _to fill in from the new TOTAL line_ |
| Wall time at startup                             | _to fill in_                         | _to fill in_                         |
| Resident memory (RSS)                            | _to fill in_                         | _to fill in_                         |
| Dashboard first data                             | _to fill in_                         | _to fill in_                         |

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

---

## 5. Customer Balance View & Paging (Step 7.2)

**Delivered**:

- Migration 0013: `v_customer_balances` view (`opening_balance + billed - collected`, live rows only).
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

- `updateLoad(row)`: `update ... eq id ... select`, empty list throws `StateError('This load no longer exists')` (no more silent return). The body holds the columns migration 0006 lets an edit change and never `id`, `quarry_id`, `created_at` or `challan_number`.
- `createLoad` returns the row from the `create_load` RPC (server-set challan number and reconciled payment status). Money collected at loading is recorded by the server in the same transaction; nothing is re-read afterwards. The challan page opened after saving still receives the created row.
- `deleteLoad`: soft-delete RPC, the server cascades to the load's payments.
- A direct edit does **not** re-derive `paid_amount`, `payment_status` or `payment_method`; only `create_load`, `record_payment` and the payment soft-delete do. See follow-ups.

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

2. **Load Columns an Edit Can Change**: Migration 0006 grants UPDATE on `customer_id, truck_id, product_id, driver_name, driver_phone, quantity, unit, rate, total_amount, payment_status, payment_method, paid_amount, notes, loaded_at`. Frozen: `id`, `quarry_id`, `created_at`, `challan_number` and `deleted_at/deleted_by`. **`rate` and `unit` are not frozen after creation**: the edit form changes them, and "frozen at the time of sale" only means they are copied onto the row so repricing a product later does not rewrite old loads. An earlier version of this document said they were frozen server-side; that was wrong.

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

Not done in Step 7, none blocking:

- **Rate and unit of a load are editable after the fact.** Migration 0006 grants UPDATE on `rate` and `unit`, and the edit form lets the user change them, so an old load's price can be rewritten. If loads should be frozen at the time of sale, that needs a migration (revoke the column grants) and a form that locks those fields.
- **The load form can set a status that does not follow the payments.** A direct edit stores `payment_status`, `paid_amount` and `payment_method` as sent and does not reconcile them with the load's payment rows, while balances are computed from `total_amount` and the payments table. A load edited to "paid" with no payment shows Paid but still owes. Options: make those fields read-only on edit and settle through payments, or reconcile on update.
- **Padhaar `amount = quantity x rate` is not enforced.** Migration 0018 only requires `quantity` and `rate` to be positive when present; the form computes the total and the server trusts it.
- **The product name is not frozen on loads.** Loads freeze `unit` and `rate` only; the customer ledger joins the product name from `products`, so renaming a product renames it in old ledger rows, and a soft-deleted product shows a generic "Load".
- **Sales History**: reviewed (paged loads list with filters and search, opened by id); no follow-up needed.
