import 'package:intl/intl.dart';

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

  static final NumberFormat _qty = NumberFormat('#,##0.##', 'en_IN');

  static final DateFormat _date = DateFormat('dd MMM yyyy');
  static final DateFormat _dateTime = DateFormat('dd MMM yyyy, hh:mm a');
  static final DateFormat _dayLabel = DateFormat('EEE, dd MMM');
  static final DateFormat _shortDay = DateFormat('dd/MM');

  /// ₹1,86,800 — whole rupees.
  static String money(num value) => _currency.format(value);

  /// ₹1,86,800.50 — with paise.
  static String moneyPaise(num value) => _currencyPaise.format(value);

  /// ₹1.9L — compact for tight KPI cards.
  static String moneyCompact(num value) => _compact.format(value);

  /// 1,234.5 — quantities without a currency symbol.
  static String qty(num value) => _qty.format(value);

  static String date(DateTime d) => _date.format(d);
  static String dateTime(DateTime d) => _dateTime.format(d);
  static String dayLabel(DateTime d) => _dayLabel.format(d);
  static String shortDay(DateTime d) => _shortDay.format(d);
}
