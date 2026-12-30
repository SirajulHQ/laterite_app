import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/utils/formatters.dart';

void main() {
  group('Fmt.moneyExact', () {
    test('keeps whole rupees compact', () {
      expect(Fmt.moneyExact(100), Fmt.money(100));
      expect(Fmt.moneyExact(100.0), '₹100');
    });

    test('shows paise instead of rounding real money away', () {
      expect(Fmt.moneyExact(100.5), '₹100.50');
      expect(Fmt.moneyExact(100.05), '₹100.05');
      expect(Fmt.moneyExact(-0.5), '-₹0.50');
    });
  });
}
