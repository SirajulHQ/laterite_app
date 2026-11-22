import 'package:flutter_test/flutter_test.dart';
import 'package:laterite_app/core/data/quarry_data_source.dart';

/// Keyset paging for the CSV export: [keysetChunk] is what the local data
/// source and the test doubles page with, and its contract is the one the
/// server query implements (`date desc, id desc`, strictly after the cursor).
void main() {
  const sameInstant = '2026-04-01T06:00:00.123456';

  Map<String, dynamic> row(String id, [String at = sameInstant]) => {
    'id': id,
    'loadedAt': at,
  };

  /// n rows that ALL share one timestamp, so only the id tells them apart.
  List<Map<String, dynamic>> identicalRows(int n) => [
    for (var i = 0; i < n; i++) row('id-${i.toString().padLeft(2, '0')}'),
  ];

  /// The plain ordered read the chunks must add up to, written out separately
  /// from the code under test: newest first, then id descending.
  List<String> plainOrder(List<Map<String, dynamic>> rows) {
    final copy = [...rows]
      ..sort((a, b) {
        final byAt = (b['loadedAt'] as String).compareTo(
          a['loadedAt'] as String,
        );
        return byAt != 0
            ? byAt
            : (b['id'] as String).compareTo(a['id'] as String);
      });
    return copy.map((r) => r['id'] as String).toList();
  }

  /// Walks the whole table in chunks of [limit], returning the ids in order
  /// and the size of every chunk.
  ({List<String> ids, List<int> sizes}) walk(
    List<Map<String, dynamic>> rows,
    int limit,
  ) {
    final ids = <String>[];
    final sizes = <int>[];
    ExportCursor? cursor;
    do {
      final chunk = keysetChunk(
        rows,
        dateKey: 'loadedAt',
        limit: limit,
        cursor: cursor,
      );
      ids.addAll(chunk.rows.map((r) => r['id'] as String));
      sizes.add(chunk.rows.length);
      cursor = chunk.next;
      expect(sizes.length, lessThan(100), reason: 'the walk must terminate');
    } while (cursor != null);
    return (ids: ids, sizes: sizes);
  }

  group('keysetChunk over rows with IDENTICAL timestamps', () {
    for (final n in [0, 1, 2, 3, 4, 5, 6, 7]) {
      test('chunk size 2 over $n rows: every row once, in plain order', () {
        final rows = identicalRows(n);
        final result = walk(rows, 2);

        expect(result.ids, plainOrder(rows));
        expect(result.ids.toSet(), hasLength(n), reason: 'no duplicates');
        expect(result.ids, hasLength(n), reason: 'nothing skipped');
      });
    }

    test('an empty collection is one empty, final chunk', () {
      final chunk = keysetChunk(const [], dateKey: 'loadedAt', limit: 2);
      expect(chunk.rows, isEmpty);
      expect(chunk.next, isNull);
    });

    test('an exact multiple of the chunk size has no trailing empty chunk', () {
      for (final n in [2, 4, 6]) {
        final result = walk(identicalRows(n), 2);
        expect(result.sizes, List.filled(n ~/ 2, 2), reason: '$n rows');
      }
    });

    test('a non-multiple ends with a short chunk', () {
      expect(walk(identicalRows(5), 2).sizes, [2, 2, 1]);
      expect(walk(identicalRows(3), 2).sizes, [2, 1]);
      expect(walk(identicalRows(1), 2).sizes, [1]);
    });

    test('other chunk sizes add up to the same order', () {
      final rows = identicalRows(7);
      for (final limit in [1, 3, 4, 7, 8, 500]) {
        expect(walk(rows, limit).ids, plainOrder(rows), reason: 'limit $limit');
      }
    });

    test('the cursor is the last kept row, as raw strings', () {
      final rows = identicalRows(5);
      final chunk = keysetChunk(rows, dateKey: 'loadedAt', limit: 2);
      expect(chunk.rows.map((r) => r['id']), ['id-04', 'id-03']);
      expect(chunk.next, const ExportCursor(at: sameInstant, id: 'id-03'));
    });
  });

  group('keysetChunk with mixed timestamps', () {
    test('groups sharing an instant stay together and in id order', () {
      final rows = [
        row('a-1', '2026-04-03T10:00:00.000001'),
        row('a-2', '2026-04-03T10:00:00.000001'),
        row('b-1', '2026-04-03T10:00:00.000002'),
        row('c-1', '2026-04-02T10:00:00.000000'),
        row('c-2', '2026-04-02T10:00:00.000000'),
        row('c-3', '2026-04-02T10:00:00.000000'),
        row('d-1', '2026-04-01T10:00:00.000000'),
      ];
      for (final limit in [1, 2, 3, 4]) {
        final result = walk(rows, limit);
        expect(result.ids, plainOrder(rows), reason: 'limit $limit');
        expect(result.ids.toSet(), hasLength(rows.length));
      }
    });

    test('a microsecond apart is a different instant', () {
      final rows = [
        row('x', '2026-04-03T10:00:00.000001'),
        row('y', '2026-04-03T10:00:00.000002'),
      ];
      expect(walk(rows, 1).ids, ['y', 'x']);
    });
  });

  group('keysetChunk is immune to changes made mid-walk', () {
    // The reason keyset paging is used for the export at all: with offset
    // paging, a row saved while the export runs shifts every later chunk by
    // one, so a row is repeated or skipped. A cursor names a position in the
    // data, not a count of rows, so it does not move.

    test(
      'a newer row saved after the first chunk changes nothing after it',
      () {
        final rows = identicalRows(6);
        final first = keysetChunk(rows, dateKey: 'loadedAt', limit: 2);
        expect(first.rows.map((r) => r['id']), ['id-05', 'id-04']);

        // A load saved now, newer than everything: it sorts ABOVE the cursor.
        rows.add(row('id-99', '2026-05-01T00:00:00.000000'));

        final seen = [...first.rows.map((r) => r['id'] as String)];
        var cursor = first.next;
        while (cursor != null) {
          final chunk = keysetChunk(
            rows,
            dateKey: 'loadedAt',
            limit: 2,
            cursor: cursor,
          );
          seen.addAll(chunk.rows.map((r) => r['id'] as String));
          cursor = chunk.next;
        }

        expect(seen, ['id-05', 'id-04', 'id-03', 'id-02', 'id-01', 'id-00']);
        expect(
          seen,
          isNot(contains('id-99')),
          reason: 'saved after the cursor',
        );
      },
    );

    test('a row deleted after the first chunk is simply not returned', () {
      final rows = identicalRows(6);
      final first = keysetChunk(rows, dateKey: 'loadedAt', limit: 2);
      rows.removeWhere((r) => r['id'] == 'id-02');

      final rest = keysetChunk(
        rows,
        dateKey: 'loadedAt',
        limit: 10,
        cursor: first.next,
      );
      expect(rest.rows.map((r) => r['id']), ['id-03', 'id-01', 'id-00']);
    });

    test('an older row saved mid-walk lands in a later chunk, once', () {
      final rows = identicalRows(4);
      final first = keysetChunk(rows, dateKey: 'loadedAt', limit: 2);
      rows.add(row('back-dated', '2026-01-01T00:00:00.000000'));

      final rest = keysetChunk(
        rows,
        dateKey: 'loadedAt',
        limit: 10,
        cursor: first.next,
      );
      expect(rest.rows.map((r) => r['id']), ['id-01', 'id-00', 'back-dated']);
    });
  });
}
