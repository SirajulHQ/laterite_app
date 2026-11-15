import 'package:flutter/foundation.dart';

/// Page size used for all paged list reads in this app.
const int kPageSize = 20;

/// Function signature for a paged fetch: returns [limit]+1 items (the extra
/// row is the end-of-list sentinel — keep only the first [limit] and set
/// [PagedListController.hasMore] = false when fewer than [limit]+1 arrive).
typedef PagedFetch<T> = Future<List<T>> Function({
  required int offset,
  required int limit,
});

/// State for a paginated list screen.
///
/// Holds the loaded items, loading/error/end-of-list flags, and the
/// deduplication set. Calls to [loadFirst] reset everything and fetch page 0;
/// [loadMore] appends the next page (no-op when already loading or at the
/// end); [reload] is an alias for [loadFirst] used after a save/delete/restore
/// so the visible list reflects the latest server state.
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

  /// True while any page (first or subsequent) is being fetched.
  bool get isLoading => _isLoading;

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
  Future<void> loadFirst() async {
    if (_isLoading) return;
    _items.clear();
    _ids.clear();
    _offset = 0;
    _hasMore = true;
    _error = null;
    _isLoading = true;
    _isLoadingFirst = true;
    _notifyIfAlive();
    await _fetchPage();
  }

  /// Alias for [loadFirst] — called after a successful save/edit/delete so
  /// the visible list is reloaded from the top.
  Future<void> reload() => loadFirst();

  /// Appends the next page. No-op when already loading or no more pages.
  Future<void> loadMore() async {
    if (_isLoading || !_hasMore) return;
    _error = null;
    _isLoading = true;
    _isLoadingFirst = false;
    _notifyIfAlive();
    await _fetchPage();
  }

  /// Retries the last failed page fetch.
  Future<void> retry() => _items.isEmpty ? loadFirst() : loadMore();

  // ── Internal ────────────────────────────────────────────────────────────

  Future<void> _fetchPage() async {
    try {
      // Request limit+1 so we can detect end-of-list without a count query.
      final raw = await fetch(offset: _offset, limit: kPageSize);

      if (_disposed) return;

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
      if (_disposed) return;
      _error = e.toString();
      // Items and offset are unchanged — the user sees what was already loaded
      // and gets a retry option.
    } finally {
      if (!_disposed) {
        _isLoading = false;
        _isLoadingFirst = false;
        _notifyIfAlive();
      }
    }
  }
}
