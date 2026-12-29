import '../../../core/utils/formatters.dart';
import '../../../core/utils/quarry_time.dart';
import 'audit_log_entry.dart';

/// Entity Type choices in the Activity Log filter. Each maps to the audited
/// tables it covers; `null` tables means every table.
enum ActivityEntity {
  all('All', null),
  loads('Loads', ['loads']),
  payments('Payments', ['payments']),
  expenses('Expenses', ['expenses']),
  rates('Rates', ['products']),
  customers('Customers', ['customers']),
  trucks('Trucks', ['trucks']),
  labour('Labour', [
    'labour',
    'labour_attendance',
    'labour_overtime_entries',
    'labour_advances',
    'salary_payments',
  ]);

  const ActivityEntity(this.label, this.tables);

  final String label;
  final List<String>? tables;
}

/// Action choices in the Activity Log filter, mapped to `audit_action`.
enum ActivityActionFilter {
  all('All', null),
  created('Created', 'insert'),
  updated('Updated', 'update'),
  deleted('Deleted', 'soft_delete');

  const ActivityActionFilter(this.label, this.serverValue);

  final String label;
  final String? serverValue;
}

/// The day range shown by the Activity Log, as IST calendar dates
/// (inclusive). Null on [ActivityLogFilters.dates] means all dates.
class ActivityDateRange {
  const ActivityDateRange(this.from, this.to);

  ActivityDateRange.day(DateTime day)
    : from = QuarryTime.dateOnly(day),
      to = QuarryTime.dateOnly(day);

  final DateTime from;
  final DateTime to;

  bool get isSingleDay => from == to;

  /// UTC instant at the start of [from] in IST.
  DateTime get startUtc => QuarryTime.dayStartUtc(from);

  /// UTC instant just after [to] ends in IST.
  DateTime get endUtcExclusive => QuarryTime.dayEndExclusiveUtc(to);

  /// "16 Dec 2026" for one day, "10 Dec – 16 Dec 2026" for a range.
  String get label => isSingleDay
      ? Fmt.date(from)
      : from.year == to.year
      ? '${Fmt.dayMonth(from)} – ${Fmt.date(to)}'
      : '${Fmt.date(from)} – ${Fmt.date(to)}';

  @override
  bool operator ==(Object other) =>
      other is ActivityDateRange && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

/// Every filter the Activity Log applies, sent to the server on each page.
class ActivityLogFilters {
  const ActivityLogFilters({
    this.actorId,
    this.entity = ActivityEntity.all,
    this.action = ActivityActionFilter.all,
    this.dates,
  });

  final String? actorId;
  final ActivityEntity entity;
  final ActivityActionFilter action;
  final ActivityDateRange? dates;

  static const none = ActivityLogFilters();

  ActivityLogFilters copyWith({
    String? Function()? actorId,
    ActivityEntity? entity,
    ActivityActionFilter? action,
    ActivityDateRange? Function()? dates,
  }) => ActivityLogFilters(
    actorId: actorId == null ? this.actorId : actorId(),
    entity: entity ?? this.entity,
    action: action ?? this.action,
    dates: dates == null ? this.dates : dates(),
  );

  @override
  bool operator ==(Object other) =>
      other is ActivityLogFilters &&
      other.actorId == actorId &&
      other.entity == entity &&
      other.action == action &&
      other.dates == dates;

  @override
  int get hashCode => Object.hash(actorId, entity, action, dates);
}

/// Pure helpers for the Activity Log list and detail screens.
abstract final class ActivityLogText {
  /// Short reference for an entry, as shown in the detail app bar.
  static String logId(AuditLogEntry entry) => '#LOG-${entry.id}';

  /// The pill label for an action: Created / Updated / Deleted / Restored.
  static String actionLabel(AuditAction action) => switch (action) {
    AuditAction.insert => 'Created',
    AuditAction.update => 'Updated',
    AuditAction.softDelete => 'Deleted',
    AuditAction.restore => 'Restored',
  };

  /// Singular entity name for a table: Load, Payment, Rate, Worker...
  static String entityLabel(String table) => switch (table) {
    'loads' => 'Load',
    'payments' => 'Payment',
    'expenses' => 'Expense',
    'products' => 'Product',
    'customers' => 'Customer',
    'trucks' => 'Truck',
    'labour' => 'Worker',
    'labour_attendance' => 'Attendance',
    'labour_overtime_entries' => 'Overtime',
    'labour_advances' => 'Advance',
    'salary_payments' => 'Salary payment',
    _ => table.replaceAll('_', ' '),
  };

  /// Machine-style event name, e.g. LOAD_CREATED or PAYMENT_DELETED.
  static String eventType(AuditLogEntry entry) {
    final entity = switch (entry.tableName) {
      'labour' => 'WORKER',
      'products' => 'PRODUCT',
      _ => entityLabel(entry.tableName).toUpperCase().replaceAll(' ', '_'),
    };
    return '${entity}_${actionLabel(entry.action).toUpperCase()}';
  }
}
