import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'quarry_time.dart';

// ── Phone input formatter ─────────────────────────────────────────────────────

/// Normalises pasted Indian phone prefixes (+91 / 91 / 0) and caps at 10 digits.
class PhoneInputFormatter extends TextInputFormatter {
  const PhoneInputFormatter();

  static const int _maxDigits = 10;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var digits = newValue.text.replaceAll(RegExp(r'\D'), '');

    if (digits.length == 12 && digits.startsWith('91')) {
      digits = digits.substring(2);
    } else if (digits.length == 11 && digits.startsWith('0')) {
      digits = digits.substring(1);
    }

    if (digits.length > _maxDigits) {
      digits = digits.substring(0, _maxDigits);
    }

    if (digits == oldValue.text) return oldValue;

    return TextEditingValue(
      text: digits,
      selection: TextSelection.collapsed(offset: digits.length),
    );
  }
}

/// Singleton instance ready to drop into any `inputFormatters` list.
const phoneInputFormatter = PhoneInputFormatter();

// ── Currency / date helpers ───────────────────────────────────────────────────

/// Centralized formatting helpers (INR currency, dates, quantities).
class Fmt {
  const Fmt._();

  static final NumberFormat _currency = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 0,
  );

  static final NumberFormat _currencyPaise = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 2,
  );

  static final NumberFormat _compact = NumberFormat.compactCurrency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 1,
  );

  /// Spells out "Rs" instead of "₹" for plain-text Activity Log sentences.
  static final NumberFormat _rupeesPlain = NumberFormat.currency(
    locale: 'en_IN',
    symbol: 'Rs ',
    decimalDigits: 0,
  );

  static final NumberFormat _qty = NumberFormat('#,##0.##', 'en_IN');

  static final DateFormat _date = DateFormat('dd MMM yyyy');
  static final DateFormat _dateTime = DateFormat('dd MMM yyyy, hh:mm a');
  static final DateFormat _dayLabel = DateFormat('EEE, dd MMM');
  static final DateFormat _shortDay = DateFormat('dd/MM');
  static final DateFormat _dayMonth = DateFormat('dd MMM');
  static final DateFormat _monthYear = DateFormat('MMMM yyyy');
  static final DateFormat _istDateTime = DateFormat('dd MMM yyyy, hh:mm a');

  /// ₹1,86,800 — whole rupees.
  static String money(num value) => _currency.format(value);

  /// ₹1,86,800.50 — with paise.
  static String moneyPaise(num value) => _currencyPaise.format(value);

  /// Whole rupees when exact, otherwise paise. Keeps common payment amounts
  /// compact without rounding away real money.
  static String moneyExact(num value) {
    final paise = (value * 100).round().abs() % 100;
    return paise == 0 ? money(value) : moneyPaise(value);
  }

  static final NumberFormat _groupedWhole = NumberFormat('#,##,##0', 'en_IN');
  static final NumberFormat _groupedPaise = NumberFormat(
    '#,##,##0.00',
    'en_IN',
  );

  /// ₹ 2,14,500 — Indian grouping with a space after the symbol, paise only
  /// when present (₹ 912.50). A negative value reads "-₹ 3,200".
  static String rupees(num value) {
    final magnitude = value.abs();
    final paise = (magnitude * 100).round() % 100;
    final digits = paise == 0
        ? _groupedWhole.format(magnitude.round())
        : _groupedPaise.format(magnitude);
    return '${value < 0 ? '-' : ''}₹ $digits';
  }

  /// ₹1.9L — compact for tight KPI cards.
  static String moneyCompact(num value) => _compact.format(value);

  /// Rs 1,86,800 — whole rupees spelled "Rs" for plain-text sentences.
  static String rupeesPlain(num value) => _rupeesPlain.format(value);

  /// 1,234.5 — quantities without a currency symbol.
  static String qty(num value) => _qty.format(value);

  static String date(DateTime d) => _date.format(d);

  /// Calendar date in the quarry timezone (IST), independent of device zone.
  static String quarryDate(DateTime instant) =>
      _date.format(QuarryTime.calendar(instant));

  static String dateTime(DateTime d) => _dateTime.format(d);
  static String dayLabel(DateTime d) => _dayLabel.format(d);
  static String shortDay(DateTime d) => _shortDay.format(d);

  /// 16 Dec — compact day + month, for dense tables like the customer ledger.
  static String dayMonth(DateTime d) => _dayMonth.format(d);

  /// December 2026 — a calendar's month heading.
  static String monthYear(DateTime d) => _monthYear.format(d);

  /// "16 Dec" for an [instant], on the quarry (IST) calendar.
  static String quarryDayMonth(DateTime instant) =>
      _dayMonth.format(QuarryTime.calendar(instant));

  /// Formats [instant] in IST (+05:30) regardless of device timezone.
  static String istDateTime(DateTime instant) {
    final ist = instant.toUtc().add(const Duration(hours: 5, minutes: 30));
    return _istDateTime.format(ist);
  }
}
