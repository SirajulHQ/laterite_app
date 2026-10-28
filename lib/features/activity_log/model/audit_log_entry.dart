/// Matches `public.audit_action` exactly (docs/backend.md §6): what kind of
/// row change a trigger recorded. Derived server-side from the `deleted_at`
/// transition — `null -> not null` is [softDelete], `not null -> null` is
/// [restore], anything else is [update]. A brand-new row is [insert].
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

/// One row of `public.audit_log` (docs/backend.md §6), read newest-first for
/// the Activity Log screen. Written only by the `private.audit_row_change()`
/// trigger — never by the client — so every field here is exactly what the
/// server recorded, not something the app computed.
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

  /// Null only for a service-role/Edge Function write (docs/backend.md §6) —
  /// there is no row in `profiles` to resolve a name from, so [actorName]
  /// carries whatever the trigger denormalised at write time, which may
  /// itself be empty in that case.
  final String? actorId;
  final String actorName;
  final AuditAction action;

  /// The real, plural table name (`loads`, `salary_payments`, ...) — this is
  /// `tg_table_name`, not the `recently_deleted()` RPC's singular `entity`.
  final String tableName;
  final String recordId;

  /// Null for an [AuditAction.insert]. A `jsonb` column, so this is already
  /// a decoded `Map<String, dynamic>` (or `List`, in principle) by the time
  /// Postgrest hands it back — never a raw JSON string to parse again.
  final Map<String, dynamic>? oldData;

  /// Null for a [AuditAction.softDelete]/[AuditAction.restore] in practice
  /// (both only ever touch `deleted_at`/`deleted_by`, but the trigger still
  /// captures whatever NEW looked like) — present for [AuditAction.insert]
  /// and [AuditAction.update].
  final Map<String, dynamic>? newData;

  final DateTime createdAt;

  /// Parses one row as Postgrest returns it from a plain table read — raw
  /// Postgres column names, `jsonb` columns already decoded. Never crashes on
  /// a missing/wrong-shaped field; callers (see `audit_log_sentence.dart`)
  /// are expected to be equally defensive about the *contents* of
  /// [oldData]/[newData], which this cannot validate.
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
