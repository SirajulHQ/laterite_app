import 'dart:async';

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

  group('PagedListController: the latest request wins', () {
    PagedListController<_Item> build(_ControlledFetcher f) =>
        PagedListController<_Item>(fetch: f.fetch, idOf: (i) => i.id);

    List<_Item> items(String prefix, int n) =>
        List.generate(n, (i) => _Item('$prefix$i'));

    test('a loadFirst while another is running is not dropped', () async {
      final f = _ControlledFetcher();
      final c = build(f);

      final first = c.loadFirst();
      final second = c.loadFirst();
      expect(f.calls, hasLength(2), reason: 'the second request really ran');

      f.calls[1].complete(items('b', 2));
      await second;
      f.calls[0].complete(items('a', 2));
      await first;

      expect(c.items.map((i) => i.id), ['b0', 'b1']);
      expect(c.isLoading, isFalse);
      expect(c.isLoadingFirst, isFalse);
      c.dispose();
    });

    test('an older reply that arrives first is discarded, not shown', () async {
      final f = _ControlledFetcher();
      final c = build(f);

      final first = c.loadFirst();
      final second = c.loadFirst();

      f.calls[0].complete(items('a', 2));
      await first;
      // The newer request is still in flight, so the old rows must not appear
      // and the list must still read as "loading".
      expect(c.items, isEmpty);
      expect(c.isLoadingFirst, isTrue);

      f.calls[1].complete(items('b', 3));
      await second;
      expect(c.items.map((i) => i.id), ['b0', 'b1', 'b2']);
      expect(c.isLoadingFirst, isFalse);
      c.dispose();
    });

    test('a fast typist: five rapid reloads, replies in any order, end on '
        'the last one', () async {
      final f = _ControlledFetcher();
      final c = build(f);

      final futures = [for (var i = 0; i < 5; i++) c.loadFirst()];
      expect(f.calls, hasLength(5));

      for (final i in [2, 0, 4, 1, 3]) {
        f.calls[i].complete(items('r$i-', 1));
      }
      await Future.wait(futures);

      expect(c.items.map((i) => i.id), ['r4-0']);
      expect(c.isLoading, isFalse);
      c.dispose();
    });

    test('a loadFirst discards an in-flight loadMore, whichever replies '
        'first', () async {
      for (final moreRepliesFirst in [true, false]) {
        final f = _ControlledFetcher();
        final c = build(f);

        // A full first page, so there is a next page to load.
        final initial = c.loadFirst();
        f.calls[0].complete(items('p0-', kPageSize + 1));
        await initial;
        expect(c.hasMore, isTrue);

        final more = c.loadMore();
        expect(f.calls, hasLength(2));
        expect(f.calls[1].offset, kPageSize);

        // The filter changes while that page is still loading.
        final reload = c.loadFirst();
        expect(f.calls, hasLength(3));

        if (moreRepliesFirst) {
          f.calls[1].complete(items('late-', 4));
          await more;
          f.calls[2].complete(items('new-', 2));
          await reload;
        } else {
          f.calls[2].complete(items('new-', 2));
          await reload;
          f.calls[1].complete(items('late-', 4));
          await more;
        }

        expect(
          c.items.map((i) => i.id),
          ['new-0', 'new-1'],
          reason:
              'the old filter\'s page was not appended (moreRepliesFirst: '
              '$moreRepliesFirst)',
        );
        expect(c.hasMore, isFalse);
        expect(c.isLoading, isFalse);
        c.dispose();
      }
    });

    test('a stale failure does not set an error on the newer list', () async {
      final f = _ControlledFetcher();
      final c = build(f);

      final first = c.loadFirst();
      final second = c.loadFirst();

      f.calls[0].fail(StateError('old request failed'));
      await first;
      expect(c.error, isNull);
      expect(c.isLoadingFirst, isTrue);

      f.calls[1].complete(items('b', 1));
      await second;
      expect(c.error, isNull);
      expect(c.items.map((i) => i.id), ['b0']);
      c.dispose();
    });
  });

  group('PagedListController.refresh', () {
    PagedListController<_Item> build(_ControlledFetcher f) =>
        PagedListController<_Item>(fetch: f.fetch, idOf: (i) => i.id);

    List<_Item> items(String prefix, int n) =>
        List.generate(n, (i) => _Item('$prefix$i'));

    /// Loads a full first page, then a second one of 5, leaving 25 rows.
    Future<PagedListController<_Item>> loaded25(_ControlledFetcher f) async {
      final c = build(f);
      final first = c.loadFirst();
      f.calls[0].complete(items('p0-', kPageSize + 1));
      await first;
      final more = c.loadMore();
      f.calls[1].complete(items('p1-', 5));
      await more;
      expect(c.items, hasLength(25));
      return c;
    }

    test('replaces the list with page 0 and resets paging on success', () async {
      final f = _ControlledFetcher();
      final c = await loaded25(f);

      final refresh = c.refresh();
      f.calls[2].complete(items('fresh-', 3));
      await refresh;

      expect(c.items.map((i) => i.id), ['fresh-0', 'fresh-1', 'fresh-2']);
      expect(c.hasMore, isFalse);
      expect(c.error, isNull);

      // Paging restarted from the top: with a full page, the next loadMore asks
      // for offset == the rows now held.
      final full = c.refresh();
      f.calls[3].complete(items('again-', kPageSize + 1));
      await full;
      expect(c.hasMore, isTrue);
      final more = c.loadMore();
      expect(f.calls[4].offset, kPageSize);
      f.calls[4].complete(const []);
      await more;
      c.dispose();
    });

    test('on failure it throws and changes nothing', () async {
      final f = _ControlledFetcher();
      final c = await loaded25(f);
      final before = c.items.map((i) => i.id).toList();

      final refresh = c.refresh();
      f.calls[2].fail(StateError('network down'));
      await expectLater(refresh, throwsA(isA<StateError>()));

      expect(c.items.map((i) => i.id), before, reason: 'the list is kept');
      expect(c.hasMore, isFalse, reason: 'the end-of-list flag is kept');
      expect(c.error, isNull, reason: 'a failed refresh is not a page error');
      expect(c.isLoading, isFalse);

      // ...and the controller is usable afterwards.
      final again = c.refresh();
      f.calls[3].complete(items('ok-', 2));
      await again;
      expect(c.items.map((i) => i.id), ['ok-0', 'ok-1']);
      c.dispose();
    });

    test('keeps the list on screen while it fetches, without showing the '
        'bottom spinner', () async {
      final f = _ControlledFetcher();
      final c = await loaded25(f);

      final refresh = c.refresh();
      expect(c.items, hasLength(25), reason: 'nothing is cleared up front');
      expect(c.isLoading, isFalse, reason: 'no second spinner');
      expect(c.isLoadingFirst, isFalse);

      f.calls[2].complete(items('x', 1));
      await refresh;
      c.dispose();
    });

    test('blocks loadMore while it is running', () async {
      final f = _ControlledFetcher();
      final c = build(f);
      final first = c.loadFirst();
      f.calls[0].complete(items('p0-', kPageSize + 1));
      await first;

      final refresh = c.refresh();
      expect(f.calls, hasLength(2));
      await c.loadMore();
      expect(f.calls, hasLength(2), reason: 'loadMore did not fire a request');

      f.calls[1].complete(items('r', 2));
      await refresh;
      c.dispose();
    });

    test('is superseded by a loadFirst: its reply is discarded and a stale '
        'failure does not throw', () async {
      final f = _ControlledFetcher();
      final c = await loaded25(f);

      final refresh = c.refresh();
      final reload = c.loadFirst();
      expect(f.calls, hasLength(4));

      f.calls[2].fail(StateError('stale refresh failed'));
      await refresh; // completes normally: nothing for the user to be told
      f.calls[3].complete(items('filtered-', 2));
      await reload;

      expect(c.items.map((i) => i.id), ['filtered-0', 'filtered-1']);
      expect(c.error, isNull);
      c.dispose();
    });

    test(
      'a refresh reply that lands after a newer loadFirst is not shown',
      () async {
        final f = _ControlledFetcher();
        final c = await loaded25(f);

        final refresh = c.refresh();
        final reload = c.loadFirst();

        f.calls[3].complete(items('filtered-', 2));
        await reload;
        f.calls[2].complete(items('stale-', 9));
        await refresh;

        expect(c.items.map((i) => i.id), ['filtered-0', 'filtered-1']);
        c.dispose();
      },
    );

    test('does nothing while a loadFirst is running', () async {
      final f = _ControlledFetcher();
      final c = build(f);

      final first = c.loadFirst();
      await c.refresh(); // returns at once, no request, no throw
      expect(f.calls, hasLength(1));

      f.calls[0].complete(items('a', 2));
      await first;
      expect(c.items.map((i) => i.id), ['a0', 'a1']);
      c.dispose();
    });

    test('de-duplicates by id like any other page', () async {
      final f = _ControlledFetcher();
      final c = await loaded25(f);

      final refresh = c.refresh();
      f.calls[2].complete([_Item('same'), _Item('same'), _Item('other')]);
      await refresh;

      expect(c.items.map((i) => i.id), ['same', 'other']);
      c.dispose();
    });
  });
}

// ── Test doubles ─────────────────────────────────────────────────────────────

class _Item {
  _Item(this.id);
  final String id;
}

/// A fetch whose replies the test completes by hand, in any order, so it can
/// control exactly which request answers first.
class _ControlledFetcher {
  final List<_PendingFetch> calls = [];

  Future<List<_Item>> fetch({required int offset, required int limit}) {
    final pending = _PendingFetch(offset);
    calls.add(pending);
    return pending._completer.future;
  }
}

class _PendingFetch {
  _PendingFetch(this.offset);

  final int offset;
  final Completer<List<_Item>> _completer = Completer<List<_Item>>();

  void complete(List<_Item> rows) => _completer.complete(rows);
  void fail(Object error) => _completer.completeError(error);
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
