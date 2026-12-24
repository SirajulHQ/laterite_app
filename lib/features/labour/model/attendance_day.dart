import 'attendance_status.dart';
import 'payroll_parsing.dart';

class AttendanceDay {
  const AttendanceDay({
    required this.date,
    this.attendanceId,
    this.status,
    this.overtimeId,
    this.overtimeHours = 0,
    this.overtimeRate = 0,
    this.overtimeNote = '',
  });

  final DateTime date;
  final String? attendanceId;
  final AttendanceStatus? status;
  final String? overtimeId;
  final double overtimeHours;
  final double overtimeRate;
  final String overtimeNote;

  double get overtimePay => overtimeHours * overtimeRate;

  factory AttendanceDay.fromJson(Map<String, dynamic> json) => AttendanceDay(
    date:
        PayrollParsing.date(json['date'] ?? json['attendance_date']) ??
        DateTime.fromMillisecondsSinceEpoch(0),
    attendanceId: (json['attendanceId'] ?? json['attendance_id'])?.toString(),
    status: AttendanceStatus.fromWire(json['status']),
    overtimeId: (json['overtimeId'] ?? json['overtime_id'])?.toString(),
    overtimeHours: PayrollParsing.number(
      json['overtimeHours'] ?? json['overtime_hours'],
    ),
    overtimeRate: PayrollParsing.number(
      json['overtimeRate'] ?? json['overtime_rate'],
    ),
    overtimeNote: (json['overtimeNote'] ?? json['overtime_note'] ?? '')
        .toString(),
  );
}
