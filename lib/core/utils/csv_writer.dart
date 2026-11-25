/// Minimal RFC 4180 CSV writer.
String toCsv(List<String> headers, List<List<Object?>> rows) {
  final buffer = StringBuffer();
  buffer.write(csvHeaderLine(headers));
  for (final row in rows) {
    buffer.write(csvRowLine(row, columns: headers.length));
  }
  return buffer.toString();
}

String csvHeaderLine(List<String> headers) => _csvLine(headers);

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
