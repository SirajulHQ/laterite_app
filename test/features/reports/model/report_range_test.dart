import 'package:flutter_test/flutter_test.dart';
import 'package:quarry_manager/features/reports/model/report_range.dart';

void main() {
  // A fixed IST calendar date, held the way ReportRange holds its dates.
  DateTime d(int y, int m, int day) => DateTime.utc(y, m, day);

  group('ReportRange.preset — today in IST, never device-local', () {
    test('today: an instant is bucketed by its IST day', () {
      // 12:00 UTC on the 18th is 17:30 IST on the 18th.
      final r = ReportRange.preset(
        ReportPreset.today,
        now: DateTime.utc(2026, 12, 18, 12, 0),
      );
      expect(r.preset, ReportPreset.today);
      expect(r.from, d(2026, 12, 18));
      expect(r.to, d(2026, 12, 18));
      expect(r.dayCount, 1);
    });

    test('23:30 UTC is already the next IST day', () {
      // 23:30 UTC on the 18th + 5:30 = 05:00 IST on the 19th.
      final r = ReportRange.preset(
        ReportPreset.today,
        now: DateTime.utc(2026, 12, 18, 23, 30),
      );
      expect(r.from, d(2026, 12, 19));
      expect(r.to, d(2026, 12, 19));
    });

    test('18:29 UTC vs 18:31 UTC straddle IST midnight', () {
      // 18:29 UTC + 5:30 = 23:59 IST (same day); 18:31 UTC + 5:30 = 00:01 next.
      final before = ReportRange.preset(
        ReportPreset.today,
        now: DateTime.utc(2026, 12, 18, 18, 29),
      );
      final after = ReportRange.preset(
        ReportPreset.today,
        now: DateTime.utc(2026, 12, 18, 18, 31),
      );
      expect(before.to, d(2026, 12, 18));
      expect(after.to, d(2026, 12, 19));
    });

    test('a device in Dubai (UTC+4) does not change the IST day', () {
      // The same instant, expressed with a +04:00 offset, buckets identically.
      final r = ReportRange.preset(
        ReportPreset.today,
        now: DateTime.parse('2026-12-18T22:30:00+04:00'), // 18:30 UTC
      );
      expect(
        r.to,
        d(2026, 12, 19),
        reason: '18:30 UTC + 5:30 = 00:00 the 19th',
      );
    });

    test('yesterday is the IST day before today, across a month start', () {
      // 01:00 IST on 1 Dec → yesterday is 30 Nov.
      final r = ReportRange.preset(
        ReportPreset.yesterday,
        now: DateTime.utc(2026, 11, 30, 19, 30), // 01:00 IST on 1 Dec
      );
      expect(r.from, d(2026, 11, 30));
      expect(r.to, d(2026, 11, 30));
    });

    test('last7Days is today-6..today, 7 inclusive days', () {
      final r = ReportRange.preset(
        ReportPreset.last7Days,
        now: DateTime.utc(2026, 12, 18, 6, 0),
      );
      expect(r.from, d(2026, 12, 12));
      expect(r.to, d(2026, 12, 18));
      expect(r.dayCount, 7);
    });

    test('last7Days crosses a month boundary', () {
      // IST 3 Mar 2026 → from 25 Feb 2026 (not a leap year).
      final r = ReportRange.preset(
        ReportPreset.last7Days,
        now: DateTime.utc(2026, 3, 3, 6, 0),
      );
      expect(r.from, d(2026, 2, 25));
      expect(r.to, d(2026, 3, 3));
      expect(r.dayCount, 7);
    });

    test('last7Days spans leap-year February correctly', () {
      // IST 3 Mar 2024 → from 26 Feb 2024 (2024 is a leap year, 29 days).
      final r = ReportRange.preset(
        ReportPreset.last7Days,
        now: DateTime.utc(2024, 3, 3, 6, 0),
      );
      expect(r.from, d(2024, 2, 26));
      expect(r.to, d(2024, 3, 3));
      expect(r.dayCount, 7);
      // The leap day sits inside the range.
      expect(r.from.isBefore(d(2024, 2, 29)), isTrue);
      expect(r.to.isAfter(d(2024, 2, 29)), isTrue);
    });

    test('thisMonth is the 1st of the IST month..today', () {
      final r = ReportRange.preset(
        ReportPreset.thisMonth,
        now: DateTime.utc(2026, 12, 18, 6, 0),
      );
      expect(r.from, d(2026, 12, 1));
      expect(r.to, d(2026, 12, 18));
      expect(r.dayCount, 18);
    });

    test('thisMonth on the 1st is a single day', () {
      final r = ReportRange.preset(
        ReportPreset.thisMonth,
        now: DateTime.utc(2026, 12, 1, 6, 0),
      );
      expect(r.from, d(2026, 12, 1));
      expect(r.to, d(2026, 12, 1));
      expect(r.dayCount, 1);
    });

    test('thisMonth in a leap-year February', () {
      final r = ReportRange.preset(
        ReportPreset.thisMonth,
        now: DateTime.utc(2024, 2, 29, 6, 0),
      );
      expect(r.from, d(2024, 2, 1));
      expect(r.to, d(2024, 2, 29));
      expect(r.dayCount, 29);
    });

    test('custom cannot be built from the preset factory', () {
      expect(
        () => ReportRange.preset(ReportPreset.custom, now: DateTime.utc(2026)),
        throwsArgumentError,
      );
    });
  });

  group('ReportRange.custom + validate — the server\'s three rules', () {
    test('a 31-day range is valid; a 32-day range is too long', () {
      final ok = ReportRange.custom(d(2026, 12, 1), d(2026, 12, 31));
      expect(ok.dayCount, 31);
      expect(ok.validate(), isNull);

      final tooLong = ReportRange.custom(d(2026, 12, 1), d(2027, 1, 1));
      expect(tooLong.dayCount, 32);
      expect(tooLong.validate(), ReportRange.tooLongMessage);
      expect(tooLong.validate(), 'A report can cover at most 31 days');
    });

    test('a reversed range is refused', () {
      final r = ReportRange.custom(d(2026, 12, 31), d(2026, 12, 1));
      expect(r.validate(), ReportRange.reversedMessage);
      expect(r.validate(), 'The end date is before the start date');
    });

    test('same-day is valid', () {
      final r = ReportRange.custom(d(2026, 12, 18), d(2026, 12, 18));
      expect(r.dayCount, 1);
      expect(r.validate(), isNull);
    });

    test('custom strips any time-of-day', () {
      final r = ReportRange.custom(
        DateTime.utc(2026, 12, 18, 23, 59, 59),
        DateTime.utc(2026, 12, 20, 1, 2, 3),
      );
      expect(r.from, d(2026, 12, 18));
      expect(r.to, d(2026, 12, 20));
      expect(r.dayCount, 3);
    });
  });

  group('ReportRange.validateDates — nullable UI drafts', () {
    test('a null start or end is refused with the missing-dates message', () {
      expect(
        ReportRange.validateDates(null, d(2026, 12, 1)),
        'Choose a start date and an end date',
      );
      expect(
        ReportRange.validateDates(d(2026, 12, 1), null),
        ReportRange.missingDatesMessage,
      );
      expect(
        ReportRange.validateDates(null, null),
        ReportRange.missingDatesMessage,
      );
    });

    test('rules apply in the server\'s order: missing before reversed', () {
      // Null wins even though the (non-null) order would also be wrong.
      expect(
        ReportRange.validateDates(null, null),
        ReportRange.missingDatesMessage,
      );
    });

    test('a valid pair returns null', () {
      expect(ReportRange.validateDates(d(2026, 12, 1), d(2026, 12, 2)), isNull);
    });
  });

  group('toRpcArgs / cacheKey formatting', () {
    test('formats yyyy-MM-dd with zero padding', () {
      final r = ReportRange.custom(d(2026, 1, 5), d(2026, 1, 9));
      expect(r.toRpcArgs(), {'p_from': '2026-01-05', 'p_to': '2026-01-09'});
    });

    test('cacheKey is stable for the same dates regardless of preset', () {
      final a = ReportRange.custom(d(2026, 12, 1), d(2026, 12, 18));
      final b = ReportRange.preset(
        ReportPreset.thisMonth,
        now: DateTime.utc(2026, 12, 18, 6, 0),
      );
      expect(a.cacheKey, b.cacheKey);
      expect(a.cacheKey, '2026-12-01..2026-12-18');
    });
  });
}
