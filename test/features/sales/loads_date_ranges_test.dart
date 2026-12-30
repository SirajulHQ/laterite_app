import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/sales/model/loads_filters.dart';

/// Pure date logic behind the Sales History filter sheet.
void main() {
  // Wednesday 16 December 2026, mid-afternoon.
  final now = DateTime(2026, 12, 16, 15, 30);

  DateTimeRange range(DateTime start, DateTime end) =>
      DateTimeRange(start: start, end: end);

  group('rangeFor', () {
    test('Today is today only', () {
      expect(
        LoadsDateRanges.rangeFor(LoadsDatePreset.today, now),
        range(DateTime(2026, 12, 16), DateTime(2026, 12, 16)),
      );
    });

    test('This Week is the last seven days, ending today', () {
      expect(
        LoadsDateRanges.rangeFor(LoadsDatePreset.thisWeek, now),
        range(DateTime(2026, 12, 10), DateTime(2026, 12, 16)),
      );
    });

    test('This Week stays seven days on a Sunday', () {
      final sunday = DateTime(2026, 12, 13, 8);
      expect(
        LoadsDateRanges.rangeFor(LoadsDatePreset.thisWeek, sunday),
        range(DateTime(2026, 12, 7), DateTime(2026, 12, 13)),
      );
    });

    test('This Week can reach into the previous month', () {
      final friday = DateTime(2027, 1, 1, 8);
      expect(
        LoadsDateRanges.rangeFor(LoadsDatePreset.thisWeek, friday),
        range(DateTime(2026, 12, 26), DateTime(2027, 1, 1)),
      );
    });

    test('This Month starts on the 1st and ends today', () {
      expect(
        LoadsDateRanges.rangeFor(LoadsDatePreset.thisMonth, now),
        range(DateTime(2026, 12, 1), DateTime(2026, 12, 16)),
      );
    });
  });

  group('presetOf', () {
    test('recognises each preset and nothing else', () {
      for (final preset in LoadsDatePreset.values) {
        expect(
          LoadsDateRanges.presetOf(LoadsDateRanges.rangeFor(preset, now), now),
          preset,
        );
      }
      expect(
        LoadsDateRanges.presetOf(
          range(DateTime(2026, 12, 15), DateTime(2026, 12, 16)),
          now,
        ),
        isNull,
      );
      expect(LoadsDateRanges.presetOf(null, now), isNull);
    });

    test('ignores the time of day', () {
      expect(
        LoadsDateRanges.presetOf(
          range(DateTime(2026, 12, 16, 1), DateTime(2026, 12, 16, 23)),
          now,
        ),
        LoadsDatePreset.today,
      );
    });
  });

  group('pick', () {
    test('the first tap is a one-day range', () {
      expect(
        LoadsDateRanges.pick(
          null,
          DateTime(2026, 12, 15, 10),
          editingEnd: false,
        ),
        range(DateTime(2026, 12, 15), DateTime(2026, 12, 15)),
      );
    });

    test('editing the end moves the end, or swaps when before the start', () {
      final start = range(DateTime(2026, 12, 10), DateTime(2026, 12, 10));
      expect(
        LoadsDateRanges.pick(start, DateTime(2026, 12, 14), editingEnd: true),
        range(DateTime(2026, 12, 10), DateTime(2026, 12, 14)),
      );
      expect(
        LoadsDateRanges.pick(start, DateTime(2026, 12, 4), editingEnd: true),
        range(DateTime(2026, 12, 4), DateTime(2026, 12, 10)),
      );
    });

    test('editing the start keeps the end, or restarts after it', () {
      final current = range(DateTime(2026, 12, 10), DateTime(2026, 12, 14));
      expect(
        LoadsDateRanges.pick(current, DateTime(2026, 12, 1), editingEnd: false),
        range(DateTime(2026, 12, 1), DateTime(2026, 12, 14)),
      );
      expect(
        LoadsDateRanges.pick(
          current,
          DateTime(2026, 12, 15),
          editingEnd: false,
        ),
        range(DateTime(2026, 12, 15), DateTime(2026, 12, 15)),
      );
    });
  });

  group('isSelectable', () {
    test('today and the past are, tomorrow and before 2020 are not', () {
      expect(LoadsDateRanges.isSelectable(DateTime(2026, 12, 16), now), true);
      expect(LoadsDateRanges.isSelectable(DateTime(2026, 1, 1), now), true);
      expect(LoadsDateRanges.isSelectable(DateTime(2026, 12, 17), now), false);
      expect(LoadsDateRanges.isSelectable(DateTime(2019, 12, 31), now), false);
    });
  });

  group('weeksOf', () {
    test('a past month is every week, Sunday first, padded with nulls', () {
      // November 2026 starts on a Sunday and has 30 days: five rows.
      final weeks = LoadsDateRanges.weeksOf(DateTime(2026, 11), now);
      expect(weeks, hasLength(5));
      expect(weeks.every((week) => week.length == 7), isTrue);
      expect(weeks.first.first, DateTime(2026, 11, 1));
      expect(weeks.last.sublist(0, 2), [
        DateTime(2026, 11, 29),
        DateTime(2026, 11, 30),
      ]);
      expect(weeks.last.skip(2).every((cell) => cell == null), isTrue);
    });

    test('the current month stops after the current week', () {
      // December 2026 starts on a Tuesday; the 16th sits in the third row.
      final weeks = LoadsDateRanges.weeksOf(DateTime(2026, 12), now);
      expect(weeks, hasLength(3));
      expect(weeks.first.sublist(0, 2), [null, null]);
      expect(weeks.first[2], DateTime(2026, 12, 1));
      expect(weeks.last.first, DateTime(2026, 12, 13));
      expect(weeks.last.last, DateTime(2026, 12, 19));
    });
  });

  group('compactLabel', () {
    test('one day, one month, and across months', () {
      expect(
        LoadsDateRanges.compactLabel(
          range(DateTime(2026, 12, 16), DateTime(2026, 12, 16)),
        ),
        '16 Dec',
      );
      expect(
        LoadsDateRanges.compactLabel(
          range(DateTime(2026, 12, 15), DateTime(2026, 12, 16)),
        ),
        '15–16 Dec',
      );
      expect(
        LoadsDateRanges.compactLabel(
          range(DateTime(2026, 11, 28), DateTime(2026, 12, 2)),
        ),
        '28 Nov–02 Dec',
      );
    });
  });
}
