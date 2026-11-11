import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

// ── Phone input formatter ─────────────────────────────────────────────────────

/// Strips everything that isn't a digit, normalises common Indian-phone
/// prefixes on paste (+91 / 91 / 0), then caps the field at 10 digits.
///
/// This means a paste of "+91 98470 11111" or "098470 11111" is silently
/// reduced to "9847011111" in one step, so pasting works naturally alongside
/// the existing [normalizePhoneDigits] validator (they apply the same rule).
///
/// The formatter does NOT validate starting digit or other business rules —
/// that is left to the form validator so the error message is shown at the
/// right time.
class PhoneInputFormatter extends TextInputFormatter {
  const PhoneInputFormatter();

  static const int _maxDigits = 10;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    // 1. Strip every non-digit character.
    var digits = newValue.text.replaceAll(RegExp(r'\D'), '');

    // 2. Strip leading country-code / trunk prefixes that arrive on paste
    //    (mirror of normalizePhoneDigits in phone_normalizer.dart).
    if (digits.length == 12 && digits.startsWith('91')) {
      digits = digits.substring(2);
    } else if (digits.length == 11 && digits.startsWith('0')) {
      digits = digits.substring(1);
    }

    // 3. Cap at 10 digits.
    if (digits.length > _maxDigits) {
      digits = digits.substring(0, _maxDigits);
    }

    // 4. If nothing changed from what we already have, return oldValue
    //    unchanged to avoid pointless cursor jumps.
    if (digits == oldValue.text) return oldValue;

    return TextEditingValue(
      text: digits,
      // Place cursor at end of the new text — natural for append/paste/delete.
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
