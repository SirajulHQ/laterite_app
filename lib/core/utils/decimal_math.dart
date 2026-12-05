/// Decimal-safe rounding and multiplication for money.
///
/// A raw `double` product is not good enough for amounts the database checks
/// to the paisa: 0.009 × 15 is 0.13499999999999998 in double arithmetic, so a
/// naive round gives 0.13 where the exact decimal answer, 0.135, rounds half
/// up to 0.14. Everything here works on the shortest decimal representation of
/// each double (the digits the user typed) held in a [BigInt], so no binary
/// error enters the result.
///
/// Rounding is half-up (half away from zero for negatives), which is what
/// Postgres `round(numeric, n)` and the cast to `numeric(p, s)` do.
class DecimalMath {
  const DecimalMath._();

  /// [value] rounded half-up to [places] decimal places.
  ///
  /// Non-finite values are returned unchanged.
  static double roundHalfUp(double value, int places) {
    if (!value.isFinite) return value;
    final negative = value < 0;
    final scaled = _scaledHalfUp(_Decimal.of(value.abs()), places);
    final result = scaled.toDouble() / _pow10(places).toDouble();
    return negative ? -result : result;
  }

  /// [quantity] × [rate] with the quantity rounded half-up to [quantityPlaces]
  /// and the rate to [ratePlaces] first (the precision the columns store),
  /// then the product rounded half-up to [resultPlaces].
  ///
  /// A null or non-finite factor gives 0.
  static double multiplyRounded(
    double? quantity,
    double? rate, {
    int quantityPlaces = 4,
    int ratePlaces = 2,
    int resultPlaces = 2,
  }) {
    if (quantity == null || rate == null) return 0;
    if (!quantity.isFinite || !rate.isFinite) return 0;
    final negative = (quantity < 0) != (rate < 0);
    final q = _scaledHalfUp(_Decimal.of(quantity.abs()), quantityPlaces);
    final r = _scaledHalfUp(_Decimal.of(rate.abs()), ratePlaces);
    // q is at scale quantityPlaces, r at ratePlaces: the product is at the sum.
    final product = _Decimal(q * r, quantityPlaces + ratePlaces);
    final scaled = _scaledHalfUp(product, resultPlaces);
    final result = scaled.toDouble() / _pow10(resultPlaces).toDouble();
    return negative ? -result : result;
  }

  /// [value] as plain text with at most [maxPlaces] decimals: no grouping and
  /// no trailing zeros (5, 2.5, 1234.5678). Safe to put in a text field and
  /// parse back unchanged.
  static String toPlainString(double value, {required int maxPlaces}) {
    if (!value.isFinite) return value.toString();
    final negative = value < 0;
    final scaled = _scaledHalfUp(_Decimal.of(value.abs()), maxPlaces);
    var digits = scaled.toString();
    if (maxPlaces > 0) {
      digits = digits.padLeft(maxPlaces + 1, '0');
      final whole = digits.substring(0, digits.length - maxPlaces);
      var fraction = digits.substring(digits.length - maxPlaces);
      fraction = fraction.replaceFirst(RegExp(r'0+$'), '');
      digits = fraction.isEmpty ? whole : '$whole.$fraction';
    }
    return negative && digits != '0' ? '-$digits' : digits;
  }

  static BigInt _pow10(int n) => BigInt.from(10).pow(n);

  /// [d] as an integer count of 10^-[places] units, rounded half-up.
  static BigInt _scaledHalfUp(_Decimal d, int places) {
    if (d.scale <= places) return d.unscaled * _pow10(places - d.scale);
    final divisor = _pow10(d.scale - places);
    return (d.unscaled + divisor ~/ BigInt.two) ~/ divisor;
  }
}

/// A non-negative decimal: [unscaled] × 10^-[scale].
class _Decimal {
  const _Decimal(this.unscaled, this.scale);

  final BigInt unscaled;
  final int scale;

  /// The shortest decimal that round-trips to [v] (what `toString` prints),
  /// including the exponent form Dart uses for very large and small numbers.
  factory _Decimal.of(double v) {
    var text = v.toString();
    var exponent = 0;
    final e = text.toLowerCase().indexOf('e');
    if (e >= 0) {
      exponent = int.parse(text.substring(e + 1));
      text = text.substring(0, e);
    }
    var scale = 0;
    final dot = text.indexOf('.');
    if (dot >= 0) {
      scale = text.length - dot - 1;
      text = text.substring(0, dot) + text.substring(dot + 1);
    }
    scale -= exponent;
    var unscaled = BigInt.parse(text);
    if (scale < 0) {
      unscaled *= BigInt.from(10).pow(-scale);
      scale = 0;
    }
    return _Decimal(unscaled, scale);
  }
}
