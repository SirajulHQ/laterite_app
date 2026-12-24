import 'attendance_status.dart';
import 'payroll_parsing.dart';

class AttendanceEntry {
  const AttendanceEntry({
    required this.id,
    required this.labourId,
    required this.date,
    required this.status,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String labourId;
  final DateTime date;
  final AttendanceStatus status;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory AttendanceEntry.fromJson(
    Map<String, dynamic> json,
  ) => AttendanceEntry(
    id: (json['id'] ?? '').toString(),
    labourId: (json['labourId'] ?? json['labour_id'] ?? '').toString(),
    date:
        PayrollParsing.date(json['date'] ?? json['attendance_date']) ??
        DateTime.fromMillisecondsSinceEpoch(0),
    status:
        AttendanceStatus.fromWire(json['status']) ?? AttendanceStatus.absent,
    createdAt: PayrollParsing.instant(json['createdAt'] ?? json['created_at']),
    updatedAt: PayrollParsing.instant(json['updatedAt'] ?? json['updated_at']),
  );
}
