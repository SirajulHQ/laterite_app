/// Minimal RFC 4180–style CSV writer. No dependency beyond `dart:core` —
/// every row this app exports is a small flat record (one row per
/// product/customer/truck/...), so a hand-rolled writer is simpler and safer
/// than pulling in a package for it.
///
/// [headers] becomes the first line. Each entry of [rows] must have the same
/// length as [headers]. A `null` cell becomes an empty field. Every cell is
/// quoted if (and only if) it contains a comma, a double quote, or a
/// newline — the three characters that are otherwise ambiguous in CSV —
/// with any internal double quote doubled, per RFC 4180 §2.
String toCsv(List<String> headers, List<List<Object?>> rows) {
  final buffer = StringBuffer();
  buffer.write(_csvLine(headers));
  for (final row in rows) {
    assert(
      row.length == headers.length,
      'CSV row has ${row.length} cells, expected ${headers.length} to match '
      'the header.',
    );
    buffer.write(_csvLine(row));
  }
  return buffer.toString();
}

String _csvLine(List<Object?> cells) =>
    '${cells.map(_csvCell).join(',')}\n';

String _csvCell(Object? value) {
  final text = value?.toString() ?? '';
  final needsQuoting =
      text.contains(',') || text.contains('"') || text.contains('\n') ||
      text.contains('\r');
  if (!needsQuoting) return text;
  return '"${text.replaceAll('"', '""')}"';
}
