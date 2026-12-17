---
inclusion: always
---

# Laterite App Architecture (steering)

Supabase-backed, feature-first Flutter app with one centralised state repository
and `InheritedNotifier` dependency injection. It is _not_ a per-feature REST MVVM
app: no REST viewmodels, no per-feature API clients, no Provider/Riverpod, no
`go_router`.

The full, authoritative description lives in #[[file:docs/architecture.md]]. Read
it before changing structure. The invariants below must always hold.

## Invariants

- **One data abstraction.** All quarry data goes through `QuarryDataSource`
  (`lib/core/data/quarry_data_source.dart`), implemented by `SupabaseDataSource`
  (prod) and `LocalDataSource` (`--dart-define=DATA_SOURCE=local`). Views and
  widgets never call `http` or `Supabase.instance.client` for quarry data.
- **One state hub, two write strategies.** `QuarryRepository`
  (`lib/features/loading/controller/quarry_repository.dart`, a `ChangeNotifier`)
  owns master data and all mutations; guards writes with `_requireWrite()`;
  notifies via the disposal-safe `_notify()`.
  - Master data (products, customers, trucks, labour): **optimistic update with
    rollback** — in-memory copy changes first, rolled back if the server fails.
  - Loads, payments, expenses: **confirm-then-notify** — nothing changes in memory
    until the server answers, so there is nothing to roll back. Never cached; paged
    from the server, never full-table reads.
- **DI via `InheritedNotifier` scopes.** `AuthScope` exposes `AuthController`;
  `RepositoryScope` (`lib/features/loading/controller/repository_scope.dart`)
  exposes `QuarryRepository`; `RepositoryGate` builds/disposes the session-scoped
  repository when auth changes.
- **Routing:** imperative `Navigator.push(MaterialPageRoute(...))`; no central
  route table.
- **One entity lives in one feature — except the repository and its core models,
  which live in `loading/`.** `loading/` is the data/state hub: `QuarryRepository`,
  `RepositoryScope`, and the core load model
  (`lib/features/loading/model/load_entry.dart`). Everything else about an entity —
  screens, filters, dialogs — lives in that entity's feature. Load screens,
  including `lib/features/sales/view/load_form_page.dart`, live in `sales/`.
- **Folders:** `model/` = data classes (`fromJson`/`toJson`) + pure
  `*_filters.dart`; `view/` = `*_page.dart`; `widgets/` = feature dialogs/sheets/
  tiles; `controller/` = real state or DI wiring only (plus
  `admin/controller/admin_api.dart`, intentionally — an admin-only Edge Function
  client); `utils/` = pure feature helpers (PDF, CSV). No empty folders.
- **Permissions:** `Permissions.of(context)` (`canWrite`, `isAdmin`, `isReadOnly`)
  gates mutating UI; the repository re-checks via `_requireWrite()`, which throws
  `PermissionDenied`.
- **Async safety:** guard `notifyListeners()` against disposal (the
  `_disposed` / `_notify()` pattern); check `mounted` before using `context` after
  an `await`.

## Where things go

| Adding…           | Put it                                                                                                 | Wire by                                                                                                       |
| ----------------- | ------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------- |
| a screen          | `features/<f>/view/<thing>_page.dart`                                                                  | `RepositoryScope.of(context)` to rebuild, `.read(context).<method>()` for actions; reach via `Navigator.push` |
| a dialog or sheet | `features/<f>/widgets/<thing>_dialog.dart`                                                             | import from the page; keep it a self-contained widget, not a private class                                    |
| a filter          | `features/<f>/model/<thing>_filters.dart` (`abstract final class` of statics)                          | call from the list page; unit-test without a widget                                                           |
| a server call     | method on `QuarryDataSource` + `SupabaseDataSource` + `LocalDataSource`, exposed on `QuarryRepository` | optimistic+rollback (master data) or confirm-then-notify (loads/payments/expenses); page large reads          |
| a migration       | under `supabase/` (outside `lib/`)                                                                     | keep models + data source in step with the schema; never edit `supabase/` in a Dart refactor                  |

## Standing rules for every task

1. Before calling any step done, run `flutter analyze` and the full
   `flutter test --concurrency=1`, and confirm both are clean (analyze: no issues;
   tests: the expected passed count).
2. Never run `dart format` over the whole tree — only over files you created in
   that task.
3. Never commit, and never run `supabase db push` (or any `supabase/` migration),
   unless I ask for it in that same message.
