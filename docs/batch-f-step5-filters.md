# Batch F, Step 5: filters on the four master lists

**Status**: complete (sub-steps 5.1 to 5.6). App only: no migration, no new
request, no schema change.

**Goal**: let the owner find a customer, truck, product or worker in a long
list, and answer the questions the lists exist for ("who owes us?", "which
trucks have never loaded?", "who has not been paid this month?"), without
leaving the screen and without asking the server anything new.

`docs/backend.md` §6 ("What the app reads") says what each of these screens
reads. This document records what they filter, how, and what to retest on a
phone.

---

## What each list filters

All four screens have the same shape: a search box, a row of chips whose first
chip is **All**, and a list sorted alphabetically. The bar is hidden when the
list is truly empty.

| Screen    | Search over                              | Chips                                          | Order                                                  |
| --------- | ---------------------------------------- | ---------------------------------------------- | ------------------------------------------------------ |
| Customers | name, phone, company                     | All, **Owing**, **Settled**                    | name; with Owing, largest amount owed first, then name |
| Trucks    | number, driver name, driver phone, owner | All, **With loads**, **No loads**              | number                                                 |
| Products  | name                                     | All, **Active**, **Inactive**                  | name                                                   |
| Labour    | name, phone                              | All, **Has overtime**, **Not paid this month** | name                                                   |

Every sort is case-insensitive. Ties fall back to the exact text and then the
id, so the order never depends on the order the data arrived in.

### Search, common to all four

- The query is trimmed and matched as a case-insensitive substring. An empty or
  blank query matches everything.
- A **phone-like** query (only digits, spaces, dashes and a plus sign) is also
  matched against the stored phone through `normalizeDigits`: spaces and dashes
  are ignored and a leading `+91` is dropped. "+91 98470 12345",
  "98470-12345" and "9847012345" all find a worker saved as 9847012345.
- A query with letters in it is never digit-matched, or "ram 2" would match
  every phone containing a 2.
- A query that normalises to nothing ("-", "+91") never counts as a digit match.
  It is not treated as "match everything".

### Customers

- **Owing**: outstanding balance **greater than 0.5**. **Settled**: 0.5 or
  less. Since migration 0049 every balance comes from loads and their linked
  payments, so a customer cannot be paid into advance. The 0.5 threshold
  (`kOwingThreshold`) is the same one the tile's "Due" label and the dashboard's
  overdue-customers count use, so the three always agree.
- A customer the last balances read does not know yet (just added) is judged by
  their opening balance, which is exactly what they owe until they have a load
  or a payment.

### Trucks

- A plate-like query (letters, digits, spaces, dashes) is also matched against
  the number through `normalizeAlnum`, so "KL01AB1234" and "kl 01 ab" find
  "KL-01-AB-1234".
- A query with no letter or digit in it ("-", "/") matches **nothing**. Every
  plate has dashes, so the plain match would return the whole list.
- **With loads**: load count above 0. **No loads**: no row in the stats, or a
  count of 0.

### Products

- Name only. There is no unit chip row.
- **Active** and **Inactive** follow `Product.active`; an inactive tile keeps
  its "Inactive" label.

### Labour

- **Has overtime**: `otHours > 0`.
- **Not paid this month**: `salary > 0` **and** no salary payment dated in the
  current calendar month. A worker with salary 0 is never listed. See "Known
  limits" for what "month" means.
- The gradient **total payout card** is never filtered. It always shows the
  whole workforce (`repo.totalLabourPay`) and "N workers".

---

## All filtering is client-side

Nothing here adds a request. Each list filters data the screen already holds:

| Screen    | Where the data comes from                                                           |
| --------- | ----------------------------------------------------------------------------------- |
| Customers | `repo.customers` (loaded at startup) and `v_customer_balances` (one call per visit) |
| Trucks    | `repo.trucks` (startup) and `v_truck_stats` (one call per visit)                    |
| Products  | `repo.products` (startup)                                                           |
| Labour    | `repo.labour` with its salary payments (startup)                                    |

Typing, choosing a chip and Clear filters only rebuild the list. The balances and
stats reads keep their existing behaviour: one read when the page opens, one
after a pull-to-refresh, and one after repository changes, gathered into a single
read by a 1 second `Coalescer`. The newest answer wins (a sequence guard drops a
slower, older response).

The pure rules live apart from the widgets so they can be tested without a
screen. Each takes the data, the query and the chip, and returns a **new** sorted
list; the input is never changed.

---

## Shared pieces

| Piece                                                                                     | Where                                        |
| ----------------------------------------------------------------------------------------- | -------------------------------------------- |
| `ListFilterBar<T>`: search field, chip row and the "Showing X of N · Clear" line          | `lib/core/widgets/list_filter_bar.dart`      |
| `ListSearchField`, `FilterOption<T>`, `FilterChipRow<T>` (the parts `ListFilterBar` uses) | `lib/core/widgets/list_filter_bar.dart`      |
| `NoMatchesState`: title "No matches", a message, a "Clear filters" button, no Add button  | `lib/core/widgets/app_widgets.dart`          |
| `matchesQuery`, `normalizeDigits`, `normalizeAlnum`                                       | `lib/core/utils/list_filter.dart`            |
| `CustomerFilters`, `TruckFilters`, `ProductFilters`, `LabourFilters` (pure rules)         | `lib/features/<feature>/view/*_filters.dart` |

How the pages use them:

- The page owns the state (`_query`, `_filter`, a search `TextEditingController`)
  and passes it to `ListFilterBar`. The bar shows "Showing X of N · Clear" only
  while a search or a chip is active.
- **Truly empty** (nothing saved yet): the screen's own empty state with its Add
  button, and no bar. Unchanged from before Step 5.
- **Filtered empty**: `NoMatchesState` with a message naming what is active
  ("No customers owing match 'ra'", "No workers have overtime"), a Clear filters
  button and no Add button. It sits inside the `RefreshIndicator` on a list with
  `AlwaysScrollableScrollPhysics`, so it can still be pulled.
- Filter state survives a pull, a failed pull and repository writes (a payment,
  a new record). Editing, deleting, paying and the read-only behaviour are as
  before.

---

## When data has not loaded yet

Only two screens depend on a second read.

| Screen    | While the read is in flight                                                                   | If the read failed                                                           |
| --------- | --------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------- |
| Customers | Owing and Settled are **disabled** (tooltip "Balances loading"). Tiles show **"…"**.          | Chips stay disabled (tooltip "Balances unavailable"). Tiles show **"—"**.    |
| Trucks    | With loads and No loads are **disabled** (tooltip "Stats loading"). Tiles show **"… loads"**. | Chips stay disabled (tooltip "Stats unavailable"). Tiles show **"— loads"**. |
| Products  | Nothing to wait for. No chip is ever disabled.                                                |                                                                              |
| Labour    | Nothing to wait for. No chip is ever disabled.                                                |                                                                              |

Search and **All** work throughout. A disabled chip does nothing when tapped
except show its tooltip. A tile never shows a placeholder as if it were a real
figure: a balance that has not arrived is "…", not "₹0" or "Settled".

A pull-to-refresh recovers from the dash. A failed **background** reload keeps the
figures and chips already on screen. While the data is missing, a balance or load
chip cannot be chosen, and if the figures are absent the list is never filtered by
them.

---

## Known limits

- **"This month" is a calendar month in device-local time.** Not paid this month
  compares the year and month of each payment's date with the year and month of
  the phone's clock, both in local time. A payment made at 00:30 on the 1st
  counts for the new month; one at 23:59 on the last day counts for the old one.
  If the phone's date or time zone is wrong, the chip is wrong. It judges the
  salary **payment** dates, not whether the amount covers the salary: any payment
  in the month, even a small advance, takes the worker off the list.
- **Weekly salary in Batch B may change this.** If workers are paid weekly (or
  per period), "not paid this month" will need a different definition. The rule is
  one function (`LabourFilters.isNotPaidThisMonth`) and the page takes a clock, so
  it can be replaced in one place.
- **The month is read when the screen builds.** A screen left open across
  midnight on the last day of a month updates on its next rebuild (typing, a
  chip, a pull), not at the stroke of midnight.
- **Filter state is not persisted between visits.** Trucks, Products and Labour
  are pushed from More, so each starts fresh every time it is opened. Customers
  is a tab: it keeps its search and chip while the app runs and you move between
  tabs, but a restart clears it.
- **Filters apply to what is loaded.** Everything here assumes the lists are
  held in memory (hundreds of rows). Past that, the lists would need server-side
  search, as Sales History already has (`docs/backend.md` §13, "Known gaps").
- **Only Trucks normalises plates.** On Customers, Products and Labour a query of
  "-" matches only text that really contains a dash. (Trucks is the exception,
  for the reason above.)

---

## Tests

| File                                                                                     | What it covers                                                                              |
| ---------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------- |
| `test/core/utils/list_filter_test.dart`, `test/core/widgets/list_filter_bar_test.dart`   | The three helpers; `ListFilterBar`, `FilterChipRow`, `NoMatchesState` (5.1)                 |
| `test/features/customers/customer_filters_test.dart`, `customers_page_filters_test.dart` | Pure rules; the screen, balances loading and failing, empty states, refresh and writes      |
| `test/features/trucks/truck_filters_test.dart`, `trucks_page_filters_test.dart`          | Pure rules; the screen, stats loading and failing, empty states, refresh and writes         |
| `test/features/products/product_filters_test.dart`, `products_page_filters_test.dart`    | Pure rules; the screen, add / edit / read-only unchanged, refresh and writes                |
| `test/features/labour/labour_filters_test.dart`, `labour_page_filters_test.dart`         | Pure rules with an injected clock (month edges); the screen, total card, refresh and writes |
| `test/features/master_lists/master_lists_filters_test.dart`                              | The four screens together (below)                                                           |

The cross-screen test runs the same checks against all four pages: one shared
`ListFilterBar`; typing, chips and Clear send **no request** (counted over the
existing `FlakyReadDataSource` counters plus the master reads); a search that
matches nobody shows `NoMatchesState` with Clear filters, no Add button, inside
the `RefreshIndicator` on an always-scrollable list; Clear restores the list; the
chip and the search survive a pull; and a screen with nothing saved keeps its own
empty state and no bar.

---

## Phone retest checklist

Use a quarry with a few records of each kind. Tick each line on a real phone,
once as a superuser and once as a read-only `user` (the read-only run only needs
the lines marked **both**). The list screens pull to refresh: drag down from the
top of the list.

### Setup (once)

- [ ] At least 3 customers: one who owes (a load not paid), one fully paid, one
      with an advance (paid more than owed).
- [ ] At least 3 trucks: one with loads, one without; a plate with dashes
      ("KL-01-AB-1234"); a truck with a driver phone and an owner.
- [ ] At least 3 products: one made inactive.
- [ ] At least 3 workers: one with overtime hours, one with salary 0, one who
      has a salary payment this month and one who has none this month (or whose
      last payment was last month).

### Customers (bottom tab) **both**

- [ ] The list is alphabetical, ignoring capitals. With nothing typed there is no
      "Showing" line.
- [ ] **Owing** shows only the customer(s) who owe, the largest amount first; the
      advance customer is not in it.
- [ ] **Settled** shows the paid customer **and** the advance customer.
- [ ] Type part of a name, a company, and a phone typed as "+91 98470 12345": each
      finds the customer. Capitals and extra spaces do not matter.
- [ ] A chip and a search together narrow the list. "Showing X of N" appears with
      the right numbers.
- [ ] Type something that matches nobody: "No matches", a message naming your
      search, **Clear filters**, and **no** Add button. Tap Clear filters: the
      search empties, All is selected, the full list returns.
- [ ] With a chip and a search active, pull to refresh. Both stay and the list
      is the same.
- [ ] Switch to another tab and back: the search and chip are still there.
- [ ] Not reachable by hand: Customers loads its balances when the app starts, so
      the "…" / "—" tiles and the greyed-out Owing and Settled chips cannot be
      produced on a phone without breaking the startup itself. The automated
      tests cover them (`customers_page_filters_test.dart`). On a phone, only
      check that the tiles show real amounts or "Settled" once loaded, never a
      stray "…" or "—".
- [ ] Record a payment that settles the customer who owed: with **Owing**
      chosen, they leave the list.
- [ ] Superuser only: the add (+ Customer) button is still there while a filter
      hides everyone, and the empty-list screen ("No customers found") is the
      same as before.

### Trucks (More > Trucks & Drivers) **both**

- [ ] The list is by truck number. Each tile shows "N loads".
- [ ] **With loads** shows only trucks with loads; **No loads** only the others.
- [ ] Type a plate without dashes ("kl01ab1234") and in other capitals: it finds
      "KL-01-AB-1234". Type a driver name, a phone and an owner: each finds the
      truck.
- [ ] Type just "-": no trucks match (it does not list everything).
- [ ] A search that matches nobody shows "No matches" with Clear filters and no
      Add button. Clear filters restores the list.
- [ ] Pull to refresh with a chip and a search active: both stay.
- [ ] With the app already running, switch on airplane mode, then open Trucks:
      tiles show "— loads", the two load chips are greyed out and say "Stats
      unavailable" when tapped; search still works. Switch airplane mode off and
      pull: the counts appear and the chips work.
- [ ] Save a load for a truck that had none: with **No loads** chosen, it leaves
      the list within a couple of seconds.
- [ ] Go back and open Trucks again: the filter is cleared (it starts fresh each
      visit).

### Products (More > Products / Quality) **both**

- [ ] The list is alphabetical. **Active** shows the active products;
      **Inactive** shows the inactive one(s), with their "Inactive" label.
- [ ] No chip is ever greyed out, and there is no row of unit chips.
- [ ] Search by part of a name, any capitals, with spaces around it.
- [ ] No match: "No matches", Clear filters, no Add button; Clear restores.
- [ ] Pull to refresh with a chip and a search: both stay.
- [ ] Superuser: tap a product to edit it, switch it from active to inactive and
      save: with **Active** chosen, it leaves the list. The + Product button
      works. **Read-only user**: no + button, and tapping a tile does nothing.
- [ ] With no products saved, "No products yet" and the Add Product button show
      and there is no search bar.

### Labour (More > Labour) **both**

- [ ] The top card shows the total payout and "N workers", and **does not change**
      when you search or choose a chip.
- [ ] The list is alphabetical. **Has overtime** shows only workers with
      overtime hours.
- [ ] **Not paid this month** shows workers with a salary and no salary payment
      this calendar month, and never the worker whose salary is 0.
- [ ] Search by name, and by phone typed with "+91" and spaces.
- [ ] No match: "No matches", Clear filters, no Add button; Clear restores. The
      top card is still there.
- [ ] Pull to refresh with a chip and a search: both stay.
- [ ] Superuser: with **Not paid this month** chosen, open a listed worker,
      record a salary payment dated today, go back: the worker has left the
      list, and the top card is unchanged. Delete that payment: the worker is
      back.
- [ ] Superuser: tapping a worker opens the detail page, and the + Labour button
      is still there while a filter hides everyone. **Read-only user**: no +
      button.
- [ ] With no workers saved, "No labour yet" and the Add Labour button show, with
      no search bar and no total card.
