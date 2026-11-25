import '../../../core/utils/formatters.dart';
import '../model/audit_log_entry.dart';

const int _maxValueLength = 40;

/// Builds a plain-language summary line for [entry] in the Activity Log.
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
      final noun = tableName.isEmpty
          ? 'record'
          : tableName.replaceAll('_', ' ');
      return _RecordDescription(noun, null);
  }
}

String? _text(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  return _truncate(trimmed);
}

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

class AuditFieldChange {
  const AuditFieldChange(this.field, this.oldValue, this.newValue);
  final String field;
  final String? oldValue;
  final String? newValue;
}

const Set<String> _hiddenFields = {'id', 'quarry_id'};

/// Builds the changed-fields list for [entry]'s detail view.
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

bool _rawEquals(Object? a, Object? b) {
  if (a is Map || a is List || b is Map || b is List) {
    return a.toString() == b.toString();
  }
  return a == b;
}

String? _displayValue(Object? value) {
  if (value == null) return null;
  if (value is Map || value is List) return '(complex value)';
  return _truncate(value.toString());
}
