import 'package:flutter/foundation.dart';

/// Page size used for all paged list reads in this app.
const int kPageSize = 20;

/// Paged fetch returning [limit]+1 items so the caller can detect end-of-list.
typedef PagedFetch<T> =
    Future<List<T>> Function({required int offset, required int limit});

/// State controller for a paginated list screen.
class PagedListController<T> extends ChangeNotifier {
  PagedListController({required this.fetch, required this.idOf});

  final PagedFetch<T> fetch;
  final String Function(T) idOf;

  final List<T> _items = [];
  final Set<String> _ids = {};

  List<T> get items => List.unmodifiable(_items);

  bool _isLoading = false;
  bool _isRefreshing = false;

  int _generation = 0;
  int get generation => _generation;

  bool get isLoading => _isLoading && !_isRefreshing;

  bool _isLoadingFirst = false;
  bool get isLoadingFirst => _isLoadingFirst;

  bool _hasMore = true;
  bool get hasMore => _hasMore;

  String? _error;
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

  /// Clears existing items and fetches page 0, superseding any in-flight load.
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

  Future<void> reload() => loadFirst();

  /// Fetches page 0 without clearing existing items; rethrows on failure.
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
      final raw = await fetch(offset: _offset, limit: kPageSize);
      if (_disposed || gen != _generation) return;

      final hasMore = raw.length > kPageSize;
      final page = hasMore ? raw.sublist(0, kPageSize) : raw;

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
    } finally {
      if (!_disposed && gen == _generation) {
        _isLoading = false;
        _isLoadingFirst = false;
        _notifyIfAlive();
      }
    }
  }
}
