import 'payroll_parsing.dart';

class OvertimeEntry {
  const OvertimeEntry({
    required this.id,
    required this.labourId,
    required this.workDate,
    required this.hours,
    required this.rate,
    this.note = '',
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String labourId;
  final DateTime workDate;
  final double hours;
  final double rate;
  final String note;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  double get pay => hours * rate;

  factory OvertimeEntry.fromJson(Map<String, dynamic> json) => OvertimeEntry(
    id: (json['id'] ?? '').toString(),
    labourId: (json['labourId'] ?? json['labour_id'] ?? '').toString(),
    workDate:
        PayrollParsing.date(json['workDate'] ?? json['work_date']) ??
        DateTime.fromMillisecondsSinceEpoch(0),
    hours: PayrollParsing.number(json['hours']),
    rate: PayrollParsing.number(json['rate']),
    note: (json['note'] ?? '').toString(),
    createdAt: PayrollParsing.instant(json['createdAt'] ?? json['created_at']),
    updatedAt: PayrollParsing.instant(json['updatedAt'] ?? json['updated_at']),
  );
}
