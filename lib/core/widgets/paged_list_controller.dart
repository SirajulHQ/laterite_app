import 'package:flutter/foundation.dart';

/// Page size used for all paged list reads in this app.
const int kPageSize = 20;

/// Function signature for a paged fetch: returns [limit]+1 items (the extra
/// row is the end-of-list sentinel — keep only the first [limit] and set
/// [PagedListController.hasMore] = false when fewer than [limit]+1 arrive).
typedef PagedFetch<T> =
    Future<List<T>> Function({required int offset, required int limit});

/// State for a paginated list screen.
///
/// Holds the loaded items, loading/error/end-of-list flags, and the
/// deduplication set. Calls to [loadFirst] reset everything and fetch page 0;
/// [loadMore] appends the next page (no-op when already loading or at the
/// end); [reload] is an alias for [loadFirst] used after a save/delete/restore
/// so the visible list reflects the latest server state.
///
/// **The latest request wins.** Every [loadFirst] starts immediately and bumps
/// a generation counter; a reply that belongs to an older generation (an
/// earlier [loadFirst], a [loadMore], or a [refresh] that was superseded) is
/// discarded when it arrives, whatever order the replies come back in. So a
/// fast typist who changes a search five times always ends on the list for the
/// last one, and a filter change while a page is still loading can never have
/// that page appended to the new list.
///
/// **[refresh] is for pull-to-refresh and background refreshes.** Unlike
/// [loadFirst] it does not clear the list first: it fetches page 0 and swaps
/// it in only if that succeeds. On failure it throws and leaves the items, the
/// offset and the end-of-list flag exactly as they were, so a failed pull never
/// wipes what the user is looking at. It never takes over a [loadFirst] that is
/// already running (that load is already the freshest thing in flight).
///
/// Duplicate items (same `id`) are silently dropped on append — this prevents
/// a row that was written between two page fetches from appearing twice.
///
/// Pure [ChangeNotifier] with no Flutter/widget dependency so it is fully
/// testable with plain Dart.
class PagedListController<T> extends ChangeNotifier {
  PagedListController({required this.fetch, required this.idOf});

  /// The function that fetches one page. Provided at construction so the
  /// controller does not need to know about repository types.
  final PagedFetch<T> fetch;

  /// Extracts the unique id from an item. Used for deduplication.
  final String Function(T) idOf;

  final List<T> _items = [];
  final Set<String> _ids = {};

  /// The loaded items, in server order (newest first for loads).
  List<T> get items => List.unmodifiable(_items);

  bool _isLoading = false;

  /// True while a [refresh] is the request in flight. It occupies the same
  /// "one request at a time" slot as a page load (so [loadMore] waits for it)
  /// but is not reported through [isLoading]: the pull-to-refresh spinner is
  /// the indicator, and the list's bottom row must not flash a second one.
  bool _isRefreshing = false;

  /// Bumped by every request that supersedes the ones before it. A reply that
  /// finds the counter has moved on is stale and is thrown away.
  int _generation = 0;

  /// The current generation. A caller that wants to know whether a
  /// [loadFirst] started after some moment can compare this against a value it
  /// read earlier.
  int get generation => _generation;

  /// True while any page (first or subsequent) is being fetched by a
  /// [loadFirst] or [loadMore]. Not true during a [refresh].
  bool get isLoading => _isLoading && !_isRefreshing;

  bool _isLoadingFirst = false;

  /// True while the very first page is being fetched (no items yet).
  /// Use this to show a full-screen skeleton / loading state.
  bool get isLoadingFirst => _isLoadingFirst;

  bool _hasMore = true;

  /// False once the last page returned fewer than [kPageSize]+1 rows.
  bool get hasMore => _hasMore;

  String? _error;

  /// Error message from the most recent failed page load. Non-null only
  /// when a page failed; cleared on the next successful load.
  String? get error => _error;

  int _offset = 0;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notifyIfAlive() {
    if (!_disposed) notifyListeners();
  }

  // ── Public API ──────────────────────────────────────────────────────────

