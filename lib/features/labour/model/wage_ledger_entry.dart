import 'payroll_parsing.dart';

enum WageLedgerEntryType {
  earned,
  overtime,
  advance,
  payment;

  static WageLedgerEntryType fromWire(dynamic value) =>
      WageLedgerEntryType.values.firstWhere(
        (type) => type.name == value?.toString(),
        orElse: () => WageLedgerEntryType.earned,
      );
}

class WageLedgerEntry {
  const WageLedgerEntry({
    required this.type,
    required this.date,
    required this.title,
    required this.subtitle,
    required this.amount,
    required this.sortDate,
    required this.sortAt,
    required this.sortPriority,
    this.id,
  });

  final WageLedgerEntryType type;
  final String? id;
  final DateTime date;
  final String title;
  final String subtitle;
  final double amount;
  final DateTime sortDate;
  final DateTime sortAt;
  final int sortPriority;

  factory WageLedgerEntry.fromJson(Map<String, dynamic> json) {
    final date =
        PayrollParsing.date(json['date'] ?? json['entry_date']) ??
        DateTime.fromMillisecondsSinceEpoch(0);
    return WageLedgerEntry(
      type: WageLedgerEntryType.fromWire(
        json['type'] ?? json['entryType'] ?? json['entry_type'],
      ),
      id: (json['id'] ?? json['entryId'] ?? json['entry_id'])?.toString(),
      date: date,
      title: (json['title'] ?? '').toString(),
      subtitle: (json['subtitle'] ?? '').toString(),
      amount: PayrollParsing.number(json['amount']),
      sortDate:
          PayrollParsing.date(json['sortDate'] ?? json['sort_date']) ?? date,
      sortAt: PayrollParsing.instant(json['sortAt'] ?? json['sort_at']) ?? date,
      sortPriority: PayrollParsing.integer(
        json['sortPriority'] ?? json['sort_priority'],
      ),
    );
  }
}
