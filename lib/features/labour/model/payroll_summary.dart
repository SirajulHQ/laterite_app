import 'payroll_parsing.dart';
import 'wage_type.dart';

class PayrollSummary {
  const PayrollSummary({
    required this.labourId,
    required this.labourName,
    required this.labourRole,
    required this.wageType,
    required this.wageRate,
    required this.periodStart,
    required this.periodEnd,
    required this.needsWageReview,
    required this.earnedUnits,
    required this.baseEarned,
    required this.overtimeHours,
    required this.overtimePay,
    required this.advancesTotal,
    required this.partialPaymentsTotal,
    required this.pending,
  });

  final String labourId;
  final String labourName;
  final String labourRole;
  final WageType wageType;
  final double wageRate;
  final DateTime? periodStart;
  final DateTime periodEnd;
  final bool needsWageReview;
  final double earnedUnits;
  final double baseEarned;
  final double overtimeHours;
  final double overtimePay;
  final double advancesTotal;
  final double partialPaymentsTotal;
  final double pending;

  double get grossEarned => baseEarned + overtimePay;

  static double sumPending(Iterable<PayrollSummary> summaries) =>
      summaries.fold(0, (total, summary) => total + summary.pending);

  factory PayrollSummary.fromJson(Map<String, dynamic> json) => PayrollSummary(
    labourId: (json['labourId'] ?? json['labour_id'] ?? '').toString(),
    labourName: (json['labourName'] ?? json['labour_name'] ?? '').toString(),
    labourRole: (json['labourRole'] ?? json['labour_role'] ?? 'Other')
        .toString(),
    wageType: WageType.fromWire(json['wageType'] ?? json['wage_type']),
    wageRate: PayrollParsing.number(json['wageRate'] ?? json['wage_rate']),
    periodStart: PayrollParsing.date(
      json['periodStart'] ?? json['period_start'],
    ),
    periodEnd:
        PayrollParsing.date(json['periodEnd'] ?? json['period_end']) ??
        DateTime.fromMillisecondsSinceEpoch(0),
    needsWageReview:
        json['needsWageReview'] == true || json['needs_wage_review'] == true,
    earnedUnits: PayrollParsing.number(
      json['earnedUnits'] ?? json['earned_units'],
    ),
    baseEarned: PayrollParsing.number(
      json['baseEarned'] ?? json['base_earned'],
    ),
    overtimeHours: PayrollParsing.number(
      json['overtimeHours'] ?? json['overtime_hours'],
    ),
    overtimePay: PayrollParsing.number(
      json['overtimePay'] ?? json['overtime_pay'],
    ),
    advancesTotal: PayrollParsing.number(
      json['advancesTotal'] ?? json['advances_total'],
    ),
    partialPaymentsTotal: PayrollParsing.number(
      json['partialPaymentsTotal'] ?? json['partial_payments_total'],
    ),
    pending: PayrollParsing.number(json['pending']),
  );
}
