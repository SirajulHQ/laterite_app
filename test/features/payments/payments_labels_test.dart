import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/payments/model/payments_filters.dart';

void main() {
  final now = DateTime(2026, 12, 16, 15);
  DateTimeRange range(DateTime a, DateTime b) =>
      DateTimeRange(start: a, end: b);

  group('PaymentsLabels.period', () {
    test('no range is all time', () {
      expect(PaymentsLabels.period(null, now), 'All time');
    });

    test('a whole month, or this month so far, is the month', () {
      expect(
        PaymentsLabels.period(
          range(DateTime(2026, 11, 1), DateTime(2026, 11, 30)),
          now,
        ),
        'Nov 2026',
      );
      expect(
        PaymentsLabels.period(
          range(DateTime(2026, 12, 1), DateTime(2026, 12, 16)),
          now,
        ),
        'Dec 2026',
      );
    });

    test('part of a past month is a range, not the month', () {
      expect(
        PaymentsLabels.period(
          range(DateTime(2026, 11, 1), DateTime(2026, 11, 16)),
          now,
        ),
        '01–16 Nov 2026',
      );
    });

    test('one day, and a range across months and years', () {
      expect(
        PaymentsLabels.period(
          range(DateTime(2026, 12, 16), DateTime(2026, 12, 16)),
          now,
        ),
        '16 Dec 2026',
      );
      expect(
        PaymentsLabels.period(
          range(DateTime(2026, 11, 28), DateTime(2026, 12, 2)),
          now,
        ),
        '28 Nov – 02 Dec 2026',
      );
      expect(
        PaymentsLabels.period(
          range(DateTime(2025, 12, 28), DateTime(2026, 1, 2)),
          now,
        ),
        '28 Dec 2025 – 02 Jan 2026',
      );
    });
  });

  test('entries is singular for one', () {
    expect(PaymentsLabels.entries(0), '0 entries');
    expect(PaymentsLabels.entries(1), '1 entry');
    expect(PaymentsLabels.entries(28), '28 entries');
  });
}
