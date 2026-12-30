import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/activity_log/model/audit_log_entry.dart';
import 'package:quarry_manager/features/activity_log/utils/audit_log_sentence.dart';

AuditLogEntry _entry({
  String actorName = 'Siraj',
  AuditAction action = AuditAction.update,
  String tableName = 'loads',
  Map<String, dynamic>? oldData,
  Map<String, dynamic>? newData,
}) {
  return AuditLogEntry(
    id: 1,
    actorId: 'u1',
    actorName: actorName,
    action: action,
    tableName: tableName,
    recordId: 'r1',
    oldData: oldData,
    newData: newData,
    createdAt: DateTime(2026, 1, 1, 10, 30),
  );
}

void main() {
  group('describeAuditLogEntry', () {
    test('insert on loads reads the challan number', () {
      final entry = _entry(
        action: AuditAction.insert,
        tableName: 'loads',
        newData: {'challan_number': 'LQ-2026-0012'},
      );
      expect(describeAuditLogEntry(entry), 'Siraj created load LQ-2026-0012');
    });

    test('restore on customers reads the name', () {
      final entry = _entry(
        action: AuditAction.restore,
        tableName: 'customers',
        newData: {'name': 'Ravi'},
      );
      expect(describeAuditLogEntry(entry), 'Siraj restored customer Ravi');
    });

    test('soft_delete on payments reads the amount as Rs with grouping', () {
      final entry = _entry(
        action: AuditAction.softDelete,
        tableName: 'payments',
        oldData: {'amount': 5000},
      );
      expect(describeAuditLogEntry(entry), 'Siraj deleted payment of Rs 5,000');
    });

    test('update on trucks reads the number', () {
      final entry = _entry(
        action: AuditAction.update,
        tableName: 'trucks',
        newData: {'number': 'KL-01-AB-1234'},
      );
      expect(describeAuditLogEntry(entry), 'Siraj updated truck KL-01-AB-1234');
    });

    test('expense with amount and category combines both', () {
      final entry = _entry(
        action: AuditAction.insert,
        tableName: 'expenses',
        newData: {'amount': 1200, 'category': 'fuel'},
      );
      expect(
        describeAuditLogEntry(entry),
        'Siraj created expense of Rs 1,200 (fuel)',
      );
    });

    test('padhaar expense formats like any other category', () {
      final entry = _entry(
        action: AuditAction.insert,
        tableName: 'expenses',
        newData: {'amount': 2500, 'category': 'padhaar'},
      );
      expect(
        describeAuditLogEntry(entry),
        'Siraj created expense of Rs 2,500 (padhaar)',
      );
    });

    test('salary_payment reads the amount', () {
      final entry = _entry(
        action: AuditAction.restore,
        tableName: 'salary_payments',
        newData: {'amount': 7500},
      );
      expect(
        describeAuditLogEntry(entry),
        'Siraj restored salary payment of Rs 7,500',
      );
    });

    test('product/labour read the name', () {
      final product = _entry(
        tableName: 'products',
        newData: {'name': '1st Quality Stone'},
      );
      expect(
        describeAuditLogEntry(product),
        'Siraj updated product 1st Quality Stone',
      );

      final labour = _entry(tableName: 'labour', newData: {'name': 'Suresh'});
      expect(describeAuditLogEntry(labour), 'Siraj updated labour Suresh');
    });

    test('a blank actor name falls back to "Someone"', () {
      final entry = _entry(
        actorName: '',
        tableName: 'customers',
        newData: {'name': 'Ravi'},
      );
      expect(describeAuditLogEntry(entry), 'Someone updated customer Ravi');
    });

    test('a missing identifying field falls back to a generic sentence', () {
      final entry = _entry(
        tableName: 'customers',
        newData: {'phone': '9000000000'}, // no 'name' key at all
      );
      expect(describeAuditLogEntry(entry), 'Siraj updated a customer record.');
    });

    test('null old_data and new_data falls back to a generic sentence', () {
      final entry = _entry(tableName: 'loads', oldData: null, newData: null);
      expect(describeAuditLogEntry(entry), 'Siraj updated a load record.');
    });

    test('an unknown table still produces a readable sentence', () {
      final entry = _entry(tableName: 'some_new_table', newData: {'x': 1});
      expect(
        describeAuditLogEntry(entry),
        'Siraj updated a some new table record.',
      );
    });

    test('a wrong-typed amount (not a number) does not crash', () {
      final entry = _entry(
        tableName: 'payments',
        newData: {
          'amount': {'nested': 'value'},
        },
      );
      // Falls back to the generic phrasing rather than throwing.
      expect(describeAuditLogEntry(entry), 'Siraj updated a payment record.');
    });

    test('a stringified numeric amount still formats correctly', () {
      final entry = _entry(tableName: 'payments', newData: {'amount': '2500'});
      expect(describeAuditLogEntry(entry), 'Siraj updated payment of Rs 2,500');
    });

    test('a long name is truncated with an ellipsis', () {
      final longName = 'A' * 60;
      final entry = _entry(tableName: 'customers', newData: {'name': longName});
      final sentence = describeAuditLogEntry(entry);
      expect(sentence.contains('…'), isTrue);
      expect(sentence.length, lessThan(60 + 'Siraj updated customer '.length));
    });

    test('never throws, even for a completely empty entry', () {
      final entry = AuditLogEntry(
        id: 0,
        actorId: null,
        actorName: '',
        action: AuditAction.update,
        tableName: '',
        recordId: '',
        oldData: null,
        newData: null,
        createdAt: DateTime(2026, 1, 1),
      );
      expect(() => describeAuditLogEntry(entry), returnsNormally);
    });
  });

  group('AuditAction.fromName', () {
    test('parses every known value', () {
      expect(AuditAction.fromName('insert'), AuditAction.insert);
      expect(AuditAction.fromName('update'), AuditAction.update);
      expect(AuditAction.fromName('soft_delete'), AuditAction.softDelete);
      expect(AuditAction.fromName('restore'), AuditAction.restore);
    });

    test('an unknown or null value falls back to update', () {
      expect(AuditAction.fromName('something_else'), AuditAction.update);
      expect(AuditAction.fromName(null), AuditAction.update);
    });
  });

  group('auditLogChangedFields', () {
    test('only lists fields that actually differ, for an update', () {
      final entry = _entry(
        action: AuditAction.update,
        tableName: 'customers',
        oldData: {'name': 'Ravi', 'phone': '9000000000', 'id': 'r1'},
        newData: {'name': 'Ravi Kumar', 'phone': '9000000000', 'id': 'r1'},
      );
      final changes = auditLogChangedFields(entry);
      expect(changes, hasLength(1));
      expect(changes.single.field, 'name');
      expect(changes.single.oldValue, 'Ravi');
      expect(changes.single.newValue, 'Ravi Kumar');
    });

    test('hides id and quarry_id even when they differ', () {
      final entry = _entry(
        action: AuditAction.update,
        oldData: {'id': 'a', 'quarry_id': 'q1', 'amount': 100},
        newData: {'id': 'a', 'quarry_id': 'q1', 'amount': 200},
      );
      final changes = auditLogChangedFields(entry);
      expect(changes.map((c) => c.field), ['amount']);
    });

    test('never renders a nested map/list as raw JSON', () {
      final entry = _entry(
        action: AuditAction.update,
        oldData: {
          'meta': {'a': 1},
        },
        newData: {
          'meta': {'a': 2},
        },
      );
      final changes = auditLogChangedFields(entry);
      expect(changes.single.oldValue, '(complex value)');
      expect(changes.single.newValue, '(complex value)');
    });

    test('for an insert, lists the fields present rather than diffing', () {
      final entry = _entry(
        action: AuditAction.insert,
        newData: {'name': 'Ravi'},
      );
      final changes = auditLogChangedFields(entry);
      expect(changes.single.field, 'name');
      expect(changes.single.oldValue, isNull);
      expect(changes.single.newValue, 'Ravi');
    });

    test('never throws for a completely empty entry', () {
      final entry = AuditLogEntry(
        id: 0,
        actorId: null,
        actorName: '',
        action: AuditAction.update,
        tableName: '',
        recordId: '',
        oldData: null,
        newData: null,
        createdAt: DateTime(2026, 1, 1),
      );
      expect(() => auditLogChangedFields(entry), returnsNormally);
      expect(auditLogChangedFields(entry), isEmpty);
    });
  });
}
