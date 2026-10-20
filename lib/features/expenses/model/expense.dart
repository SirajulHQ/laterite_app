import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';

/// Categories of operating expense a quarry records.
///
/// Two of them — [tipper] and [jcb] — are billed by the hour, so an expense in
/// those categories is captured as `hours × hourlyRate` instead of a single
/// lump amount. The rest are plain amounts.
enum ExpenseCategory {
  fuel('Fuel', false),
  spare('Spare', false),
  food('Food', false),
  tipper('Tipper', true),
  jcb('JCB', true),
  salary('Salary', false),
  others('Others', false);

  const ExpenseCategory(this.label, this.hourlyRated);

  /// Human-readable name shown in the UI.
  final String label;

  /// Whether this category is calculated from an hourly rate (hours × rate).
  final bool hourlyRated;

  static ExpenseCategory fromName(String? name) {
    return ExpenseCategory.values.firstWhere(
      (c) => c.name == name,
      orElse: () => ExpenseCategory.others,
    );
  }
}

/// Presentation helpers for expense categories, kept next to the enum so the
/// list and detail screens stay consistent.
extension ExpenseCategoryUi on ExpenseCategory {
  IconData get icon {
    switch (this) {
      case ExpenseCategory.fuel:
        return Icons.local_gas_station_outlined;
      case ExpenseCategory.spare:
        return Icons.build_outlined;
      case ExpenseCategory.food:
        return Icons.restaurant_outlined;
      case ExpenseCategory.tipper:
        return Icons.local_shipping_outlined;
      case ExpenseCategory.jcb:
        return Icons.agriculture_outlined;
      case ExpenseCategory.salary:
        return Icons.badge_outlined;
      case ExpenseCategory.others:
        return Icons.more_horiz;
    }
  }

  /// Distinct per-category hues so categories stay visually separable in the
  /// list and charts instead of collapsing onto the same brand blue.
  Color get color {
    switch (this) {
      case ExpenseCategory.fuel:
        return AppColors.warning; // amber
      case ExpenseCategory.spare:
        return AppColors.info; // blue
      case ExpenseCategory.food:
        return AppColors.success; // green
      case ExpenseCategory.tipper:
        return const Color(0xFF00897B); // deep teal
      case ExpenseCategory.jcb:
        return AppColors.accent; // light blue
      case ExpenseCategory.salary:
        return const Color(0xFF6A1B9A); // purple
      case ExpenseCategory.others:
        return AppColors.statusDraft; // neutral grey
    }
  }
}

/// A single operating-expense entry.
///
/// For hourly-rated categories (tipper, JCB) the [amount] is derived from
/// [hours] × [hourlyRate]; for all other categories [amount] is entered
/// directly and [hours]/[hourlyRate] stay at 0.
///
/// [billImagePath] optionally points at a photo of the bill — a local file
/// path (camera/gallery) or a remote URL once a backend is wired up.
class Expense {
  final String id;
  final ExpenseCategory category;
  final String title; // short description, e.g. "Diesel - 40L"
  final double amount; // total in INR
  final double hours; // hourly categories only
  final double hourlyRate; // hourly categories only
  final String notes;
  final String billImagePath;
  final DateTime spentAt;
  final DateTime createdAt;

  /// Salary category only: the labour this salary expense was paid to.
  final String labourId;

  /// Salary category only: overtime hours worked, costed at the labour's OT
  /// rate. The resolved [amount] already includes this OT pay.
  final double otHours;

  const Expense({
    required this.id,
    required this.category,
    this.title = '',
    this.amount = 0,
    this.hours = 0,
    this.hourlyRate = 0,
    this.notes = '',
    this.billImagePath = '',
    required this.spentAt,
    required this.createdAt,
    this.labourId = '',
    this.otHours = 0,
  });

  bool get hasBillImage => billImagePath.isNotEmpty;

  bool get isSalary => category == ExpenseCategory.salary;

  /// Computes the amount for hourly categories, otherwise returns [amount].
  static double computeAmount({
    required ExpenseCategory category,
    required double amount,
    required double hours,
    required double hourlyRate,
  }) {
    return category.hourlyRated ? hours * hourlyRate : amount;
  }

  Expense copyWith({
    ExpenseCategory? category,
    String? title,
    double? amount,
    double? hours,
    double? hourlyRate,
    String? notes,
    String? billImagePath,
    DateTime? spentAt,
    String? labourId,
    double? otHours,
  }) {
    return Expense(
      id: id,
      category: category ?? this.category,
      title: title ?? this.title,
      amount: amount ?? this.amount,
      hours: hours ?? this.hours,
      hourlyRate: hourlyRate ?? this.hourlyRate,
      notes: notes ?? this.notes,
      billImagePath: billImagePath ?? this.billImagePath,
      spentAt: spentAt ?? this.spentAt,
      createdAt: createdAt,
      labourId: labourId ?? this.labourId,
      otHours: otHours ?? this.otHours,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'category': category.name,
    'title': title,
    'amount': amount,
    'hours': hours,
    'hourlyRate': hourlyRate,
    'notes': notes,
    'billImagePath': billImagePath,
    'spentAt': spentAt.toIso8601String(),
    'createdAt': createdAt.toIso8601String(),
    'labourId': labourId,
    'otHours': otHours,
  };

  factory Expense.fromJson(Map<String, dynamic> json) => Expense(
    id: json['id'] as String,
    category: ExpenseCategory.fromName(json['category'] as String?),
    title: json['title'] as String? ?? '',
    amount: (json['amount'] as num?)?.toDouble() ?? 0,
    hours: (json['hours'] as num?)?.toDouble() ?? 0,
    hourlyRate: (json['hourlyRate'] as num?)?.toDouble() ?? 0,
    notes: json['notes'] as String? ?? '',
    billImagePath: json['billImagePath'] as String? ?? '',
    spentAt:
        DateTime.tryParse(json['spentAt'] as String? ?? '') ?? DateTime.now(),
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
    labourId: json['labourId'] as String? ?? '',
    otHours: (json['otHours'] as num?)?.toDouble() ?? 0,
  );
}
