import '../../../core/utils/list_filter.dart';

abstract final class LabourFormRules {
  static const defaultRole = 'Crusher Operator';
  static const defaultWageRate = '950';
  static const defaultOvertimeRate = '150';

  static const roleOptions = [
    'Crusher Operator',
    'Loader Crew',
    'Weighbridge',
    'Driver',
    'Helper',
    'Other',
  ];

  static List<String> roleOptionsFor(String current) {
    final saved = current.trim();
    if (saved.isEmpty || _canonicalRole(saved) != null) return roleOptions;
    return [saved, ...roleOptions];
  }

  static String selectedRole(String current) {
    final saved = current.trim();
    return _canonicalRole(saved) ?? (saved.isEmpty ? defaultRole : saved);
  }

  static String? _canonicalRole(String value) {
    final lower = value.toLowerCase();
    for (final option in roleOptions) {
      if (option.toLowerCase() == lower) return option;
    }
    return null;
  }

  static String? validateName(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return 'Enter the worker name';
    if (text.length > 120) return 'Use 120 characters or fewer';
    return null;
  }

  static final _mobile = RegExp(r'^[6-9]\d{9}$');

  static String? validatePhone(String? value, {String original = ''}) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return null;
    final digits = normalizeDigits(text);
    if (original.isNotEmpty && normalizeDigits(original) == digits) return null;
    return _mobile.hasMatch(digits) ? null : 'Enter a 10-digit mobile number';
  }

  static String? validateWage(String? value) {
    final amount = double.tryParse((value ?? '').trim());
    if (amount == null || !amount.isFinite || amount <= 0) {
      return 'Enter a wage above zero';
    }
    return null;
  }

  static String? validateOvertime(String? value) {
    final text = (value ?? '').trim();
    final amount = text.isEmpty ? 0 : double.tryParse(text);
    if (amount == null || !amount.isFinite || amount < 0) {
      return 'Enter zero or more';
    }
    return null;
  }

  static String numberText(double value) =>
      value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
}
