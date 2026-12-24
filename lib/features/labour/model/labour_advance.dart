import '../../../core/enums/enums.dart';
import 'payroll_parsing.dart';

class LabourAdvance {
  const LabourAdvance({
    required this.id,
    required this.labourId,
    required this.advanceDate,
    required this.amount,
    required this.method,
    this.note = '',
    this.createdAt,
  });

  final String id;
  final String labourId;
  final DateTime advanceDate;
  final double amount;
  final PaymentMethod method;
  final String note;
  final DateTime? createdAt;

  factory LabourAdvance.fromJson(Map<String, dynamic> json) => LabourAdvance(
    id: (json['id'] ?? '').toString(),
    labourId: (json['labourId'] ?? json['labour_id'] ?? '').toString(),
    advanceDate:
        PayrollParsing.date(json['advanceDate'] ?? json['advance_date']) ??
        DateTime.fromMillisecondsSinceEpoch(0),
    amount: PayrollParsing.number(json['amount']),
    method: PaymentMethod.fromName(json['method']?.toString()),
    note: (json['note'] ?? '').toString(),
    createdAt: PayrollParsing.instant(json['createdAt'] ?? json['created_at']),
  );
}
