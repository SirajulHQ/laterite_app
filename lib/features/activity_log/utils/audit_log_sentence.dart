import '../../../core/utils/formatters.dart';
import '../model/audit_log_entry.dart';

/// Longest a single display value (an identifier, or a changed-field value)
/// is allowed to be before it gets cut with an ellipsis. Free-text fields
/// (notes, titles, addresses) have no length limit in the database, but the
/// log is meant to be scanned at a glance, not read as a document.
const int _maxValueLength = 40;

/// Builds the one-line, plain-language sentence shown in the Activity Log
/// list for [entry] — e.g. "Siraj created load LQ-2026-0012", "Siraj deleted
/// payment of Rs 5,000". Built only from [entry.action]/[entry.tableName]/
/// [entry.actorName]/[entry.oldData]/[entry.newData] — never from a raw JSON
/// dump of either. Defensive by construction: every value extracted from
/// `old_data`/`new_data` is read with a null-safe cast, and the whole thing
/// is wrapped in a `try/catch` so an unexpected shape (a column renamed, a
/// table this function doesn't know about yet) falls back to a generic line
/// instead of crashing the list.
String describeAuditLogEntry(AuditLogEntry entry) {
  try {
    final actor = entry.actorName.trim().isEmpty
        ? 'Someone'
        : entry.actorName.trim();
    final verb = switch (entry.action) {
      AuditAction.insert => 'created',
      AuditAction.update => 'updated',
      AuditAction.softDelete => 'deleted',
      AuditAction.restore => 'restored',
    };

    // Prefer the row's current shape (new_data); for a soft-delete/restore,
    // that is deliberate — a load's challan number doesn't change when it's
    // deleted, so new_data still identifies it just as well as old_data
    // would. Only a hard case (new_data absent, e.g. never populated) falls
    // back to old_data.
    final data = entry.newData ?? entry.oldData;
    final described = _describeRecord(entry.tableName, data);

    if (described.identifier == null) {
      return '$actor $verb a ${described.noun} record.';
    }
    return '$actor $verb ${described.noun} ${described.identifier}';
  } catch (_) {
    return 'An account made a change that could not be described.';
  }
}

class _RecordDescription {
  const _RecordDescription(this.noun, this.identifier);
  final String noun;
  final String? identifier;
}

/// Per-table identifying text. [data] is whichever of `old_data`/`new_data`
/// the caller chose; may be null or missing the expected keys entirely (an
/// unexpected shape), in which case [identifier] comes back null and the
/// caller falls back to a generic "a `<noun>` record" phrasing.
_RecordDescription _describeRecord(String tableName, Map<String, dynamic>? d) {
  final row = d ?? const <String, dynamic>{};
  switch (tableName) {
    case 'products':
      return _RecordDescription('product', _text(row['name']));
    case 'customers':
      return _RecordDescription('customer', _text(row['name']));
    case 'trucks':
      return _RecordDescription('truck', _text(row['number']));
    case 'labour':
      return _RecordDescription('labour', _text(row['name']));
    case 'loads':
      return _RecordDescription('load', _text(row['challan_number']));
    case 'payments':
      return _RecordDescription('payment', _amountPhrase(row['amount']));
    case 'expenses':
      final amount = _amountPhrase(row['amount']);
      final category = _text(row['category']);
      if (amount != null && category != null) {
        return _RecordDescription('expense', '$amount ($category)');
      }
      return _RecordDescription('expense', amount ?? category);
    case 'salary_payments':
      return _RecordDescription('salary payment', _amountPhrase(row['amount']));
    default:
      // Unknown/future table: still produce a readable noun (singularised,
      // underscores to spaces) rather than refuse to describe the row.
      final noun = tableName.isEmpty
          ? 'record'
          : tableName.replaceAll('_', ' ');
      return _RecordDescription(noun, null);
  }
}

/// A non-empty, truncated string, or null if [value] isn't one (missing,
/// wrong type, or blank) — the three ways "this row's shape wasn't what we
/// expected" shows up from a jsonb column.
String? _text(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  return _truncate(trimmed);
}

/// "of Rs 5,000" — or null if [value] isn't a usable number. Amounts in
/// `old_data`/`new_data` come back as a `num` from jsonb in the normal case,
/// but defends against a stringified number too.
String? _amountPhrase(Object? value) {
  final num? amount = switch (value) {
    num n => n,
    String s => num.tryParse(s),
    _ => null,
  };
  if (amount == null) return null;
  return 'of ${Fmt.rupeesPlain(amount)}';
}

String _truncate(String text) => text.length <= _maxValueLength
    ? text
    : '${text.substring(0, _maxValueLength)}…';

/// One field that differs between `old_data` and `new_data` (for an update),
/// or one field present on the row (for an insert/delete/restore) — backing
/// the Activity Log's "view changes" detail, which deliberately shows only
/// this, never the full before/after row.
class AuditFieldChange {
  const AuditFieldChange(this.field, this.oldValue, this.newValue);
  final String field;
  final String? oldValue;
  final String? newValue;
}

/// Bookkeeping columns never worth showing as a "change" — not because
/// they're sensitive (nothing in this log is; there are no passwords or
/// auth fields in any of these tables), but because they're noise: `id`
/// repeats what the row-level title already shows, and `quarry_id` is the
/// same for every row in this log by definition (RLS already scopes the
/// query to one quarry).
const Set<String> _hiddenFields = {'id', 'quarry_id'};

/// Builds the changed-fields list for [entry]'s detail view. Never renders a
/// raw nested value — a jsonb column holding a map/list (there are none in
/// this schema today, but a future one would) becomes the placeholder
/// `(complex value)` rather than a dumped JSON blob. Wrapped in `try/catch`
/// like [describeAuditLogEntry]; an unexpected shape yields an empty list
/// rather than crashing the detail sheet.
List<AuditFieldChange> auditLogChangedFields(AuditLogEntry entry) {
  try {
    final oldRow = entry.oldData ?? const <String, dynamic>{};
    final newRow = entry.newData ?? const <String, dynamic>{};
    final keys = <String>{...oldRow.keys, ...newRow.keys}
      ..removeAll(_hiddenFields);

    final changes = <AuditFieldChange>[];
    for (final key in keys) {
      final oldRaw = oldRow[key];
      final newRaw = newRow[key];
      // Compared on the raw value, not on the display string — two
      // different nested maps/lists would otherwise both show as the same
      // "(complex value)" placeholder and look falsely unchanged.
      if (entry.action == AuditAction.update && _rawEquals(oldRaw, newRaw)) {
        continue;
      }
      changes.add(
        AuditFieldChange(key, _displayValue(oldRaw), _displayValue(newRaw)),
      );
    }
    changes.sort((a, b) => a.field.compareTo(b.field));
    return changes;
  } catch (_) {
    return const [];
  }
}

/// Equality for deciding "did this field change", not for display — `Map`
/// and `List` don't override `==` in Dart, so two different jsonb objects
/// are compared by their string form instead of always comparing unequal
/// (or, with the display-string shortcut this replaces, always looking
/// equal once both become the same "(complex value)" placeholder).
bool _rawEquals(Object? a, Object? b) {
  if (a is Map || a is List || b is Map || b is List) {
    return a.toString() == b.toString();
  }
  return a == b;
}

/// A safe, truncated display string for one jsonb field value. A nested
/// map/list never reaches the screen as raw JSON.
String? _displayValue(Object? value) {
  if (value == null) return null;
  if (value is Map || value is List) return '(complex value)';
  return _truncate(value.toString());
}