  /// Clears everything and fetches page 0. Use on first open and after any
  /// save/delete/restore so the list reflects the current server state.
  ///
  /// Always runs, even if another request is in flight: it supersedes it (see
  /// the class comment), so a request is never silently dropped.
  Future<void> loadFirst() {
    final gen = ++_generation;
    _items.clear();
    _ids.clear();
    _offset = 0;
    _hasMore = true;
    _error = null;
    _isLoading = true;
    _isLoadingFirst = true;
    _isRefreshing = false;
    _notifyIfAlive();
    return _fetchPage(gen);
  }

  /// Alias for [loadFirst] — called after a successful save/edit/delete so
  /// the visible list is reloaded from the top.
  Future<void> reload() => loadFirst();

  /// Fetches page 0 and replaces the list with it, but only if the fetch
  /// succeeds. Used for pull-to-refresh and quiet background refreshes.
  ///
  /// On failure this **throws and changes nothing**: the items, offset,
  /// end-of-list flag and error stay as they were, so the caller can show a
  /// toast over a list that is still there. If a newer request supersedes this
  /// one, its result (or failure) is discarded and this returns normally.
  /// Does nothing while a [loadFirst] is running.
  Future<void> refresh() async {
    if (_isLoadingFirst) return;
    final gen = ++_generation;
    _isLoading = true;
    _isRefreshing = true;
    try {
      final raw = await fetch(offset: 0, limit: kPageSize);
      if (_disposed || gen != _generation) return;

      final hasMore = raw.length > kPageSize;
      final page = hasMore ? raw.sublist(0, kPageSize) : raw;
      _items.clear();
      _ids.clear();
      var added = 0;
      for (final item in page) {
        if (_ids.add(idOf(item))) {
          _items.add(item);
          added++;
        }
      }
      _offset = added;
      _hasMore = hasMore;
      _error = null;
    } catch (_) {
      if (_disposed || gen != _generation) return;
      rethrow;
    } finally {
      if (!_disposed && gen == _generation) {
        _isLoading = false;
        _isRefreshing = false;
        _notifyIfAlive();
      }
    }
  }

  /// Appends the next page. No-op when a request is already in flight or there
  /// are no more pages. If a [loadFirst] starts while this is running, this
  /// page's reply is discarded when it arrives.
  Future<void> loadMore() async {
    if (_isLoading || !_hasMore) return;
    _error = null;
    _isLoading = true;
    _isLoadingFirst = false;
    _notifyIfAlive();
    await _fetchPage(_generation);
  }

  /// Retries the last failed page fetch.
  Future<void> retry() => _items.isEmpty ? loadFirst() : loadMore();

  // ── Internal ────────────────────────────────────────────────────────────

  Future<void> _fetchPage(int gen) async {
    try {
      // Request limit+1 so we can detect end-of-list without a count query.
      final raw = await fetch(offset: _offset, limit: kPageSize);

      // A newer request has superseded this one: its reply is stale.
      if (_disposed || gen != _generation) return;

      // End-of-list detection: fewer than kPageSize+1 rows means no more.
      final hasMore = raw.length > kPageSize;
      final page = hasMore ? raw.sublist(0, kPageSize) : raw;

      // De-duplicate by id: items written between two page fetches can appear
      // in both the previous page tail and the new page head.
      var added = 0;
      for (final item in page) {
        final id = idOf(item);
        if (_ids.add(id)) {
          _items.add(item);
          added++;
        }
      }

      _offset += added;
      _hasMore = hasMore;
      _error = null;
    } catch (e) {
      if (_disposed || gen != _generation) return;
      _error = e.toString();
      // Items and offset are unchanged — the user sees what was already loaded
      // and gets a retry option.
    } finally {
      // Only the current request owns the loading flags; a stale one that was
      // superseded must not clear them out from under its successor.
      if (!_disposed && gen == _generation) {
        _isLoading = false;
        _isLoadingFirst = false;
        _notifyIfAlive();
      }
    }
  }
}
