# Laterite Architecture

Supabase-backed, feature-first Flutter app with one centralised state
repository and `InheritedNotifier` dependency injection. No Provider, no
Riverpod, no `go_router`, no per-feature REST viewmodels.

## Rules the app already follows

1. **One data abstraction.** All quarry data goes through `QuarryDataSource`
   (`core/data/`), implemented by `SupabaseDataSource` (prod) and
   `LocalDataSource` (`--dart-define=DATA_SOURCE=local`). Views and widgets
   never touch `http` or `Supabase.instance.client` for quarry data.

2. **One state hub, with two write strategies.** `QuarryRepository`
   (a `ChangeNotifier` in `features/loading/controller/quarry_repository.dart`)
   owns the shared master data and all mutations, guards writes with
   `_requireWrite()`, and notifies via the disposal-safe `_notify()`.
   - **Master data** (products, customers, trucks, labour) uses
     **optimistic update with rollback**: the in-memory copy changes first, and
     if the server call fails the change is rolled back.
   - **Loads, payments and expenses** use **confirm-then-notify**: nothing
     changes in memory until the server answers, so there is nothing to roll
     back. These three are never cached — screens page them from the server on
     demand.

3. **DI via `InheritedNotifier` scopes.** `AuthScope` exposes `AuthController`;
   `RepositoryScope` (`features/loading/controller/repository_scope.dart`)
   exposes `QuarryRepository`; `RepositoryGate` builds and disposes a
   session-scoped repository when auth changes.

4. **Imperative routing.** `Navigator.push(MaterialPageRoute(...))`; no central
   route table.

5. **Folder meaning.** `model/` = data classes (`fromJson`/`toJson`) + pure
   `*_filters.dart`; `view/` = `*_page.dart` screens; `widgets/` = feature
   dialogs/sheets/tiles; `controller/` = real state or DI wiring only;
   `utils/` = pure feature helpers (PDF, CSV). `admin/controller/admin_api.dart`
   stays put — it is an admin-only Edge Function client, the closest thing admin
   has to a repository.

6. **Permissions.** `Permissions.of(context)` (`canWrite`, `isAdmin`,
   `isReadOnly`) gates mutating UI; the repository re-checks via
   `_requireWrite()` and throws `PermissionDenied`. Form pages may mix in
   `ReadOnlyFormGuard` / `AdminOnlyGuard` to pop with a toast on unauthorized
   entry.

7. **Async safety.** Guard `notifyListeners()` against disposal (the
   `_disposed` / `_notify()` pattern); check `mounted` before using `context`
   after an `await` in a widget.

8. **Unbounded reads are banned.** Loads, payments and expenses use paged reads
   and summaries, never a full-table read against the server.

9. **Tests mirror `lib/`.** The suite under `test/` has about 1045 tests and
   follows the same folder shape as the code it covers.

## Rules this reorg adds

10. **One entity lives in one feature — except the repository and its core
    models, which live in `loading/`.** The `loading/` feature is the app's
    data/state hub: it holds `QuarryRepository`, `RepositoryScope`, and the core
    load model (`loading/model/load_entry.dart`). Everything else about a given
    entity — its screens, filters, dialogs — lives in that entity's own feature
    (loads: `sales/`).

11. **File name matches its primary class.** The state hub is
    `quarry_repository.dart` (`QuarryRepository`); its scope is
    `repository_scope.dart` (`RepositoryScope`). No `_controller` / `_provider`
    suffix for things that are a repository or an `InheritedNotifier`.

12. **No empty folders.** A feature folder exists only when it holds code.

13. **Extract repeated UI.** Dialogs, sheets and tiles that grow past a screen
    of code, or are reused across screens, move to `features/<name>/widgets/`
    (or `core/widgets/` when cross-feature). Pages keep layout and state wiring
    only.

## Where things go

| You are adding… | Put it here | Then wire it by… |
|---|---|---|
| **A new screen** | `features/<feature>/view/<thing>_page.dart` | reading `RepositoryScope.of(context)` to rebuild; `RepositoryScope.read(context).<method>()` for actions; reach it via `Navigator.push(MaterialPageRoute(...))` |
| **A new dialog or sheet** | `features/<feature>/widgets/<thing>_dialog.dart` (or `_sheet.dart`) | import it from the page; keep it a self-contained widget, not a private class in the page |
| **A new filter** | `features/<feature>/model/<thing>_filters.dart` as an `abstract final class` of static functions | call from the list page; unit-test without a widget |
| **A new server call** | a method on `QuarryDataSource` + `SupabaseDataSource` + `LocalDataSource`, exposed through `QuarryRepository` | views call the repository, never `http` or the raw client; choose optimistic-rollback (master data) or confirm-then-notify (loads/payments/expenses) per rule 2; page large reads |
| **A new migration** | under `supabase/` (owned by the backend, outside `lib/`) | keep model `fromJson`/`toJson` and the data source in step with the schema; never edit `supabase/` as part of a Dart refactor |
