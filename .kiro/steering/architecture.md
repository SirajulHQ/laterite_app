---
inclusion: always
---

# Laterite App Architecture

This is a **Supabase-backed, feature-first Flutter app** with a **single centralized
state repository** and **`InheritedNotifier`-based dependency injection**. It is _not_
a per-feature REST MVVM app. Follow the patterns that are actually here; do not
introduce REST viewmodels or per-feature API clients.

## Big picture

- **Backend:** Supabase. All data access goes through one abstraction,
  `QuarryDataSource` (`lib/core/data/quarry_data_source.dart`), implemented by
  `SupabaseDataSource` (production) and `LocalDataSource` (dev/demo, via
  `--dart-define=DATA_SOURCE=local`). There is no REST client; features never call
  `http` or `Supabase.instance.client` directly for quarry data.
- **State:** One `QuarryRepository` (`lib/features/loading/controller/quarry_controller.dart`,
  a `ChangeNotifier`) holds the shared master data (products, customers, trucks,
  labour) and owns all mutations. Loads, payments and expenses are never cached;
  screens page them from the server on demand.
- **DI / wiring:** `InheritedNotifier` scopes, not the `provider` or `riverpod`
  packages. `AuthScope` exposes the `AuthController`; `RepositoryScope` exposes the
  `QuarryRepository`. `RepositoryGate` builds/disposes a session-scoped repository
  when auth changes.
- **Routing:** Imperative `Navigator.push(MaterialPageRoute(...))`. There is no
  central route table or `go_router`.

## Data flow

```
View (*_page.dart)
  │  reads RepositoryScope.of(context) to rebuild on data changes,
  │  calls RepositoryScope.read(context).<method>() for actions
  ▼
QuarryRepository  (ChangeNotifier — the shared "controller")
  │  holds in-memory master data, guards mutations with _requireWrite(),
  │  optimistic update + rollback, calls notifyListeners() via _notify()
  ▼
QuarryDataSource / SupabaseDataSource  (the data/API layer)
  │  _client.from(table).select() / .rpc(...), soft-delete RPCs, paged reads
  ▼
Models (*_model.dart)   fromJson / toJson
```

The classic MVVM "ViewModel" and "Controller" are **fused** into `QuarryRepository`
plus `SupabaseDataSource`. Do not try to split them per feature unless a specific
feature's state genuinely outgrows the shared repository — and then extract only
that one feature, driven by need.

## Folder layout

```
lib/
├── main.dart                 # Supabase.initialize, AuthController, AuthScope → RepositoryGate → MaterialApp
├── core/
│   ├── apptheme/             # AppTheme, ThemeController
│   ├── constants/            # app_constants.dart
│   ├── data/                 # QuarryDataSource contract + SupabaseDataSource/LocalDataSource, mappers, session storage
│   ├── enums/
│   ├── network/              # supabase_config.dart (live config / "secrets", read from --dart-define)
│   ├── utils/                # logger, formatters, validators, dimensions, helpers
│   └── widgets/              # shared cross-feature widgets (app_widgets.dart, list_filter_bar.dart, …)
└── features/<name>/
    ├── model/                # plain Dart data classes with fromJson/toJson, plus *_filters.dart pure filter logic
    ├── view/                 # *_page.dart screens
    ├── widgets/              # feature-specific widgets, dialogs, sheets
    ├── controller/           # real state or wiring only (auth, loading) + admin_api.dart — see note
    └── utils/                # feature-specific pure helpers (validators, PDF builders, CSV export)
```

Not every feature has every folder. Most features are just `model/` + `view/` because
their state lives in the shared `QuarryRepository`.

## Where things live (read before "fixing" folders)

- **Filters** (`*_filters.dart`) are pure logic — enums + `abstract final class` of
  static functions, no Flutter UI — and live in each feature's **`model/`**
  (labour, customers, products, trucks, sales, payments).
- **Feature helpers/engines** (PDF builders, CSV export) live in **`utils/`**:
  `challan/utils/challan_pdf.dart`, `more/utils/csv_exporter.dart`,
  `more/utils/export_tables.dart`.
- **`controller/`** holds only real state or app wiring:
  - `auth/controller/` — session state (`AuthController`) plus DI wiring
    (`AuthScope`, `RepositoryGate`).
  - `loading/controller/` — the shared `QuarryRepository` and `RepositoryScope`. This
    "feature" is really the app's data/state hub, not a screen.
  - `admin/controller/admin_api.dart` — stays here on purpose. It is a Supabase Edge
    Function client (an API layer), but it is admin-only and lives outside the
    `QuarryDataSource`/`QuarryRepository` path, so there is no feature data source to
    fold it into. Moving it to `utils/` would misrepresent it as a pure helper, and it
    is the closest thing admin has to its own repository. Leave it in `controller/`.

Renaming folders purely to match a generic MVVM template is discouraged: it churns
imports and tests for no behavioral gain.

## Permissions

Role-based capability flags come from `Permissions.of(context)` (`canWrite`,
`isAdmin`, `isReadOnly`), derived from the `AuthSession`. Mutating UI (FABs, save
buttons) is gated on `canWrite`; `QuarryRepository` also enforces it server-side-ish
via `_requireWrite()` which throws `PermissionDenied`. Form pages can mix in
`ReadOnlyFormGuard` / `AdminOnlyGuard` to pop with a toast on unauthorized entry.

## Conventions for new work

- **New entity screen:** add `model/<thing>.dart` (fromJson/toJson), add read/write
  methods to `QuarryDataSource` + `SupabaseDataSource` (+ `LocalDataSource`), expose
  state/methods on `QuarryRepository`, and build the `view/*_page.dart` reading
  `RepositoryScope.of(context)`.
- **List search/filter:** put pure filter logic in `model/<thing>_filters.dart` as an
  `abstract final class` of static functions (see `labour_filters.dart`) so it is
  unit-testable without a widget.
- **Feature widgets:** extract reusable dialogs/sheets/components into
  `features/<name>/widgets/`; keep `*_page.dart` focused on layout + state wiring.
- **Never** call `http` or the raw Supabase client for quarry data from a view or
  widget; go through the repository and data source.
- **Async safety:** guard `notifyListeners()` against disposal (the repository's
  `_disposed` / `_notify()` pattern); check `mounted` before using `context` after an
  `await` in a widget.
- **Unbounded reads:** loads/payments/expenses must use paged reads / summaries, never
  a full-table read against the server.
