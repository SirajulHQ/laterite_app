import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/utils/quarry_time.dart';

void main() {
  group('QuarryTime', () {
    test('IST midnight is the previous UTC day at 18:30', () {
      expect(
        QuarryTime.dayStartUtc(DateTime(2026, 3, 5)),
        DateTime.utc(2026, 3, 4, 18, 30),
      );
      expect(
        QuarryTime.dayEndExclusiveUtc(DateTime(2026, 3, 5)),
        DateTime.utc(2026, 3, 5, 18, 30),
      );
    });

    test('an historical selected date is stored at noon IST', () {
      expect(
        QuarryTime.noonUtc(DateTime(2026, 3, 5)),
        DateTime.utc(2026, 3, 5, 6, 30),
      );
    });

    test('calendar day and grouping use IST, not the device zone', () {
      final beforeMidnight = DateTime.utc(2026, 3, 4, 18, 29, 59);
      final midnight = DateTime.utc(2026, 3, 4, 18, 30);
      final late = DateTime.utc(2026, 3, 5, 18, 29, 59);
      final next = DateTime.utc(2026, 3, 5, 18, 30);

      expect(QuarryTime.dayOfInstant(beforeMidnight), DateTime(2026, 3, 4));
      expect(QuarryTime.dayOfInstant(midnight), DateTime(2026, 3, 5));
      expect(QuarryTime.sameDay(midnight, late), isTrue);
      expect(QuarryTime.sameDay(late, next), isFalse);
    });

    test('today is derived from the IST instant', () {
      // Still 4 March UTC, already 5 March in IST.
      expect(
        QuarryTime.today(DateTime.utc(2026, 3, 4, 20)),
        DateTime(2026, 3, 5),
      );
    });
  });
}
