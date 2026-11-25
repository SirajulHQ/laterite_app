/// Keyset cursor for a paged CSV export, keeping [at] as the raw server string.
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

/// One chunk of an export (newest first) and the cursor for the next chunk.
class ExportChunk {
  const ExportChunk({required this.rows, required this.next});

  final List<Map<String, dynamic>> rows;
  final ExportCursor? next;
}

/// Keyset paging over in-memory rows (`order by date desc, id desc`).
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
