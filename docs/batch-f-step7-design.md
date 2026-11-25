# Batch F Step 7: Server-Side Reads & Streaming Export

**Goal**: Remove dependence on full in-memory collections for correctness. Move aggregates, searches, and exports to server-side reads; stream large collections via keyset paging; replace bulk writes with per-row server writes.

---

## Inventory: What Depends on In-Memory Lists

| Feature | Current (Batch E) | Step 7 Target |
|---------|------------------|---------------|
| Dashboard totals | Sum in-memory loads/expenses | Server RPC `quarry_dashboard()` |
| Daily report | Filter/sum in-memory loads | Server view `v_daily_summary` |
| Product breakdown | Filter/group in-memory loads | Server view `v_product_breakdown` |
| Sales trend | Sum last N days in-memory | Server RPC `sales_trend(days)` |
| Customer balances | Sum in-memory payments/loads | Server view `v_customer_balance` |
| Loads list | Full in-memory list | Paginated `readLoadsPage()` |
| Payments list | Full in-memory list | Paginated `readPaymentsPage()` |
| Expenses list | Full in-memory list | Paginated `readExpensesPage()` |
| Customer ledger | Filter in-memory loads/payments | Paginated `readCustomerLedgerPage()` |
| Truck history | Filter in-memory loads | Paginated `readTruckLoadsPage()` |
| Truck stats (header) | Filter/sum in-memory loads | Server view `v_truck_stats` |
| Payments summary | Filter/sum in-memory payments | Server RPC `payments_summary()` |
| Expenses summary | Filter/sum in-memory expenses | Server RPC `expenses_summary()` |
| Counts for dialogs | Count filtered in-memory | Server `count_customer_loads/payments()` |
| CSV export | Serialize full in-memory lists | Keyset-paged `readExportChunk()` |
| Write loads/payments/expenses | Bulk `writeLoads/writePayments/writeExpenses` | Per-row insert/update |

---

## 3. Dashboard RPC (Step 7.0)

**Delivered**: Migration 0019 creates `quarry_dashboard()` RPC returning `total_outstanding`, `total_expenses`, `total_labour_pay`, `total_loads`, `total_sales`, plus `overdue_customers` (added in migration 0026).

**Decision**: Include `overdue_customers` (count of customers owing >0.5) in the same RPC rather than a separate call.

**UI**: Dashboard reads via `fetchDashboardTotals()`. Helper `overdueCustomersOf()` extracts the count and throws if the key is missing (detects old backend).

---

## 4. Daily Report Views & RPC (Step 7.1)

**Delivered**: 
- Migration 0019: `v_daily_summary` view (total_loads, total_sales, total_expenses, cash/upi/bank/cheque/total_collected, credit_outstanding, net_profit per day)
- Migration 0019: `v_product_breakdown` view (per-product sales per day)
- Migration 0019: `sales_trend(days)` RPC (last N days, server-computed)

**UI**: Reports page reads via `fetchDailySummary()`, `fetchProductBreakdown()`, `fetchSalesTrend()`.

---

## 5. Customer Balance View & Paging (Step 7.2)

**Delivered**:
- Migration 0019: `v_customer_balance` view (all customers, running balance)
- Migration 0024: `customer_ledger(customer_id, offset, limit)` RPC (paginated ledger with loads and payments interleaved by date desc, id desc)
- Keyset paging indexes on loads/payments: `(quarry_id, loaded_at desc, id desc)`, `(quarry_id, paid_at desc, id desc)`

**Data source**: 
- `readCustomerBalances()` for picker
- `readCustomerLedgerPage()` for ledger screen

**Decision**: Ledger paging uses offset/limit (not keyset) because mixing two tables makes keyset cursors complex. Loads/payments indexes still support keyset for export.

---

## 7. Paged Reads for Loads, Payments, Expenses (Step 7.3)

**Delivered**:
- `readLoadsPage(offset, limit, filters...)` with server-side search on challan_number and driver_name
- `readPaymentsPage(offset, limit, filters...)` with RPC `payments_summary()` for counts
- `readExpensesPage(offset, limit, filters...)` with RPC `expenses_summary()` for counts
- Migration 0022: Payments search index `gin(to_tsvector('simple', notes || ' ' || reference))`
- Migration 0023: Expenses search index `gin(to_tsvector('simple', title || ' ' || coalesce(notes, '')))`

**UI**: Lists call `fetchLoadsPage()`, `fetchPaymentsPage()`, `fetchExpensesPage()` and display 50 rows at a time with "Load More" button.

---

## 8. Truck Paging & Stats View (Step 7.4)

**Delivered**:
- Migration 0025: `v_truck_stats` view (per-truck live load count and total revenue)
- `readTruckLoadsPage(truckId, offset, limit)` for truck detail history
- `countCustomerLoads(customerId)` and `countCustomerPayments(customerId)` for delete dialog

**UI**: Truck detail header reads stats from view, history is paginated. Customer delete dialog shows real counts.

---

## 9. Per-Row Server Writes (Step 7.7)

**Target** (not yet delivered):

### Expenses
- Split `saveExpense` into `createExpense(e)` and `updateExpense(e)`
- Data source: `insertExpense(row)` adds quarry_id, `updateExpense(row)` uses `update ... eq id ... select` (null result throws "expense no longer exists")
- Salary mirror triggers stay, run after server confirms
- `expense_form_page` already knows if editing, calls correct method

