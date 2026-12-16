import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/features/labour/model/labour.dart';
import 'package:laterite_app/features/labour/model/labour_filters.dart';

SalaryPayment pay(DateTime when, {String id = 'sp'}) => SalaryPayment(
  id: '$id-${when.microsecondsSinceEpoch}',
  amount: 100,
  paidAt: when,
);

Labour w(
  String id,
  String name, {
  String phone = '',
  double salary = 1000,
  double otHours = 0,
  List<SalaryPayment> payments = const [],
}) => Labour(
  id: id,
  name: name,
  phone: phone,
  salary: salary,
  otHours: otHours,
  otRate: 50,
  createdAt: DateTime(2026, 1, 1),
  payments: payments,
);

List<String> names(List<Labour> list) => list.map((e) => e.name).toList();

void main() {
  // A fixed "now" in the middle of May 2026.
  final may = DateTime(2026, 5, 15, 10, 30);

  List<Labour> apply(
    List<Labour> workers, {
    String query = '',
    LabourFilter filter = LabourFilter.all,
    DateTime? now,
  }) => LabourFilters.apply(
    workers: workers,
    query: query,
    filter: filter,
    now: now ?? may,
  );

  List<Labour> notPaid(List<Labour> workers, {DateTime? now}) =>
      apply(workers, filter: LabourFilter.notPaidThisMonth, now: now);

  group('has overtime', () {
    final crew = [
      w('1', 'Ramesh', otHours: 0),
      w('2', 'Suresh', otHours: 0.5),
      w('3', 'Mahesh', otHours: 12),
      w('4', 'Dinesh', otHours: 0, salary: 0),
    ];

    test('keeps workers with more than 0 overtime hours', () {
      expect(names(apply(crew, filter: LabourFilter.hasOvertime)), [
        'Mahesh',
        'Suresh',
      ]);
    });

    test('exactly 0 hours is not overtime', () {
      expect(
        apply([w('1', 'Ramesh')], filter: LabourFilter.hasOvertime),
        isEmpty,
      );
    });

    test('overtime does not depend on salary', () {
      final worker = w('1', 'Ramesh', salary: 0, otHours: 2);
      expect(names(apply([worker], filter: LabourFilter.hasOvertime)), [
        'Ramesh',
      ]);
    });
  });

  group('not paid this month', () {
    test('a worker with a salary and no payments is listed', () {
      expect(names(notPaid([w('1', 'Ramesh')])), ['Ramesh']);
    });

    test('a payment this month takes the worker off the list', () {
      final worker = w('1', 'Ramesh', payments: [pay(DateTime(2026, 5, 2))]);
      expect(notPaid([worker]), isEmpty);
    });

    test('a payment in an earlier month does not count', () {
      final worker = w(
        '1',
        'Ramesh',
        payments: [pay(DateTime(2026, 4, 30, 23, 59, 59))],
      );
      expect(names(notPaid([worker])), ['Ramesh']);
    });

    test('a payment in the same month of an earlier year does not count', () {
      final worker = w('1', 'Ramesh', payments: [pay(DateTime(2025, 5, 15))]);
      expect(names(notPaid([worker])), ['Ramesh']);
    });

    test('a payment in a later month does not count either', () {
      final worker = w('1', 'Ramesh', payments: [pay(DateTime(2026, 6, 1))]);
      expect(names(notPaid([worker])), ['Ramesh']);
    });

    test('the first day of the month, at midnight, counts as this month', () {
      final worker = w('1', 'Ramesh', payments: [pay(DateTime(2026, 5, 1))]);
      expect(notPaid([worker]), isEmpty);
    });

    test('the last day of the month, at the last second, counts too', () {
      final worker = w(
        '1',
        'Ramesh',
        payments: [pay(DateTime(2026, 5, 31, 23, 59, 59))],
      );
      expect(notPaid([worker]), isEmpty);
    });

    test('any one payment this month is enough among older ones', () {
      final worker = w(
        '1',
        'Ramesh',
        payments: [
          pay(DateTime(2026, 5, 3)),
          pay(DateTime(2026, 4, 3)),
          pay(DateTime(2026, 3, 3)),
        ],
      );
      expect(notPaid([worker]), isEmpty);
    });

    test('the month changes at midnight', () {
      final worker = w('1', 'Ramesh', payments: [pay(DateTime(2026, 5, 20))]);

      expect(
        notPaid([worker], now: DateTime(2026, 5, 31, 23, 59, 59)),
        isEmpty,
      );
      expect(
        names(notPaid([worker], now: DateTime(2026, 6, 1))),
        ['Ramesh'],
        reason: 'June has begun and nobody has been paid in it',
      );
      expect(names(notPaid([worker], now: DateTime(2026, 6, 1, 0, 0, 1))), [
        'Ramesh',
      ]);
    });

    test('December rolls into January of the next year', () {
      final worker = w('1', 'Ramesh', payments: [pay(DateTime(2026, 12, 31))]);
      expect(notPaid([worker], now: DateTime(2026, 12, 31, 12)), isEmpty);
      expect(names(notPaid([worker], now: DateTime(2027, 1, 1))), ['Ramesh']);
    });

    test('a worker with salary 0 is never listed', () {
      final none = w('1', 'Ramesh', salary: 0);
      final overtimeOnly = w('2', 'Suresh', salary: 0, otHours: 10);
      expect(notPaid([none, overtimeOnly]), isEmpty);
    });

    test('a negative salary is not listed either', () {
      expect(notPaid([w('1', 'Ramesh', salary: -5)]), isEmpty);
    });

    test('the date is judged in device-local time', () {
      // A moment 30 minutes after local midnight on 1 May, written in UTC.
      final localMay1 = DateTime(2026, 5, 1, 0, 30).toUtc();
      final worker = w('1', 'Ramesh', payments: [pay(localMay1)]);
      expect(notPaid([worker], now: DateTime(2026, 5, 15)), isEmpty);
      expect(names(notPaid([worker], now: DateTime(2026, 4, 15))), ['Ramesh']);
    });

    test('a "now" in UTC is read as local time too', () {
      final worker = w('1', 'Ramesh', payments: [pay(DateTime(2026, 5, 15))]);
      expect(
        notPaid([worker], now: DateTime(2026, 5, 15, 12).toUtc()),
        isEmpty,
      );
    });

    test('isNotPaidThisMonth gives the same answer as the chip', () {
      final paid = w('1', 'Ramesh', payments: [pay(DateTime(2026, 5, 1))]);
      final unpaid = w('2', 'Suresh');
      expect(LabourFilters.isNotPaidThisMonth(paid, may), isFalse);
      expect(LabourFilters.isNotPaidThisMonth(unpaid, may), isTrue);
    });
  });

  group('search', () {
    final crew = [
      w('1', 'Ramesh Kumar', phone: '9847012345'),
      w('2', 'suresh', phone: '+91 90000 11111'),
      w('3', 'Mahesh'),
    ];

    test('an empty or blank query matches everyone', () {
      expect(apply(crew, query: ''), hasLength(3));
      expect(apply(crew, query: '   '), hasLength(3));
    });

    test('by name: part of it, any case, trimmed', () {
      expect(names(apply(crew, query: 'RAMESH')), ['Ramesh Kumar']);
      expect(names(apply(crew, query: '  kumar ')), ['Ramesh Kumar']);
      expect(names(apply(crew, query: 'esh')), [
        'Mahesh',
        'Ramesh Kumar',
        'suresh',
      ]);
    });

    test('by phone, as it is stored', () {
      expect(names(apply(crew, query: '98470')), ['Ramesh Kumar']);
    });

    test('by phone typed with +91 and spaces', () {
      expect(names(apply(crew, query: '+91 98470 12345')), ['Ramesh Kumar']);
      expect(names(apply(crew, query: '98470-12345')), ['Ramesh Kumar']);
    });

    test('a phone stored with +91 and spaces is found without them', () {
      expect(names(apply(crew, query: '9000011111')), ['suresh']);
      expect(names(apply(crew, query: '90000 11111')), ['suresh']);
    });

    test('a query that normalises to nothing is not a phone match', () {
      // "+91" alone has no digits left once the country code is dropped. Only
      // the plain text match remains: it finds the stored "+91 ..." number.
      expect(names(apply(crew, query: '+91')), ['suresh']);
      // A bare dash has no digit and appears in no name or phone.
      expect(apply(crew, query: ' - '), isEmpty);
    });

    test('digits in the middle of a stored phone find it', () {
      expect(names(apply(crew, query: '0000')), ['suresh']);
    });

    test('letters in the query are never turned into a phone match', () {
      expect(apply(crew, query: '98470abc'), isEmpty);
    });

    test('a search and a chip must both hold', () {
      final mixed = [
        w('1', 'Ramesh', otHours: 3),
        w('2', 'Rajesh', otHours: 0),
      ];
      expect(
        names(apply(mixed, query: 'r', filter: LabourFilter.hasOvertime)),
        ['Ramesh'],
      );
    });
  });

  group('order', () {
    test('alphabetical by name, ignoring case', () {
      final crew = [w('1', 'suresh'), w('2', 'Ramesh'), w('3', 'Dinesh')];
      expect(names(apply(crew)), ['Dinesh', 'Ramesh', 'suresh']);
    });

    test('same name in different case: exact name, then id', () {
      final dup = [w('b', 'ravi'), w('a', 'Ravi'), w('c', 'Ravi')];
      expect(apply(dup).map((e) => e.id), ['a', 'c', 'b']);
    });

    test('same name: by id, whatever the input order', () {
      final forward = [w('1', 'Ravi'), w('2', 'Ravi'), w('3', 'Ravi')];
      expect(apply(forward).map((e) => e.id), ['1', '2', '3']);
      expect(apply(forward.reversed.toList()).map((e) => e.id), [
        '1',
        '2',
        '3',
      ]);
    });

    test('the filters keep the same order', () {
      final crew = [
        w('1', 'Zed', otHours: 1),
        w('2', 'amy', otHours: 1),
        w('3', 'Bob', otHours: 1),
      ];
      expect(names(apply(crew, filter: LabourFilter.hasOvertime)), [
        'amy',
        'Bob',
        'Zed',
      ]);
      expect(names(notPaid(crew)), ['amy', 'Bob', 'Zed']);
    });
  });

  group('the input', () {
    test('is not changed, and the result is a new list', () {
      final input = [w('1', 'Zed', otHours: 1), w('2', 'Amy', otHours: 1)];
      final before = input.map((e) => e.id).toList();

      final out = apply(input, filter: LabourFilter.hasOvertime);
      out.clear();

      expect(input.map((e) => e.id), before);
    });

    test('an unfiltered result is a copy too', () {
      final input = [w('1', 'Zed'), w('2', 'Amy')];
      final out = apply(input);
      expect(identical(out, input), isFalse);
      expect(input.map((e) => e.id), ['1', '2']);
    });

    test('an empty list stays empty', () {
      expect(apply(const []), isEmpty);
      expect(notPaid(const []), isEmpty);
    });
  });

  group('the "nothing matches" message', () {
    String msg(String q, LabourFilter f) =>
        LabourFilters.noMatchesMessage(q, f);

    test('names the search when there is one', () {
      expect(msg('zzz', LabourFilter.all), "No workers match 'zzz'");
      expect(
        msg(' zzz ', LabourFilter.hasOvertime),
        "No workers with overtime match 'zzz'",
      );
      expect(
        msg('zzz', LabourFilter.notPaidThisMonth),
        "No workers not paid this month match 'zzz'",
      );
    });

    test('names the chip when there is no search', () {
      expect(msg('', LabourFilter.hasOvertime), 'No workers have overtime');
      expect(
        msg('  ', LabourFilter.notPaidThisMonth),
        'No unpaid salaries this month',
      );
      expect(msg('', LabourFilter.all), 'No workers match');
    });

    test('never equals the "No matches" title', () {
      for (final f in LabourFilter.values) {
        expect(msg('', f), isNot('No matches'));
        expect(msg('x', f), isNot('No matches'));
      }
    });
  });
}
