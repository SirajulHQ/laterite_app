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
  buffer.write(csvHeaderLine(headers));
  for (final row in rows) {
    buffer.write(csvRowLine(row, columns: headers.length));
  }
  return buffer.toString();
}

/// The header line of a CSV file, newline included: exactly what [toCsv]
/// writes first. For writing a file a piece at a time (a header, then each
/// chunk of rows through [csvRowLine]) instead of building one big string; the
/// two ways of writing produce identical bytes.
String csvHeaderLine(List<String> headers) => _csvLine(headers);

/// One data row of a CSV file, newline included, quoted exactly as [toCsv]
/// quotes it. If [columns] is given, the row must have that many cells (the
/// header's length); this is checked in debug builds, as [toCsv] always has.
String csvRowLine(List<Object?> cells, {int? columns}) {
  assert(
    columns == null || cells.length == columns,
    'CSV row has ${cells.length} cells, expected $columns to match the '
    'header.',
  );
  return _csvLine(cells);
}

String _csvLine(List<Object?> cells) => '${cells.map(_csvCell).join(',')}\n';

String _csvCell(Object? value) {
  final text = value?.toString() ?? '';
  final needsQuoting =
      text.contains(',') ||
      text.contains('"') ||
      text.contains('\n') ||
      text.contains('\r');
  if (!needsQuoting) return text;
  return '"${text.replaceAll('"', '""')}"';
}
