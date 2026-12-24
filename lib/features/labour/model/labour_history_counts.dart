import 'payroll_parsing.dart';

class LabourHistoryCounts {
  const LabourHistoryCounts({
    required this.attendance,
    required this.overtime,
    required this.advances,
    required this.salaryPayments,
  });

  final int attendance;
  final int overtime;
  final int advances;
  final int salaryPayments;

  bool get hasHistory =>
      attendance > 0 || overtime > 0 || advances > 0 || salaryPayments > 0;

  int get total => attendance + overtime + advances + salaryPayments;

  factory LabourHistoryCounts.fromJson(Map<String, dynamic> json) =>
      LabourHistoryCounts(
        attendance: PayrollParsing.integer(
          json['attendance'] ??
              json['attendanceCount'] ??
              json['attendance_count'],
        ),
        overtime: PayrollParsing.integer(
          json['overtime'] ?? json['overtimeCount'] ?? json['overtime_count'],
        ),
        advances: PayrollParsing.integer(
          json['advances'] ?? json['advancesCount'] ?? json['advances_count'],
        ),
        salaryPayments: PayrollParsing.integer(
          json['salaryPayments'] ??
              json['salaryPaymentsCount'] ??
              json['salary_payments_count'],
        ),
      );
}
