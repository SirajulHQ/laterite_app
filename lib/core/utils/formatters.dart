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

  /// Spells out "Rs" instead of the "₹" glyph — used only where the text
  /// itself is read aloud/quoted verbatim (the Activity Log's plain-language
  /// sentences), everywhere else uses [money].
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
  static final DateFormat _istDateTime = DateFormat('dd MMM yyyy, hh:mm a');

  /// ₹1,86,800 — whole rupees.
  static String money(num value) => _currency.format(value);

  /// ₹1,86,800.50 — with paise.
  static String moneyPaise(num value) => _currencyPaise.format(value);

  /// ₹1.9L — compact for tight KPI cards.
  static String moneyCompact(num value) => _compact.format(value);

  /// Rs 1,86,800 — whole rupees with Indian digit grouping, spelled "Rs"
  /// instead of the "₹" glyph, for text meant to be read as a sentence (the
  /// Activity Log's "Siraj deleted payment of Rs 5,000").
  static String rupeesPlain(num value) => _rupeesPlain.format(value);

  /// 1,234.5 — quantities without a currency symbol.
  static String qty(num value) => _qty.format(value);

  static String date(DateTime d) => _date.format(d);
  static String dateTime(DateTime d) => _dateTime.format(d);
  static String dayLabel(DateTime d) => _dayLabel.format(d);
  static String shortDay(DateTime d) => _shortDay.format(d);

  /// Formats [instant] as IST wall-clock time, regardless of the device's
  /// own timezone or locale — the Activity Log asks for IST explicitly, not
  /// "whatever this phone happens to be set to". [instant] is first
  /// converted `.toUtc()` (a no-op if it's already UTC, which every
  /// `created_at` timestamptz from Postgrest is) and then shifted by the
  /// fixed +05:30 offset; the result is formatted as plain wall-clock
  /// fields, not re-interpreted as another timezone.
  static String istDateTime(DateTime instant) {
    final ist = instant.toUtc().add(const Duration(hours: 5, minutes: 30));
    return _istDateTime.format(ist);
  }
}
