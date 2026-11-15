import 'package:flutter_test/flutter_test.dart';
import 'package:laterite_app/core/widgets/paged_list_controller.dart';

void main() {
  group('PagedListController', () {
    test('initial state is empty, not loading, hasMore = true', () {
      final c = PagedListController<_Item>(
        fetch: ({required int offset, required int limit}) async => [],
        idOf: (i) => i.id,
      );

      expect(c.items, isEmpty);
      expect(c.isLoading, false);
      expect(c.isLoadingFirst, false);
      expect(c.hasMore, true);
      expect(c.error, null);

      c.dispose();
    });

    test('loadFirst fetches page 0 and sets items', () async {
      final fetcher = _MockFetcher();
      final c = PagedListController<_Item>(
        fetch: fetcher.fetch,
        idOf: (i) => i.id,
      );

      final future = c.loadFirst();
      expect(c.isLoading, true);
      expect(c.isLoadingFirst, true);

      await future;

      expect(c.items.map((i) => i.id), ['1', '2', '3']);
      expect(c.isLoading, false);
      expect(c.isLoadingFirst, false);
      expect(c.hasMore, false); // Only 3 items, limit is 20, so no more.
      expect(fetcher.calls, [
        {'offset': 0, 'limit': kPageSize},
      ]);

      c.dispose();
    });

    test('hasMore = false when fewer than limit+1 rows returned', () async {
      final fetcher = _MockFetcher(
        pages: [
          // Page 0: exactly kPageSize items (no sentinel) → hasMore = false
          List.generate(kPageSize, (i) => _Item('$i')),
        ],
      );
      final c = PagedListController<_Item>(
        fetch: fetcher.fetch,
        idOf: (i) => i.id,
      );

      await c.loadFirst();

      expect(c.items, hasLength(kPageSize));
      expect(c.hasMore, false);

      c.dispose();
    });

    test('hasMore = true when limit+1 rows returned', () async {
      final fetcher = _MockFetcher(
        pages: [
          // Page 0: kPageSize+1 items → hasMore = true, keeps only first kPageSize
          List.generate(kPageSize + 1, (i) => _Item('$i')),
        ],
      );
      final c = PagedListController<_Item>(
        fetch: fetcher.fetch,
        idOf: (i) => i.id,
      );

      await c.loadFirst();

      expect(c.items, hasLength(kPageSize));
      expect(c.hasMore, true);

      c.dispose();
    });

    test('loadMore appends the next page', () async {
      final fetcher = _MockFetcher(
        pages: [
          // Page 0: 21 items (sentinel triggers hasMore = true)
          List.generate(kPageSize + 1, (i) => _Item('page0-$i')),
          // Page 1: 10 items (no sentinel, hasMore = false)
          List.generate(10, (i) => _Item('page1-$i')),
        ],
      );
      final c = PagedListController<_Item>(
        fetch: fetcher.fetch,
        idOf: (i) => i.id,
      );

      await c.loadFirst();
      expect(c.items, hasLength(kPageSize));
      expect(c.hasMore, true);
      expect(fetcher.calls, hasLength(1));

      await c.loadMore();
      expect(c.items, hasLength(kPageSize + 10));
      expect(c.hasMore, false);
      expect(fetcher.calls, [
        {'offset': 0, 'limit': kPageSize},
        {'offset': kPageSize, 'limit': kPageSize},
      ]);

      c.dispose();
    });

    test('loadMore is a no-op when hasMore = false', () async {
      final fetcher = _MockFetcher(
        pages: [
          List.generate(
            5,
            (i) => _Item('$i'),
          ), // Fewer than kPageSize → no more
        ],
      );
      final c = PagedListController<_Item>(
        fetch: fetcher.fetch,
        idOf: (i) => i.id,
      );

      await c.loadFirst();
      expect(c.hasMore, false);
      expect(fetcher.calls, hasLength(1));

      await c.loadMore();
      expect(fetcher.calls, hasLength(1)); // No second call.

      c.dispose();
    });

    test('loadMore is a no-op when already loading', () async {
      final fetcher = _MockFetcher(
        delayMs: 100,
        pages: [List.generate(kPageSize + 1, (i) => _Item('$i'))],
      );
      final c = PagedListController<_Item>(
        fetch: fetcher.fetch,
        idOf: (i) => i.id,
      );

      final future1 = c.loadFirst();
      final future2 = c.loadMore(); // Called while loadFirst is in flight.

      await future1;
      await future2;

      expect(fetcher.calls, hasLength(1)); // Only the first load happened.

      c.dispose();
    });

    test('de-duplicates items by id across pages', () async {
      final fetcher = _MockFetcher(
        pages: [
          // Page 0: items 0..20 (21 items, sentinel triggers hasMore = true)
          List.generate(kPageSize + 1, (i) => _Item('$i')),
          // Page 1: items 18..28 (11 items; 18, 19 are duplicates from page 0)
          List.generate(11, (i) => _Item('${i + 18}')),
        ],
      );
      final c = PagedListController<_Item>(
        fetch: fetcher.fetch,
        idOf: (i) => i.id,
      );

      await c.loadFirst();
      // Page 0: keeps only first kPageSize (0..19)
      expect(c.items.map((i) => i.id), List.generate(kPageSize, (i) => '$i'));

      await c.loadMore();
      // Page 1: items 18, 19 already in set → skipped; items 20..28 are new.
      expect(c.items.map((i) => i.id), [
        ...List.generate(kPageSize, (i) => '$i'),
        ...['20', '21', '22', '23', '24', '25', '26', '27', '28'],
      ]);

      c.dispose();
    });

    test('reload clears items and refetches from page 0', () async {
      final fetcher = _MockFetcher(
        pages: [
          List.generate(kPageSize + 1, (i) => _Item('first-$i')),
          List.generate(10, (i) => _Item('second-$i')),
        ],
      );
      final c = PagedListController<_Item>(
        fetch: fetcher.fetch,
        idOf: (i) => i.id,
      );

      await c.loadFirst();
      expect(c.items, hasLength(kPageSize));
      expect(c.items.first.id, 'first-0');

      await c.loadMore();
      expect(c.items, hasLength(kPageSize + 10));

      // Now reload — should clear and start from page 0 again.
      fetcher.resetPageIndex();
      fetcher.pages = [List.generate(5, (i) => _Item('reloaded-$i'))];
      await c.reload();

      expect(c.items, hasLength(5));
      expect(c.items.first.id, 'reloaded-0');
      expect(c.hasMore, false);

      c.dispose();
    });

    test('error is captured and exposed, items are unchanged', () async {
      final fetcher = _MockFetcher(shouldFail: true);
      final c = PagedListController<_Item>(
        fetch: fetcher.fetch,
        idOf: (i) => i.id,
      );

      await c.loadFirst();

      expect(c.items, isEmpty);
      expect(c.error, contains('mock fetch failure'));
      expect(c.isLoading, false);

      c.dispose();
    });

    test('retry on first load calls loadFirst again', () async {
      final fetcher = _MockFetcher(shouldFail: true);
      final c = PagedListController<_Item>(
        fetch: fetcher.fetch,
        idOf: (i) => i.id,
      );

      await c.loadFirst();
      expect(c.error, contains('mock fetch failure'));
      expect(fetcher.calls, hasLength(1));

      // Now fix the fetcher and retry.
      fetcher.shouldFail = false;
      fetcher.pages = [List.generate(3, (i) => _Item('$i'))];
      await c.retry();

      expect(c.items, hasLength(3));
      expect(c.error, null);
      expect(fetcher.calls, hasLength(2));

      c.dispose();
    });

    test('retry after a page load failure calls loadMore', () async {
      final fetcher = _MockFetcher(
        pages: [List.generate(kPageSize + 1, (i) => _Item('$i'))],
      );
      final c = PagedListController<_Item>(
        fetch: fetcher.fetch,
        idOf: (i) => i.id,
      );

      await c.loadFirst();
      expect(c.items, hasLength(kPageSize));
      expect(c.hasMore, true);

      // Now make the next page fail.
      fetcher.shouldFail = true;
      await c.loadMore();

      expect(c.error, contains('mock fetch failure'));
      expect(c.items, hasLength(kPageSize)); // Items unchanged.

      // Fix and retry.
      fetcher.shouldFail = false;
      fetcher.pages.add(List.generate(5, (i) => _Item('page1-$i')));
      await c.retry();

      expect(c.error, null);
      expect(c.items, hasLength(kPageSize + 5));

      c.dispose();
    });

    test('notifyListeners is called on state changes', () async {
      final fetcher = _MockFetcher(
        delayMs: 50,
        pages: [List.generate(3, (i) => _Item('$i'))],
      );
      final c = PagedListController<_Item>(
        fetch: fetcher.fetch,
        idOf: (i) => i.id,
      );

      var notifyCount = 0;
      c.addListener(() => notifyCount++);

      await c.loadFirst();

      // Should notify at least twice: once when loading starts, once when done.
      expect(notifyCount, greaterThanOrEqualTo(2));

      c.dispose();
    });

    test('does not notify after dispose', () async {
      final fetcher = _MockFetcher(
        delayMs: 100,
        pages: [List.generate(3, (i) => _Item('$i'))],
      );
      final c = PagedListController<_Item>(
        fetch: fetcher.fetch,
        idOf: (i) => i.id,
      );

      var notifyCount = 0;
      c.addListener(() => notifyCount++);

      final future = c.loadFirst();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      // One notification should have fired (loading started).
      final countBeforeDispose = notifyCount;

      c.dispose(); // Dispose while fetch is in flight.
      await future;

      // No additional notifications after dispose.
      expect(notifyCount, countBeforeDispose);
    });
  });
}

// ── Test doubles ─────────────────────────────────────────────────────────────

class _Item {
  _Item(this.id);
  final String id;
}

class _MockFetcher {
  _MockFetcher({
    this.delayMs = 0,
    this.shouldFail = false,
    List<List<_Item>>? pages,
  }) : pages =
           pages ??
           [
             [_Item('1'), _Item('2'), _Item('3')],
           ];

  final int delayMs;
  bool shouldFail;
  List<List<_Item>> pages;

  final List<Map<String, int>> calls = [];
  int _pageIndex = 0;

  void resetPageIndex() => _pageIndex = 0;

  Future<List<_Item>> fetch({required int offset, required int limit}) async {
    calls.add({'offset': offset, 'limit': limit});
    if (delayMs > 0) {
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    }
    if (shouldFail) throw Exception('mock fetch failure');
    if (_pageIndex >= pages.length) return [];
    return pages[_pageIndex++];
  }
}
