/// Where the next chunk of a keyset-paged export starts.
///
/// [at] is the date column of the last row already read, EXACTLY as the server
/// sent it (a string such as `2026-04-01T06:00:00.123456+00:00`), and [id] is
/// that row's id. Both are kept as raw strings on purpose: parsing [at] into a
/// `DateTime` would round it to milliseconds on the web and to microseconds
/// elsewhere in a way that is not guaranteed to match what Postgres holds, and
/// a cursor that is a hair off silently skips or repeats rows.
class ExportCursor {
  const ExportCursor({required this.at, required this.id});

  final String at;
  final String id;

  @override
  bool operator ==(Object other) =>
      other is ExportCursor && other.at == at && other.id == id;

  @override
  int get hashCode => Object.hash(at, id);

  @override
  String toString() => 'ExportCursor($at, $id)';
}

/// One chunk of an export: up to `limit` rows, newest first, and the cursor
/// for the chunk after it. [next] is null when this chunk is the last one, so
/// a caller never has to ask for a chunk that turns out to be empty.
///
/// [rows] are maps in the same camelCase shape every other paged reader
/// returns (what `LoadEntry.fromJson` and friends consume), so an export
/// formats a row exactly as the app does. Only the cursor is built from the
/// raw server strings.
class ExportChunk {
  const ExportChunk({required this.rows, required this.next});

  final List<Map<String, dynamic>> rows;
  final ExportCursor? next;
}

/// Keyset paging over rows that are already in memory, for the local data
/// source and the test doubles. Same contract as the server query:
///
///   order by date desc, id desc
///   where  date < cursor.at  or  (date = cursor.at and id < cursor.id)
///
/// [dateKey] is the camelCase key of the date column (`loadedAt`, `paidAt`,
/// `spentAt`). Dates compare as the strings stored, which is how every local
/// ordering in this app already works.
ExportChunk keysetChunk(
  List<Map<String, dynamic>> source, {
  required String dateKey,
  required int limit,
  ExportCursor? cursor,
}) {
  assert(limit > 0, 'limit must be positive');

  String at(Map<String, dynamic> r) => r[dateKey] as String? ?? '';
  String id(Map<String, dynamic> r) => r['id'] as String? ?? '';

  final ordered = List<Map<String, dynamic>>.of(source)
    ..sort((a, b) {
      final byDate = at(b).compareTo(at(a));
      return byDate != 0 ? byDate : id(b).compareTo(id(a));
    });

  final after = cursor == null
      ? ordered
      : ordered.where((r) {
          final c = at(r).compareTo(cursor.at);
          return c < 0 || (c == 0 && id(r).compareTo(cursor.id) < 0);
        }).toList();

  // One row more than asked for, to know whether another chunk exists.
  final page = after.take(limit + 1).toList();
  if (page.length <= limit) {
    return ExportChunk(rows: page, next: null);
  }
  final kept = page.take(limit).toList();
  return ExportChunk(
    rows: kept,
    next: ExportCursor(at: at(kept.last), id: id(kept.last)),
  );
}
