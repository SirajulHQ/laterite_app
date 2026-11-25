enum AuditAction {
  insert,
  update,
  softDelete,
  restore;

  static AuditAction fromName(String? name) {
    return switch (name) {
      'insert' => AuditAction.insert,
      'update' => AuditAction.update,
      'soft_delete' => AuditAction.softDelete,
      'restore' => AuditAction.restore,
      _ => AuditAction.update,
    };
  }
}

/// One row of `public.audit_log`.
class AuditLogEntry {
  const AuditLogEntry({
    required this.id,
    required this.actorId,
    required this.actorName,
    required this.action,
    required this.tableName,
    required this.recordId,
    required this.oldData,
    required this.newData,
    required this.createdAt,
  });

  final int id;
  final String? actorId;
  final String actorName;
  final AuditAction action;
  final String tableName;
  final String recordId;
  final Map<String, dynamic>? oldData;
  final Map<String, dynamic>? newData;
  final DateTime createdAt;

  factory AuditLogEntry.fromRow(Map<String, dynamic> row) {
    Map<String, dynamic>? asMap(Object? value) =>
        value is Map ? Map<String, dynamic>.from(value) : null;

    return AuditLogEntry(
      id: (row['id'] as num?)?.toInt() ?? 0,
      actorId: row['actor_id'] as String?,
      actorName: row['actor_name'] as String? ?? '',
      action: AuditAction.fromName(row['action'] as String?),
      tableName: row['table_name'] as String? ?? '',
      recordId: row['record_id'] as String? ?? '',
      oldData: asMap(row['old_data']),
      newData: asMap(row['new_data']),
      createdAt:
          DateTime.tryParse(row['created_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}