### Loads
- `updateLoad(row)`: server `update ... select`, null result throws "load no longer exists"
- Frozen columns (rate, unit, challan_number, quarry_id, created_at) stay frozen server-side
- No silent return when load not in memory
- `createLoad` returns created row from `create_load` RPC, no payment re-read
- `deleteLoad`: soft-delete only, server cascades
- `recordPayment`: RPC only, server syncs load in same transaction
- `_resyncLoad` deleted (server already synced)
- `deletePayment`: soft-delete only, server error surfaces as one toast

### SupabaseDataSource
- Remove per-row snapshots and `_updateOnlyChanged` for loads, payments, expenses
- `readLoads/readPayments/readExpenses` and bulk `write*` methods throw `UnsupportedError('unbounded read/write')`
- Interface keeps methods for LocalDataSource (dev mode)
- Legacy demo purge still works for Local only

### No-Op Saves
- If audit trigger logs updates that change nothing, make forms skip the call when nothing differs
- Document behavior in test

### In-Memory State
- Writes must NOT mutate lists speculatively
- Screens update by re-reading after repository notifies (Step 6 mechanism)
- Failed writes notify nothing, change nothing
- Notifications fire exactly once per successful write

### Salary & Padhaar
- Salary expense created/updated/deleted: re-read or update labour history by id to match server mirror trigger
- Padhaar keeps quantity and rate

---

## 10. Volume Seed Script (Decision: Not Needed)

**Decision**: Skip the volume seed script. The keyset export tests seed enough rows (5-7 per collection) to verify chunking and cursor logic. Real-world volume testing happens on staging with actual data.

---

## 12. Master Data Parallel Load (Step 7.8)

**Target** (not yet delivered):
- Remove `readLoads/readPayments/readExpenses` from startup
- Load products, customers, trucks, labour in parallel (4 concurrent reads)
- Keep products/customers/trucks/labour in memory (small, change rarely)
- Large collections (loads, payments, expenses) never held in memory
- Bulk writes for loads/payments/expenses removed from SupabaseDataSource (throw `UnsupportedError`)

---

## Delivered Steps Summary

| Step | Description | Status |
|------|-------------|--------|
| 7.0 | Dashboard RPC with overdue_customers | ✅ Delivered (migrations 0019, 0026) |
| 7.1 | Daily report views & sales trend RPC | ✅ Delivered (migration 0019) |
| 7.2 | Customer balance view & ledger paging | ✅ Delivered (migrations 0019, 0024) |
| 7.3 | Paged reads for loads/payments/expenses | ✅ Delivered (migrations 0022, 0023) |
| 7.4 | Truck stats view & customer count RPCs | ✅ Delivered (migration 0025) |
| 7.5 | Keyset export preparation | ✅ Delivered (export_chunk.dart, ExportCursor) |
| 7.6 | Streaming export via keyset paging | ✅ Delivered (QuarryCsvExporter, 60 tests) |
| 7.7 | Per-row server writes | 🔄 In progress |
| 7.8 | Remove large collections from startup | ⏳ Pending |

---

## Key Design Decisions

1. **Keyset vs Offset Paging**: Keyset for export (stable, efficient); offset for ledger (simpler when mixing tables)

2. **Frozen Load Columns**: Rate, unit, challan_number, quarry_id, created_at cannot change after creation (enforced server-side to prevent history corruption)

3. **Overdue Customers**: Part of `quarry_dashboard()` RPC (not separate call)

4. **Truck Stats**: View `v_truck_stats` pre-computes per-truck aggregates (faster than on-demand sum)

5. **Search Implementation**: PostgreSQL `to_tsvector` with GIN indexes for payments/expenses notes/title search

6. **Salary Mirror**: Server trigger (`on_expense_salary_change`) maintains labour.payments; client re-reads or updates by id after write confirms

7. **Export Format**: Unchanged from Batch E (same CSV headers, same toCsv quoting); only the read mechanism changed (chunked vs full-load)

8. **Bulk Writes**: SupabaseDataSource bulk methods for loads/payments/expenses throw `UnsupportedError`; LocalDataSource keeps them (dev mode needs in-memory persistence)

9. **Notification Timing**: After server confirms, before screen updates (Step 6 controller notify mechanism)

10. **Rollback Strategy**: Pessimistic for writes (stage in memory, persist, roll back on failure); optimistic for reads (trust server, no local cache invalidation needed)

---

## Testing Strategy

- **Unit tests**: Data source methods, keyset chunking logic, ExportCursor round-trip
- **Integration tests**: Repository writes → notifications → by-id re-reads
- **Rollback tests**: Failed writes throw, no notification, by-id reads unchanged
- **Permission tests**: Read-only users get PermissionDenied before network call
- **Security suite**: Real API tests via scripts/test-security.mjs (group 18 covers keyset export)
- **Format tests**: Byte-for-byte comparison with old toCsv output (commas, quotes, newlines, Padhaar, salary)
- **Mutation tests**: Drop id tiebreak, read from memory, skip cleanup (all caught)

---

## Migration Summary

| Migration | Purpose |
|-----------|---------|
| 0019 | Dashboard RPC, daily views, sales trend RPC |
| 0020 | Loads search index (challan_number, driver_name) |
| 0021 | Move pg_trgm to extensions schema |
| 0022 | Payments search index, payments_summary RPC |
| 0023 | Expenses search index, expenses_summary RPC |
| 0024 | Customer ledger RPC (paged, mixed loads/payments) |
| 0025 | Truck stats view, customer count RPCs |
| 0026 | Dashboard overdue_customers (added to quarry_dashboard) |

All migrations preserve RLS policies, soft-delete behavior, and audit logging.
